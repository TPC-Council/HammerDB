# Run with tclsh and the SQLite Tcl binding. No server required.
package require sqlite3
set modules [file join [file dirname [info script]] .. modules]
foreach m {ashcapture ashstore ashreplay} {source [file join $modules $m-1.0.tm]}
proc check {condition} {
    if {![uplevel 1 [list expr $condition]]} {error "Failed: $condition"}
}
sqlite3 db :memory:
# Exercise the actual sampler SELECT, adapting only LEFT to SQLite substr.
db eval {
    ATTACH DATABASE ':memory:' AS performance_schema;
    CREATE TABLE performance_schema.threads (
        THREAD_ID, PROCESSLIST_ID, PROCESSLIST_USER, PROCESSLIST_HOST,
        PROCESSLIST_DB, PROCESSLIST_COMMAND, PROCESSLIST_STATE, TYPE);
    CREATE TABLE performance_schema.events_waits_current
        (THREAD_ID, EVENT_ID, END_EVENT_ID, EVENT_NAME);
    CREATE TABLE performance_schema.events_statements_current
        (THREAD_ID, EVENT_ID, END_EVENT_ID, SQL_TEXT, DIGEST_TEXT, DIGEST);
    INSERT INTO performance_schema.threads VALUES
        (1,10,'u','host','db','Query','Commit','FOREGROUND'),
        (2,11,'u','host','db','Query','Executing','FOREGROUND'),
        (3,12,'u','host','db','Sleep','','FOREGROUND');
    INSERT INTO performance_schema.events_waits_current VALUES
        (1,11,NULL,'wait/io/table/sql/handler'),
        (1,12,NULL,'wait/synch/cond/sql/THD::COND_wakeup_ready'),
        (1,13,14,'completed'),(2,5,6,'completed');
    INSERT INTO performance_schema.events_statements_current VALUES
        (1,1,NULL,'CALL p()',NULL,'outer'),
        (1,2,NULL,'UPDATE t SET a=1',NULL,'inner'),
        (1,3,4,'completed',NULL,'old'),(2,1,2,'stale',NULL,'old');
}
set sql [::ashcapture::mysql_event_sql]
set sql [string range $sql [string first SELECT $sql] end]
regsub -all {LEFT\(([[:alnum:]_.]+), *4096\)} $sql {substr(\1,1,4096)} sql
db eval "CREATE TEMP TABLE result AS $sql"
check {[db onecolumn {SELECT count(*) FROM result}] == 2}
# Expressions in the native SELECT have no aliases. Inspect by position.
set row [db eval {SELECT * FROM result WHERE THREAD_ID=1}]
check {[lindex $row 8] eq "wait/synch/cond/sql/THD::COND_wakeup_ready"}
check {[lindex $row 9] eq "UPDATE t SET a=1" && [lindex $row 11] eq "inner"}
set row [db eval {SELECT * FROM result WHERE THREAD_ID=2}]
check {[lindex $row 8] eq "CPU" && [lindex $row 9] eq ""}

# Nested handler + condition, each represented by two SQL frames.
db eval {
    CREATE TABLE JOBASH(jobid,source,sample_time REAL,session_id TEXT,
        sample_key TEXT,row_order,sql_id,event_name,event_type,payload);
    INSERT INTO JOBASH VALUES
      ('j','samples',10.5,'1','7',0,'outer','wait/io/table/sql/handler','wait/io/table/sql/handler','a'),
      ('j','samples',10.5,'1','8',1,'inner','wait/io/table/sql/handler','wait/io/table/sql/handler','b'),
      ('j','samples',10.5,'1','9',2,'outer','wait/synch/cond/x','wait/synch/cond/x','c'),
      ('j','samples',10.5,'1','10',3,'inner','wait/synch/cond/x','wait/synch/cond/x','d'),
      ('j','samples',10.5,'2','11',4,'other','CPU','CPU','e'),
      ('j','samples',15.5,'1','12',0,'outer','CPU','CPU','f'),
      ('j','samples',20.5,NULL,'13',0,'x','CPU','CPU','g'),
      ('j','samples',20.5,NULL,'14',1,'y','CPU','CPU','h'),
      ('other','samples',10.5,'1','15',0,'outer','CPU','CPU','i');
}
set chart {{sample_id 11 wait_event_type Table_IO AAS 0.667}
           {sample_id 11 wait_event_type Cond AAS 0.667}
           {sample_id 11 wait_event_type CPU AAS 0.333}}
lassign [ashstore::legacy_summary db j 10 16 $chart] n adjusted
check {$n == 3 && [llength $adjusted] == 2}
check {[dict get [lindex $adjusted 0] AAS] == 0.334}
check {[dict get [lindex $adjusted 1] AAS] == 0.333}
check {[ashstore::legacy_samples db j 10 21 {}] eq "d e f g h"}
check {[ashstore::legacy_samples db j 10 16 {detail_only 1 sql_id outer}] eq "f"}
check {[ashstore::legacy_samples db j 10 16 {detail_only 1 session_id 1}] eq "d f"}
check {[ashstore::legacy_samples db j 10 16 {detail_only 1 event_id wait/synch/cond/x}] eq "d"}
check {[db onecolumn {SELECT count(*) FROM JOBASH}] == 9}
db close
puts "ASH session cardinality tests passed"
