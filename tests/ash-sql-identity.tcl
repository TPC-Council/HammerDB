#!/usr/bin/env tclsh
# Run with a Tcl interpreter that has the HammerDB sqlite3 package.
set root [file dirname [file dirname [file normalize [info script]]]]
::tcl::tm::path add [file join $root modules]
package require ashstore
package require ashcapture
package require ashreplay
proc same {a b} {if {$a ne $b} {error "Expected <$b>, got <$a>"}}
proc different {a b} {if {$a eq $b} {error "Unexpected identical IDs: $a"}}
same [ashstore::_sha256 abc] ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
same [ashstore::_sha256 ""] e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
same [ashstore::_sha256 [string repeat abc 1000]] 328de8f1895f8bb09f6e6b4c2012ef2b2a6f067cd002794b750aa040a6f6d8bd
set a {CALL NEWORD(1293,1536,2,385,6,@disc,@last,@credit,@dtax,@wtax,@next_o_id,str_to_date(20261213085800,'%Y%m%d%H%i%s'))}
set b {CALL NEWORD(3,10,12,999,4,@disc,@last,@credit,@dtax,@wtax,@next_o_id,str_to_date(20261213095500,'%Y%m%d%H%i%s'))}
set c {CALL PAYMENT(1,2)}
same [ashstore::sql_text_key $a] [ashstore::sql_text_key $b]
different [ashstore::sql_text_key $a] [ashstore::sql_text_key $c]
same [ashstore::sql_text_key {SELECT * FROM t WHERE a=1 AND b='a''b' AND c=1.23e-4}] [ashstore::sql_text_key {SELECT * FROM t WHERE a=9 AND b='c' AND c=4.2e+1}]
different [ashstore::sql_text_key {SELECT "a" FROM t}] [ashstore::sql_text_key {SELECT "b" FROM t}]
different [ashstore::sql_text_key {SELECT 123foo FROM t}] [ashstore::sql_text_key {SELECT 999foo FROM t}]
same [ashstore::mysql_sql_identity [dict create digest abc sql_text $a]] abc
same [ashstore::mysql_sql_identity [dict create digest "" sql_text $a _nulls digest]] [ashstore::sql_text_key $a]
same [ashstore::mysql_sql_identity [dict create digest "" sql_text "" _nulls {digest sql_text digest_text}]] ""
proc sample {id sid ts event sql {digest ""}} {
    set nulls {}
    if {$digest eq ""} {lappend nulls digest}
    if {$sql eq ""} {lappend nulls sql_text digest_text}
    dict create ash_id $id processlist_id $sid _epoch $ts ash_time $ts wait_event_type $event wait_event $event sql_text $sql digest_text $sql digest $digest command Query user root host localhost _nulls $nulls
}
set raw [list [sample 1 15 100.0 wait/io/table/sql/handler {UPDATE t SET x=1}] \
    [sample 2 15 100.0 wait/io/file/innodb/data $a] \
    [sample 3 15 100.0 wait/io/file/innodb/data ""] \
    [sample 4 16 100.0 CPU $b] \
    [sample 5 15 105.0 CPU $a] \
    [sample 6 15 105.0 wait/synch/mutex/innodb/a ""] \
    [sample 7 16 105.0 CPU $c abc]]
set retained [ashcapture::deduplicate_samples $raw]
same [llength $retained] 4
same [dict get [lindex $retained 0] ash_id] 2
same [dict get [lindex $retained 0] wait_event] wait/io/file/innodb/data
same [dict get [lindex $retained 2] ash_id] 6
same [dict get [lindex $retained 2] sql_text] ""
sqlite3 testdb :memory:
testdb eval {CREATE TABLE JOBMAIN(jobid TEXT PRIMARY KEY); INSERT INTO JOBMAIN VALUES ('test')}
ashstore::begin testdb test maria [dict create run_start 100]
ashstore::append testdb test samples $retained
same [testdb onecolumn {SELECT count(*) FROM JOBASH WHERE source='samples'}] 4
same [testdb onecolumn {SELECT count(*) FROM JOBASH WHERE source='samples' AND sql_id<>''}] 3
set rows [ashstore::rows testdb test samples]
set id [ashstore::sql_text_key $a]
same [testdb onecolumn {SELECT count(*) FROM JOBASH WHERE sql_id=$id}] 2
set meta [dict create source_collation binary server_timezone :UTC run_start 100 run_end 110 server_now 110 bucket_secs 15 chart_rows {}]
foreach provider {maria mysql vsql} {
    set report [ashreplay::query $provider ash_sqldetails $rows {} $meta {}]
    set counts {}
    foreach row $report {dict set counts [dict get $row queryid] [dict get $row total]}
    same [dict get $counts $id] 2
    same [dict get $counts abc] 1
    set text [ashreplay::query $provider ash_sqltxt $rows {} $meta [dict create sql_id $id]]
    same [expr {[llength $text] > 0}] 1
    same [ashreplay::query $provider ash_sqlstats $rows {} $meta [dict create sql_id $id]] {}
}
testdb close
puts "ASH SQL identity regression tests passed"
