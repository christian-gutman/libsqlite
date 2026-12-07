#!/usr/bin/env tclsh8.6
# Canonical libsqlite3 flow in Tcl (see bindings/README.md, CONTRACT.md).
#
# Run:     tclsh8.6 example_full.tcl <path-to-libsqlite3.so|dll|dylib>
# Exit code = number of failed checks (0 on success).

source [file join [file dirname [file normalize [info script]]] libsqlite.tcl]

set checks 0
set failures 0

proc check {cond msg} {
    global checks failures
    incr checks
    # `expr {$cond ? ...}` does not work: expr substitutes the variable once
    # and never re-parses the fragment it inserts, so a condition passed as
    # `{$handle > 0}` reaches it as a bare word. Evaluating in the caller's
    # scope, where the reference is still live, is the idiom that works.
    if {[uplevel 1 [list expr $cond]]} {
        puts "  ok   - $msg"
    } else {
        puts "  FAIL - $msg"
        incr failures
    }
}

set db "tcl_demo.db"
set fixture "tcl_fixture.bin"
set oversize "tcl_oversize.bin"
foreach f [list $db $fixture $oversize] {
    if {[file exists $f]} { file delete $f }
}
proc fixture_write {path size} {
    set fh [open $path wb]
    fconfigure $fh -translation binary
    puts -nonewline $fh [binary format c* [lrepeat $size 0]]
    fconfigure $fh -translation auto
    close $fh
}
# 1024 bytes with embedded 0x00, so a C-string read would stop early
proc fixture_build {path size} {
    set bytes {}
    for {set i 0} {$i < $size} {incr i} { lappend bytes [expr {$i & 0xFF}] }
    set fh [open $path wb]
    fconfigure $fh -translation binary
    puts -nonewline $fh [binary format c* $bytes]
    close $fh
}
fixture_build $fixture 1024
fixture_build $oversize 2048

puts "libsqlite3 Tcl binding"
puts "  library [lsqlite_version] / engine [lsqlite_sqlite_version]"

# the layout assert: the shim's whole correctness rests on these offsets
if {![string match "size=40*" [lsqlite_layout]]} {
    puts "FAIL - the sqlite_core_param_t layout drifted: [lsqlite_layout]"
    exit 1
}

# ---- 1. open -----------------------------------------------------------
set handle [lsqlite_open_or_create $db]
check {$handle > 0} "open_or_create"

# the error buffer is C memory, not a Tcl string: critcl hands a `char*`
# argument the bytes of the object, and the library writes into them
set err [lsqlite_buf [lsqlite_errbuf_size]]

# ---- 2. DDL ------------------------------------------------------------
check {[lsqlite_execute_command $handle \
    "CREATE TABLE person(id INTEGER PRIMARY KEY, name TEXT, data BLOB)" \
    $err [lsqlite_errbuf_size]] == $SQLITE_OK} "create table"

# ---- 3. named parameters -----------------------------------------------
set params [lsqlite_params id $TYPE_INT 42 name $TYPE_TEXT "Ada"]
check {[lsqlite_execute_non_query $handle \
    "INSERT INTO person(id, name) VALUES (:id, :name)" \
    $params 2 $err [lsqlite_errbuf_size]] == 1} "named parameter insert"
lsqlite_params_del $params

# ---- 4. reader ---------------------------------------------------------
set seen 0
set stopped 0
lsqlite_set_reader ::on_row
proc on_row {stmt columns hasrows} {
    global seen
    if {$hasrows != 0} { incr seen }
    return 0
}
proc on_row_abort {stmt columns hasrows} {
    global stopped
    incr stopped
    return 1
}
set reader [lsqlite_row_cb_ptr]
set rows [lsqlite_execute_reader $handle \
    "SELECT id, name FROM person ORDER BY id" 0 0 $reader 0 \
    $err [lsqlite_errbuf_size]]
check {$rows == 1 && $seen == 1} "reader visits the row"

lsqlite_set_reader ::on_row_abort
lsqlite_execute_reader $handle \
    "SELECT id, name FROM person ORDER BY id" 0 0 $reader 0 \
    $err [lsqlite_errbuf_size]
check {$stopped == 1} "a non-zero callback return aborts the reader"
lsqlite_set_reader ::on_row

# ---- 5. scalar ---------------------------------------------------------
set out [lsqlite_params_new 1]
set s1 [lsqlite_execute_scalar $handle "SELECT COUNT(*) FROM person" \
    0 0 $out $err [lsqlite_errbuf_size]]
check {$s1 == $SQLITE_OK && [lsqlite_param_type $out 0] == $TYPE_INT && \
    [lsqlite_param_ival $out 0] == 1} "scalar counts rows"

# an aggregate always returns a row, so the empty case needs a column query
lsqlite_param_out $out 0 0 0
set s2 [lsqlite_execute_scalar $handle "SELECT name FROM person WHERE 1 = 0" \
    0 0 $out $err [lsqlite_errbuf_size]]
check {$s2 == $SQLITE_OK && [lsqlite_param_type $out 0] == $TYPE_NULL} \
    "scalar over an empty result set is SQLITE_OK with TYPE_NULL"

lsqlite_param_out $out 0 0 0
set s3 [lsqlite_execute_scalar $handle "SELECT NULL FROM person WHERE id = 42" \
    0 0 $out $err [lsqlite_errbuf_size]]
check {[lsqlite_param_type $out 0] == $TYPE_NULL} "scalar reports a NULL column"

lsqlite_param_out $out 0 0 0
set s4 [lsqlite_execute_scalar $handle "SELECT 2.5" 0 0 $out \
    $err [lsqlite_errbuf_size]]
check {[lsqlite_param_type $out 0] == $TYPE_DOUBLE && \
    [lsqlite_param_dval $out 0] == 2.5} "scalar reads a DOUBLE"

# TEXT: the library needs max_len > len and NUL-terminates without counting
# the NUL, so a sink sized exactly to the value is one byte short
set sink [lsqlite_buf 256]
lsqlite_param_out $out 0 $sink 256
lsqlite_execute_scalar $handle "SELECT name FROM person WHERE id = 42" \
    0 0 $out $err [lsqlite_errbuf_size]
set tlen [lsqlite_param_len $out 0]
check {[lsqlite_param_type $out 0] == $TYPE_TEXT && $tlen == 3 && \
    [lsqlite_buf_read $sink $tlen] eq "Ada"} "scalar reads TEXT"

set tight [lsqlite_buf 3]
lsqlite_param_out $out 0 $tight 3
lsqlite_execute_scalar $handle "SELECT name FROM person WHERE id = 42" \
    0 0 $out $err [lsqlite_errbuf_size]
check {[lsqlite_param_len $out 0] == 0} "a sink sized to the value leaves it unwritten"

# ---- 6. reader to json -------------------------------------------------
set jsonslot [lsqlite_buf 8]
set rowsj [lsqlite_execute_reader_to_json $handle \
    "SELECT id, name FROM person ORDER BY id" 0 0 $jsonslot \
    $err [lsqlite_errbuf_size]]
set jsonptr [lsqlite_read_ptr_slot $jsonslot]
set doc [lsqlite_read_ptr $jsonptr]
lsqlite_string_free $jsonptr
# braced literals, not escaped quotes: the condition travels through
# `uplevel expr` and Tcl's expr does not like \" inside its own strings
check {$rowsj == 1 && [string range $doc 0 0] eq "\[" && \
    [string first {"id": 42} $doc] >= 0 && \
    [string first {"name": "Ada"} $doc] >= 0} "reader to json"
puts "  json: $doc"

# ---- 7. insert json ----------------------------------------------------
check {[lsqlite_insert_json $handle "person" \
    {[{"id": 2, "name": "Line1"}, {"id": 3, "name": "Line2"}]} \
    $err [lsqlite_errbuf_size]] == 2} "insert_json batch"

check {[lsqlite_update_json $handle "person" \
    {[{"id": 2, "name": "Updated"}, {"id": 3, "name": "Updated"}]} \
    "id" $err [lsqlite_errbuf_size]] == 2} "update_json batch"

lsqlite_param_out $out 0 0 0
set updated_rc [lsqlite_execute_scalar $handle \
    "SELECT COUNT(*) FROM person WHERE name = 'Updated'" \
    0 0 $out $err [lsqlite_errbuf_size]]
check {$updated_rc == $SQLITE_OK && [lsqlite_param_ival $out 0] == 2} \
    "update_json updated both rows"

# ---- 8. blob write / read ----------------------------------------------
set written [lsqlite_buf 8]
check {[lsqlite_insert_blob $handle "person" "data" 2 $fixture 0 \
    $written $err [lsqlite_errbuf_size]] == 1024 && \
    [lsqlite_read_int_slot $written] == 1024} "insert_blob streams the file"

set dest [lsqlite_buf 1024]
set copied [lsqlite_buf 8]
set r9 [lsqlite_get_blob $handle "SELECT data FROM person WHERE id = 2" \
    $dest 1024 $copied]
check {$r9 == $SQLITE_OK && [lsqlite_read_int_slot $copied] == 1024} \
    "get_blob reads it back"
set fh [open $fixture rb]
fconfigure $fh -translation binary
set original [read $fh]
close $fh
# Compared as hex, not with `eq`: Tcl's `string equal` compares by UTF-8
# characters, and a binary payload is not guaranteed to survive that - the
# two strings below hold the same bytes and still compare unequal until they
# are encoded.
check {[binary encode hex [lsqlite_buf_read $dest [lsqlite_read_int_slot $copied]]] eq \
       [binary encode hex $original]} \
    "byte-for-byte round trip"

check {[lsqlite_last_insert_rowid $handle] > 0} "last_insert_rowid"

# ---- 9. transactions ---------------------------------------------------
check {[lsqlite_commit_transaction $handle $err [lsqlite_errbuf_size]] != $SQLITE_OK} \
    "commit without transaction fails"
check {[lsqlite_begin_transaction $handle $err [lsqlite_errbuf_size]] == 1} "begin"
lsqlite_execute_non_query $handle \
    "INSERT INTO person(name) VALUES ('Temp')" 0 0 $err [lsqlite_errbuf_size]
check {[lsqlite_rollback_transaction $handle $err [lsqlite_errbuf_size]] == 1} "rollback"

lsqlite_param_out $out 0 0 0
lsqlite_execute_scalar $handle "SELECT COUNT(*) FROM person" 0 0 $out \
    $err [lsqlite_errbuf_size]
check {[lsqlite_param_ival $out 0] == 3} "the count is back to 3 after rollback"

# ---- 10. update blob, too big ------------------------------------------
check {[lsqlite_update_blob $handle "person" "data" 2 $oversize 0 \
    $written $err [lsqlite_errbuf_size]] == $BLOB_TOO_SMALL} \
    "update_blob refuses to exceed the column"

# ---- 11. open readonly on a missing file -------------------------------
check {[lsqlite_open_readonly "missing.db"] == 0} "open missing file fails"

# ---- 12. multi-statement guard -----------------------------------------
check {[lsqlite_execute_non_query $handle "SELECT 1; SELECT 2" \
    0 0 $err [lsqlite_errbuf_size]] == $SQLITE_MISUSE} "multi-statement rejected"

lsqlite_param_out $out 0 0 0
check {[lsqlite_execute_scalar $handle "SELECT 1; SELECT 2" \
    0 0 $out $err [lsqlite_errbuf_size]] == $SQLITE_MISUSE} \
    "scalar also rejects multi-statement text"

# ---- 13. the three one-liner diagnostics -------------------------------
# error_code mirrors the *engine's* last result, and the guard above never
# reaches the engine, so provoke a real engine failure first.
lsqlite_execute_non_query $handle "SELECT * FROM no_such_table" \
    0 0 $err [lsqlite_errbuf_size]
check {[lsqlite_error_code $handle] != 0} "error_code reports the failure"
check {[lsqlite_error_code_extended $handle] != 0} \
    "error_code_extended reports the failure"
check {[string length [lsqlite_error_message $handle]] > 0} \
    "error_message reports the last failure"
check {[lsqlite_set_busy_timeout $handle 1000] == 1} "set_busy_timeout"

# string helpers: both are heap-owned, so take() copies and releases
set joined [lsqlite_take [lsqlite_string_concat "lib" "sqlite"]]
check {$joined eq "libsqlite"} "string_concat"
# the variadic one: an int and a string, which is the arity the shim exposes
set formatted [lsqlite_take [lsqlite_string_format "%d-%s" 42 "x"]]
check {$formatted eq "42-x"} "string_format takes an int and a string"
check {[lsqlite_param_clean_prefix ":id"] eq "id"} \
    "param_clean_prefix strips the prefix"
set ansi [lsqlite_take [lsqlite_string_utf8_to_ansi "Ada"]]
check {$ansi eq "Ada"} "utf8_to_ansi copies ASCII unchanged"

# ---- close -------------------------------------------------------------
check {[lsqlite_close $handle] == 1} "close"
foreach f [list $db $fixture $oversize] {
    if {[file exists $f]} { file delete $f }
}

puts "\n$checks checks, $failures failures"
exit [expr {$failures > 0 ? 1 : 0}]