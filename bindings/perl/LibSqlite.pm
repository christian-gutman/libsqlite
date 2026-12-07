package LibSqlite;

# libsqlite3 binding for Perl. Complete frozen API: 35 symbols.
#
# FFI::Platypus for the calls, and Perl's own pack/unpack for the parameter
# struct. The C API is frozen at 35 symbols (src/sqlite/core/sqlite.def) and
# this file declares them one to one; the naming follows bindings/CONTRACT.md
# §3.
#
# Run: perl example_full.pl <path-to-libsqlite3.so|dll|dylib>
#
# Why pack/unpack and not a struct type: Perl has no way to describe
# sqlite_core_param_t. FFI::Platypus::Record has no union support at all
# ("Unions ... are missing, and unlikely to be added"), and the module it
# recommends instead - FFI::C - has unions but no string members in this
# version, and the struct's first member is a `const char *`. The parameter
# is therefore packed field by field, with the offsets asserted below, and
# read back with the same template. See README.md for the full note.

use strict;
use warnings;

use FFI::Platypus;
use FFI::Platypus::Buffer qw( scalar_to_buffer buffer_to_scalar scalar_to_pointer );
use FFI::Platypus::Memory qw( malloc calloc free memcpy );
use File::Spec ();

our $VERSION = '1.0';

# ---- types -----------------------------------------------------------

# sqlite_core_param_type_t / sqlite_core_param_direction_t
use constant {
    TYPE_NULL        => 0,
    TYPE_INT         => 2,
    TYPE_DOUBLE      => 4,
    TYPE_TEXT        => 6,
    TYPE_BLOB        => 8,
    DIRECTION_INPUT  => 1,
    DIRECTION_OUTPUT => 2,
    SQLITE_OK        => 0,
    SQLITE_MISUSE    => 21,
    SQLITE_CANTOPEN  => 14,
    BLOB_TOO_SMALL   => -3,
};

# The error buffer: one per call, because the API never keeps the pointer.
my $ERR_SIZE = 256;

our ($LIB, $LIB_PATH, $FUNCS);

# ---- the layout of sqlite_core_param_t --------------------------------
# Declared as constants rather than magic numbers, because the whole binding
# depends on them and a drift has to be findable. These are checked against
# $LIB->sizeof at load time, which is the run-time equivalent of the
# static_asserts in bindings/cpp/libsqlite.hpp.
use constant {
    PARAM_SIZE   => 40,
    OFF_NAME     => 0,
    OFF_NOINS    => 8,
    OFF_TYPE     => 12,
    OFF_DIR      => 16,
    OFF_VALUE    => 24,
    OFF_LEN      => 32,
    OFF_MAX      => 36,
    INT64_SIZE   => 8,
    POINTER_SIZE => 8,
};

# The pack/unpack template for one whole record. LP64 little-endian:
#   Q  name (char *)            0..8
#   l  no_insensitive           8..12
#   l  type                    12..16
#   l  Direction               16..20
#   x4 alignment to the 8-byte union
#   Q  value: ptr / iVal / dVal 24..32
#   l  value.blob_or_text.len   32..36
#   l  value.blob_or_text.max_len 36..40
use constant PARAM_TEMPLATE => 'Q l l l x4 Q l l';

# ---- loading ---------------------------------------------------------

my @CANDIDATES = (
    $ENV{LIBSQLITE3},
    'libsqlite3.so',
    'libsqlite3.dll',
    'libsqlite3.dylib',
    @ARGV ? $ARGV[0] : (),
);

sub load_lib {
    # the example sits next to this module, so the default search is
    # relative to wherever the module was loaded from
    my ($vol, $dir, $file) = File::Spec->splitpath($INC{'LibSqlite.pm'});
    my $here = File::Spec->catpath($vol, $dir, '');
    for my $candidate (@CANDIDATES) {
        next unless defined $candidate && length $candidate;
        my $abs = $candidate;
        if ($candidate !~ m{^([/\\]|[A-Za-z]:)}) {
            my $plat = $^O eq 'MSWin32' ? 'x64-Windows'
                    : $^O eq 'darwin'  ? 'x64-macOS'
                    :                    'x64-Linux';
            $abs = File::Spec->catdir($here, '..', '..', 'bin', $plat,
                                      'shared', 'Release', $candidate);
        }
        next unless -e $abs;
        my $lib = eval { FFI::Platypus->new(api => 2, lib => $abs) };
        next unless $lib;
        return ($lib, $abs);
    }
    die "libsqlite3 library not found; pass the path as argv[1]\n";
}

# ---- helpers ---------------------------------------------------------

# The error buffer, as (buffer, pointer). Platypus does not turn a Perl
# scalar into an `opaque` pointer on its own: handed the scalar, it passes
# the scalar's *contents*, which is how "Argument "\0\0..." isn't numeric"
# happens. Every opaque argument in this binding goes through
# scalar_to_pointer, and the scalar is returned so the caller can keep it
# alive and read the message back.
sub errbuf {
    my $buf = "\0" x $ERR_SIZE;
    my ($ptr) = scalar_to_pointer($buf);
    return ($buf, $ptr);
}

sub errtext { my ($buf) = @_; $buf =~ s/\0.*$//s; return $buf }

# Accessors, because `LibSqlite::$FUNCS` is a symbolic reference and
# `use strict 'refs'` refuses it: the example reaches the attached functions
# through LibSqlite::f->{name} and the library object through LibSqlite::lib.
sub f    { return $FUNCS }
sub lib  { return $LIB }
sub path { return $LIB_PATH }

# The address of a Perl string's own bytes, as an opaque pointer. The
# returned pointer is tied to the scalar's buffer, so the string has to stay
# referenced for as long as the library may read it - the same rule as
# withCString in the Haskell binding and cstr in the D one.
sub cstr {
    my ($str) = @_;
    return undef unless defined $str;
    my ($ptr) = scalar_to_pointer($str);
    return $ptr;
}

# Packs one record. `%spec` carries name/type/direction plus exactly one of
# iVal, dVal, text or buf/len/max_len.
sub pack_param {
    my (%spec) = @_;
    my $name = defined $spec{name} ? cstr($spec{name}) : 0;
    my ($value, $len, $max) = (0, 0, 0);
    if (exists $spec{iVal}) {
        ($value) = ($spec{iVal});
    } elsif (exists $spec{dVal}) {
        $value = pack('d', $spec{dVal});
        $value = unpack('Q', $value . "\0\0") if length($value) < INT64_SIZE;
    } elsif (exists $spec{buf}) {
        $value = $spec{buf};
        $len   = $spec{len} // -1;
        $max   = $spec{max_len} // 0;
    } elsif (exists $spec{text}) {
        $value = cstr($spec{text});
        $len   = -1;
        $max   = 0;
    }
    return pack(PARAM_TEMPLATE,
        $name, $spec{no_insensitive} // 0, $spec{type} // TYPE_NULL,
        $spec{direction} // DIRECTION_INPUT, $value, $len, $max);
}

# Packs a whole parameter array and hands back (packed_string, pointer,
# count). The scalar is what owns the memory, so the caller keeps it for the
# duration of the call.
sub pack_params {
    my (@specs) = @_;
    return ('', 0, 0) unless @specs;
    my $packed = join('', map { pack_param(%$_) } @specs);
    my ($ptr) = scalar_to_buffer($packed);
    return ($packed, $ptr, scalar @specs);
}

# Reads back the fields the library wrote into an out-parameter that was
# malloc'd. `$ptr` is the address, and buffer_to_scalar pulls the 40 bytes
# out of it.
sub unpack_param {
    my ($ptr) = @_;
    my $bytes = buffer_to_scalar($ptr, PARAM_SIZE);
    return {
        no_insensitive => unpack('l', substr($bytes, OFF_NOINS, 4)),
        type           => unpack('l', substr($bytes, OFF_TYPE, 4)),
        direction      => unpack('l', substr($bytes, OFF_DIR, 4)),
        iVal           => unpack('q', substr($bytes, OFF_VALUE, INT64_SIZE)),
        dVal           => unpack('d', substr($bytes, OFF_VALUE, INT64_SIZE)),
        len            => unpack('l', substr($bytes, OFF_LEN, 4)),
        max_len        => unpack('l', substr($bytes, OFF_MAX, 4)),
        bytes          => $bytes,
    };
}

# One out-parameter, pre-set for a TEXT destination of $max_len bytes.
# calloc rather than malloc, because the library does not clear what it does
# not write: an uninitialised record reads back as garbage in every field
# the call left alone.
sub out_param {
    my ($sink, $sink_len) = @_;
    my $ptr = calloc(PARAM_SIZE, 1);
    my $packed = pack(PARAM_TEMPLATE, 0, 0, 0, 0,
        defined $sink ? scalar_to_pointer($sink) : 0, 0,
        defined $sink_len ? $sink_len : 0);
    memcpy($ptr, scalar_to_pointer($packed), PARAM_SIZE);
    return ($ptr, $packed);
}

# A bare `int *` out-parameter (get_blob's copied count, insert_blob's
# written count), and the matching read.
sub out_int { return calloc(4, 1) }
sub read_int { my ($ptr) = @_; return unpack('l', substr(buffer_to_scalar($ptr, 4), 0, 4)) }

# Reads a library-owned heap string and frees it.
sub take {
    my ($ptr) = @_;
    return undef unless $ptr;
    my $str = $LIB->cast('opaque' => 'string', $ptr);
    $FUNCS->{string_free}->($ptr);
    return $str;
}

# Reads a static library string; never freed.
sub read {
    my ($ptr) = @_;
    return undef unless $ptr;
    return $LIB->cast('opaque' => 'string', $ptr);
}

# A destination buffer for get_blob / a TEXT scalar, as a Perl scalar whose
# bytes the library writes into. The two values are (buffer, pointer).
sub sink {
    my ($size) = @_;
    my $buf = "\0" x $size;
    my ($ptr) = scalar_to_buffer($buf);
    return ($buf, $ptr);
}

# ---- the frozen surface ----------------------------------------------

sub attach {
    # Two groups, and the split is the whole point:
    #   - every `const char *` return is declared as 'string', so Platypus
    #     converts it and the result is a plain Perl string. These are
    #     static or caller-independent, and freeing one would be a bug.
    #   - every `char *` return is declared as 'opaque' and read through
    #     LibSqlite::take(), which copies it and releases it. Those are
    #     heap-owned by the SQLite allocator.
    # Mixing the two is how "Argument 1.0.0 isn't numeric" and a
    # segmentation fault happen: read() applied to an already-converted
    # string treats the string's *contents* as a pointer.
    $FUNCS->{version}        = $LIB->function('sqlite_core_version' => [] => 'string');
    $FUNCS->{sqlite_version} = $LIB->function('sqlite_core_sqlite_version' => [] => 'string');

    $FUNCS->{error_code} = $LIB->function('sqlite_core_error_code' => ['opaque'] => 'int');
    $FUNCS->{error_code_extended} = $LIB->function('sqlite_core_error_code_extended' => ['opaque'] => 'int');
    $FUNCS->{error_message} = $LIB->function('sqlite_core_error_message' => ['opaque'] => 'string');

    # variadic in C; Platypus declares it with the arity the binding needs,
    # which is the same recorded limitation as the Haskell binding
    $FUNCS->{string_format} = $LIB->function('sqlite_core_string_format' => ['string','string','string'] => 'opaque');
    $FUNCS->{string_concat} = $LIB->function('sqlite_core_string_concat' => ['string','string'] => 'opaque');
    $FUNCS->{string_free} = $LIB->function('sqlite_core_string_free' => ['opaque'] => 'void');
    $FUNCS->{utf8_to_ansi} = $LIB->function('sqlite_core_string_utf8_to_ansi' => ['string'] => 'opaque');
    $FUNCS->{ansi_to_utf8} = $LIB->function('sqlite_core_string_ansi_to_utf8' => ['string'] => 'opaque');

    $FUNCS->{open} = $LIB->function('sqlite_core_open' => ['string','opaque'] => 'opaque');
    $FUNCS->{open_ex} = $LIB->function('sqlite_core_open_ex' => ['string','int','opaque'] => 'opaque');
    $FUNCS->{open_readonly} = $LIB->function('sqlite_core_open_readonly' => ['string','opaque'] => 'opaque');
    $FUNCS->{open_or_create} = $LIB->function('sqlite_core_open_or_create' => ['string','opaque'] => 'opaque');
    $FUNCS->{open_uri_readonly} = $LIB->function('sqlite_core_open_uri_readonly' => ['string','opaque'] => 'opaque');
    $FUNCS->{close} = $LIB->function('sqlite_core_close' => ['opaque'] => 'int');
    $FUNCS->{is_readonly} = $LIB->function('sqlite_core_is_readonly' => ['opaque'] => 'int');
    $FUNCS->{last_insert_rowid} = $LIB->function('sqlite_core_last_insert_rowid' => ['opaque'] => 'int64_t');
    $FUNCS->{set_busy_timeout} = $LIB->function('sqlite_core_set_busy_timeout' => ['opaque','int'] => 'int');

    $FUNCS->{param_clean_prefix} = $LIB->function('sqlite_core_param_clean_prefix' => ['string'] => 'string');

    $FUNCS->{execute_command} = $LIB->function('sqlite_core_execute_command' => ['opaque','string','opaque','int'] => 'int');
    $FUNCS->{execute_transaction} = $LIB->function('sqlite_core_execute_transaction' => ['opaque','string','int','opaque','int'] => 'int');
    $FUNCS->{execute_non_query} = $LIB->function('sqlite_core_execute_non_query' => ['opaque','string','opaque','int','opaque','int'] => 'int');
    $FUNCS->{execute_scalar} = $LIB->function('sqlite_core_execute_scalar' => ['opaque','string','opaque','int','opaque','opaque','int'] => 'int');
    $FUNCS->{execute_reader} = $LIB->function('sqlite_core_execute_reader' => ['opaque','string','opaque','int','(opaque,int,int,opaque)->int','opaque','opaque','int'] => 'int');

    $FUNCS->{begin_transaction} = $LIB->function('sqlite_core_begin_transaction' => ['opaque','opaque','int'] => 'int');
    $FUNCS->{commit_transaction} = $LIB->function('sqlite_core_commit_transaction' => ['opaque','opaque','int'] => 'int');
    $FUNCS->{rollback_transaction} = $LIB->function('sqlite_core_rollback_transaction' => ['opaque','opaque','int'] => 'int');

    $FUNCS->{json_writer_callback} = $LIB->function('sqlite_core_json_writer_callback' => ['opaque','int','int','opaque'] => 'int');
    $FUNCS->{execute_reader_to_json} = $LIB->function('sqlite_core_execute_reader_to_json' => ['opaque','string','opaque','int','opaque','opaque','int'] => 'int');
    $FUNCS->{insert_json} = $LIB->function('sqlite_core_insert_json' => ['opaque','string','string','opaque','int'] => 'int');
    $FUNCS->{update_json} = $LIB->function('sqlite_core_update_json' => ['opaque','string','string','string','opaque','int'] => 'int');

    $FUNCS->{get_blob} = $LIB->function('sqlite_core_get_blob' => ['opaque','string','opaque','int','opaque'] => 'int');
    $FUNCS->{insert_blob} = $LIB->function('sqlite_core_insert_blob' => ['opaque','string','string','int64_t','string','int','opaque','opaque','int'] => 'int');
    $FUNCS->{update_blob} = $LIB->function('sqlite_core_update_blob' => ['opaque','string','string','int64_t','string','int','opaque','opaque','int'] => 'int');
}

# Canonical wrapper for the JSON update entry point. The native signature
# keeps the table, JSON array and key column as separate strings, and the
# error buffer as an opaque pointer.
sub sqlite_core_update_json {
    my ($db, $table_name, $json_str, $key_column, $err_buf, $err_buf_max) = @_;
    return $FUNCS->{update_json}->($db, $table_name, $json_str, $key_column,
        $err_buf, $err_buf_max);
}

# ---- load-time checks ------------------------------------------------

sub check_layout {
    my @problems;
    push @problems, "int64_t is " . $LIB->sizeof('int64_t') . " bytes, not 8"
        unless $LIB->sizeof('int64_t') == INT64_SIZE;
    push @problems, "opaque is " . $LIB->sizeof('opaque') . " bytes, not 8"
        unless $LIB->sizeof('opaque') == POINTER_SIZE;
    push @problems, "PARAM_TEMPLATE packs to " . length(pack(PARAM_TEMPLATE, 0,0,0,0,0,0,0)) .
        " bytes, not " . PARAM_SIZE
        unless length(pack(PARAM_TEMPLATE, 0,0,0,0,0,0,0)) == PARAM_SIZE;
    die "LibSqlite: sqlite_core_param_t layout drifted:\n  " .
        join("\n  ", @problems) . "\n" if @problems;
}

($LIB, $LIB_PATH) = load_lib();
check_layout();
attach();

1;