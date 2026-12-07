# Canonical libsqlite3 flow in Perl (see bindings/README.md, CONTRACT.md).
#
# Install: (nothing: FFI::Platypus is the only dependency)
# Run:     perl example_full.pl <path-to-libsqlite3.so|dll|dylib>
# Exit code = number of failed checks (0 on success).

use strict;
use warnings;

use FindBin;
use lib $FindBin::RealBin;
use LibSqlite;

my $checks = 0;
my $failures = 0;

sub check {
    my ($cond, $msg) = @_;
    $checks++;
    print(($cond ? "  ok   - " : "  FAIL - ") . $msg . "\n");
    $failures++ unless $cond;
}

my $f = LibSqlite::f();

my $db       = "perl_demo.db";
my $fixture  = "perl_fixture.bin";
my $oversize = "perl_oversize.bin";
for my $file ($db, $fixture, $oversize) {
    unlink $file if -e $file;
}
fixture_write($fixture, 1024);
fixture_write($oversize, 2048);

print "libsqlite3 Perl binding\n";
print "  library " . $f->{version}->() .
      " / engine " . $f->{sqlite_version}->() . "\n";

# ---- 1. open --------------------------------------------------------
my $rc = LibSqlite::out_int();
my $handle = $f->{open_or_create}->($db, $rc);
check(defined $handle && LibSqlite::read_int($rc) == LibSqlite::SQLITE_OK(),
    "open_or_create");

my ($err, $errp) = LibSqlite::errbuf();

# ---- 2. DDL ---------------------------------------------------------
check($f->{execute_command}->($handle,
    "CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)",
    $errp, 256) == LibSqlite::SQLITE_OK(), "create table");

# ---- 3. named parameters --------------------------------------------
my ($packed, $pptr, $pcount) = LibSqlite::pack_params(
    { name => 'id',   type => LibSqlite::TYPE_INT(),  iVal => 42 },
    { name => 'name', type => LibSqlite::TYPE_TEXT(), text => 'Ada' },
);
check($f->{execute_non_query}->($handle,
    "INSERT INTO person(id, name) VALUES (:id, :name)",
    $pptr, $pcount, $errp, 256) == 1, "named parameter insert");

# ---- 4. reader ------------------------------------------------------
my $seen = 0;
my $callback = LibSqlite::lib()->closure(sub {
    my ($stmt, $columns, $hasrows, $ctx) = @_;
    $seen++ if $hasrows;
    return 0;
});
my $rows = $f->{execute_reader}->($handle,
    "SELECT id, name FROM person ORDER BY id", 0, 0, $callback, 0,
    $errp, 256);
check($rows == 1 && $seen == 1, "reader visits the row");

# a non-zero callback return aborts the iteration (CONTRACT.md §7)
my $stopped = 0;
my $abort = LibSqlite::lib()->closure(sub {
    my ($stmt, $columns, $hasrows, $ctx) = @_;
    $stopped++;
    return 1;
});
$f->{execute_reader}->($handle, "SELECT id, name FROM person ORDER BY id",
    0, 0, $abort, 0, $errp, 256);
check($stopped == 1, "a non-zero callback return aborts the reader");

# ---- 5. scalar ------------------------------------------------------
my ($out, $outkeep) = LibSqlite::out_param();
my $s1 = $f->{execute_scalar}->($handle, "SELECT COUNT(*) FROM person",
    0, 0, $out, $errp, 256);
my $r1 = LibSqlite::unpack_param($out);
check($s1 == LibSqlite::SQLITE_OK() && $r1->{type} == LibSqlite::TYPE_INT() &&
      $r1->{iVal} == 1, "scalar counts rows");

# an aggregate always returns a row, so the empty case needs a column query
my ($oute, $outekeep) = LibSqlite::out_param();
my $s2 = $f->{execute_scalar}->($handle, "SELECT name FROM person WHERE 1 = 0",
    0, 0, $oute, $errp, 256);
my $r2 = LibSqlite::unpack_param($oute);
check($s2 == LibSqlite::SQLITE_OK() && $r2->{type} == LibSqlite::TYPE_NULL(),
    "scalar over an empty result set is SQLITE_OK with TYPE_NULL");

my ($outd, $outdkeep) = LibSqlite::out_param();
$f->{execute_scalar}->($handle, "SELECT 2.5", 0, 0, $outd, $errp, 256);
my $r3 = LibSqlite::unpack_param($outd);
check($r3->{type} == LibSqlite::TYPE_DOUBLE() && $r3->{dVal} == 2.5,
    "scalar reads a DOUBLE");

# TEXT: the library needs max_len > len and NUL-terminates without counting
# the NUL, so a sink sized exactly to the value is one byte short
my ($sink, $sinkp) = LibSqlite::sink(256);
my ($outt, $outtkeep) = LibSqlite::out_param($sink, 256);
$f->{execute_scalar}->($handle, "SELECT name FROM person WHERE id = 42",
    0, 0, $outt, $errp, 256);
my $r4 = LibSqlite::unpack_param($outt);
check($r4->{type} == LibSqlite::TYPE_TEXT() && $r4->{len} == 3 &&
      substr($sink, 0, $r4->{len}) eq "Ada", "scalar reads TEXT");

my ($tight, $tightp) = LibSqlite::sink(3);
my ($outtt, $outttkeep) = LibSqlite::out_param($tight, 3);
$f->{execute_scalar}->($handle, "SELECT name FROM person WHERE id = 42",
    0, 0, $outtt, $errp, 256);
my $r5 = LibSqlite::unpack_param($outtt);
check($r5->{len} == 0, "a sink sized to the value leaves it unwritten");

# ---- 6. reader to json ----------------------------------------------
my $jsonout = LibSqlite::out_int();
my $rowsj = $f->{execute_reader_to_json}->($handle,
    "SELECT id, name FROM person ORDER BY id", 0, 0, $jsonout, $errp, 256);
my $jsonptr = unpack('Q', substr(
    FFI::Platypus::Buffer::buffer_to_scalar($jsonout, 8), 0, 8));
my $doc = LibSqlite::take($jsonptr) // '';
check($rowsj == 1 && substr($doc, 0, 1) eq '[' &&
      index($doc, '"id": 42') >= 0 && index($doc, '"name": "Ada"') >= 0,
    "reader to json");
print "  json: $doc\n";

# ---- 7. insert json ------------------------------------------------
check($f->{insert_json}->($handle, "person",
    '[{"id": 2, "name": "Line1"}, {"id": 3, "name": "Line2"}]',
    $errp, 256) == 2, "insert_json batch");

check(LibSqlite::sqlite_core_update_json($handle, "person",
    '[{"id": 2, "name": "Updated"}, {"id": 3, "name": "Updated"}]',
    "id", $errp, 256) == 2, "update_json batch");

my ($outu, $outuk) = LibSqlite::out_param();
my $updated_rc = $f->{execute_scalar}->($handle,
    "SELECT COUNT(*) FROM person WHERE name = 'Updated'",
    0, 0, $outu, $errp, 256);
check($updated_rc == LibSqlite::SQLITE_OK() &&
    LibSqlite::unpack_param($outu)->{iVal} == 2,
    "update_json updated both rows");

# ---- 8. blob write / read -------------------------------------------
my $written = LibSqlite::out_int();
check($f->{insert_blob}->($handle, "person", "data", 2, $fixture, 0,
    $written, $errp, 256) == 1024 &&
    LibSqlite::read_int($written) == 1024, "insert_blob streams the file");

my ($dest, $destp) = LibSqlite::sink(1024);
my $copied = LibSqlite::out_int();
check($f->{get_blob}->($handle, "SELECT data FROM person WHERE id = 2",
    $destp, 1024, $copied) == LibSqlite::SQLITE_OK() &&
    LibSqlite::read_int($copied) == 1024, "get_blob reads it back");
open(my $fh, '<:raw', $fixture) or die "cannot read $fixture: $!";
my $original = do { local $/; <$fh> };
close $fh;
check($dest eq $original, "byte-for-byte round trip");

check($f->{last_insert_rowid}->($handle) > 0, "last_insert_rowid");

# ---- 9. transactions -------------------------------------------------
check($f->{commit_transaction}->($handle, $errp, 256) != LibSqlite::SQLITE_OK(),
    "commit without transaction fails");
check($f->{begin_transaction}->($handle, $errp, 256) == 1, "begin");
$f->{execute_non_query}->($handle, "INSERT INTO person(name) VALUES ('Temp')",
    0, 0, $errp, 256);
check($f->{rollback_transaction}->($handle, $errp, 256) == 1, "rollback");

my ($outr, $outrkeep) = LibSqlite::out_param();
$f->{execute_scalar}->($handle, "SELECT COUNT(*) FROM person",
    0, 0, $outr, $errp, 256);
check(LibSqlite::unpack_param($outr)->{iVal} == 3,
    "the count is back to 3 after rollback");

# ---- 10. update blob, too big ---------------------------------------
check($f->{update_blob}->($handle, "person", "data", 2, $oversize, 0,
    $written, $errp, 256) == LibSqlite::BLOB_TOO_SMALL(),
    "update_blob refuses to exceed the column");

# ---- 11. open readonly on a missing file ----------------------------
my $rcmissing = LibSqlite::out_int();
check(!defined $f->{open_readonly}->("missing.db", $rcmissing) &&
    LibSqlite::read_int($rcmissing) == LibSqlite::SQLITE_CANTOPEN(),
    "open missing file fails");

# ---- 12. multi-statement guard --------------------------------------
check($f->{execute_non_query}->($handle, "SELECT 1; SELECT 2",
    0, 0, $errp, 256) == LibSqlite::SQLITE_MISUSE(), "multi-statement rejected");

my ($outg, $outgkeep) = LibSqlite::out_param();
check($f->{execute_scalar}->($handle, "SELECT 1; SELECT 2",
    0, 0, $outg, $errp, 256) == LibSqlite::SQLITE_MISUSE(),
    "scalar also rejects multi-statement text");

# ---- 13. the three one-liner diagnostics ----------------------------
# error_code mirrors the *engine's* last result, and the guard above never
# reaches the engine, so provoke a real engine failure first.
$f->{execute_non_query}->($handle, "SELECT * FROM no_such_table",
    0, 0, $errp, 256);
check($f->{error_code}->($handle) != 0, "error_code reports the failure");
check($f->{error_code_extended}->($handle) != 0,
    "error_code_extended reports the failure");
check(defined $f->{error_message}->($handle) &&
    length $f->{error_message}->($handle), "error_message reports the last failure");
check($f->{set_busy_timeout}->($handle, 1000) == 1, "set_busy_timeout");

# string helpers
my $joined = LibSqlite::take($f->{string_concat}->("lib", "sqlite"));
check(defined $joined && $joined eq "libsqlite", "string_concat");
LibSqlite::take($f->{string_format}->("%s-%s", "42", "x"));
check(($f->{param_clean_prefix}->(":id") // '') eq "id",
    "param_clean_prefix strips the prefix");
check((LibSqlite::take($f->{utf8_to_ansi}->("Ada")) // '') eq "Ada",
    "utf8_to_ansi copies ASCII unchanged");

# ---- close -----------------------------------------------------------
check($f->{close}->($handle) == 1, "close");
for my $file ($db, $fixture, $oversize) {
    unlink $file if -e $file;
}

print "\n$checks checks, $failures failures\n";
exit($failures ? 1 : 0);

# ---- helpers --------------------------------------------------------

sub fixture_write {
    my ($path, $size) = @_;
    open(my $out, '>:raw', $path) or die "cannot write $path: $!";
    print $out pack('C*', map { $_ & 0xFF } 0 .. $size - 1);
    close $out;
}