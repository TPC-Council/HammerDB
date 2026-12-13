# Persistent copies of the existing database ASH sources, not a sampler.
package require sqlite3
package provide ashstore 1.0
namespace eval ashstore {
    namespace export init begin append append_snapshot finish rows metadata update_metadata delete

    proc init {db} {
        $db transaction immediate {
            $db eval {
                CREATE TABLE IF NOT EXISTS JOBASH (
                    jobid TEXT NOT NULL,
                    source TEXT NOT NULL,
                    sample_key TEXT NOT NULL,
                    sample_time REAL NOT NULL,
                    row_order INTEGER NOT NULL DEFAULT 0,
                    sql_id TEXT,
                    session_id TEXT,
                    event_type TEXT,
                    event_name TEXT,
                    payload TEXT NOT NULL,
                    PRIMARY KEY(jobid, source, sample_key),
                    FOREIGN KEY(jobid) REFERENCES JOBMAIN(jobid)
                );
                CREATE INDEX IF NOT EXISTS JOBASH_TIME ON JOBASH(jobid,source,sample_time);
                CREATE INDEX IF NOT EXISTS JOBASH_SQL ON JOBASH(jobid,sql_id,sample_time);
                CREATE INDEX IF NOT EXISTS JOBASH_SOURCE_SQL ON JOBASH(jobid,source,sql_id,sample_time DESC);
                CREATE INDEX IF NOT EXISTS JOBASH_SOURCE_EVENT ON JOBASH(jobid,source,event_name,sample_time);
                CREATE INDEX IF NOT EXISTS JOBASH_SESSION ON JOBASH(jobid,session_id,sample_time);
                CREATE INDEX IF NOT EXISTS JOBASH_SOURCE_SESSION ON JOBASH(jobid,source,session_id,sample_time);
                CREATE TABLE IF NOT EXISTS JOBASHINFO (
                    jobid TEXT PRIMARY KEY,
                    database TEXT NOT NULL,
                    state TEXT NOT NULL,
                    started_at REAL NOT NULL,
                    ended_at REAL,
                    error TEXT NOT NULL DEFAULT '',
                    metadata TEXT NOT NULL,
                    FOREIGN KEY(jobid) REFERENCES JOBMAIN(jobid)
                );
            }
            if {![$db onecolumn {SELECT count(*) FROM pragma_table_info('JOBASH') WHERE name='row_order'}]} {
                $db eval {ALTER TABLE JOBASH ADD COLUMN row_order INTEGER NOT NULL DEFAULT 0}
            }
            $db eval {CREATE INDEX IF NOT EXISTS JOBASH_ORDER ON JOBASH(jobid,source,sample_time,row_order)}
            if {[$db onecolumn {SELECT count(*) FROM sqlite_master WHERE type='table' AND name='JOBCI'}]} {
                if {![$db onecolumn {SELECT count(*) FROM pragma_table_info('JOBCI') WHERE name='collect_ash'}]} {
                    $db eval {ALTER TABLE JOBCI ADD COLUMN collect_ash INTEGER NOT NULL DEFAULT 0}
                }
            }
        }
    }

    proc getfirst {record keys {default ""}} {
        foreach key $keys {
            if {[dict exists $record $key]} {return [dict get $record $key]}
        }
        return $default
    }


    # Keep native digests unchanged. A text-derived identity is separate
    # from the native digest, including its captured collation metadata.
    proc mysql_sql_text {record} {
        set nulls [expr {[dict exists $record _nulls] ? [dict get $record _nulls] : {}}]
        foreach col {sql_text digest_text} {
            if {[dict exists $record $col] && $col ni $nulls} {
                set text [dict get $record $col]
                if {[string trim $text] ne ""} {return $text}
            }
        }
        return ""
    }

    proc _ror32 {x n} {
        expr {(($x >> $n) | ($x << (32-$n))) & 0xffffffff}
    }

    # Portable SHA-256 with no additional runtime package dependency.
    # Cache normalized templates, not variable literal values in calls.
    proc _sha256 {text} {
        set bytes [encoding convertto utf-8 $text]
        set bits [expr {8*[string length $bytes]}]
        ::append bytes [binary format H2 80]
        set padding [expr {(56-[string length $bytes]%64+64)%64}]
        ::append bytes [string repeat [binary format H2 00] $padding]
        ::append bytes [binary format I2 [list [expr {$bits >> 32}] [expr {$bits & 0xffffffff}]]]
        set h {0x6a09e667 0xbb67ae85 0x3c6ef372 0xa54ff53a 0x510e527f 0x9b05688c 0x1f83d9ab 0x5be0cd19}
        set k {
            0x428a2f98 0x71374491 0xb5c0fbcf 0xe9b5dba5 0x3956c25b 0x59f111f1 0x923f82a4 0xab1c5ed5
            0xd807aa98 0x12835b01 0x243185be 0x550c7dc3 0x72be5d74 0x80deb1fe 0x9bdc06a7 0xc19bf174
            0xe49b69c1 0xefbe4786 0x0fc19dc6 0x240ca1cc 0x2de92c6f 0x4a7484aa 0x5cb0a9dc 0x76f988da
            0x983e5152 0xa831c66d 0xb00327c8 0xbf597fc7 0xc6e00bf3 0xd5a79147 0x06ca6351 0x14292967
            0x27b70a85 0x2e1b2138 0x4d2c6dfc 0x53380d13 0x650a7354 0x766a0abb 0x81c2c92e 0x92722c85
            0xa2bfe8a1 0xa81a664b 0xc24b8b70 0xc76c51a3 0xd192e819 0xd6990624 0xf40e3585 0x106aa070
            0x19a4c116 0x1e376c08 0x2748774c 0x34b0bcb5 0x391c0cb3 0x4ed8aa4a 0x5b9cca4f 0x682e6ff3
            0x748f82ee 0x78a5636f 0x84c87814 0x8cc70208 0x90befffa 0xa4506ceb 0xbef9a3f7 0xc67178f2
        }
        for {set offset 0} {$offset < [string length $bytes]} {incr offset 64} {
            binary scan $bytes [format {@%dIu16} $offset] w
            for {set i 16} {$i < 64} {incr i} {
                set x [lindex $w [expr {$i-15}]]
                set y [lindex $w [expr {$i-2}]]
                set s0 [expr {[_ror32 $x 7] ^ [_ror32 $x 18] ^ ($x >> 3)}]
                set s1 [expr {[_ror32 $y 17] ^ [_ror32 $y 19] ^ ($y >> 10)}]
                lappend w [expr {([lindex $w [expr {$i-16}]]+$s0+[lindex $w [expr {$i-7}]]+$s1)&0xffffffff}]
            }
            lassign $h a b c d e f g z
            foreach wi $w ki $k {
                set s1 [expr {[_ror32 $e 6] ^ [_ror32 $e 11] ^ [_ror32 $e 25]}]
                set ch [expr {($e & $f) ^ ((~$e) & $g)}]
                set t1 [expr {($z+$s1+$ch+$ki+$wi)&0xffffffff}]
                set s0 [expr {[_ror32 $a 2] ^ [_ror32 $a 13] ^ [_ror32 $a 22]}]
                set maj [expr {($a & $b) ^ ($a & $c) ^ ($b & $c)}]
                set t2 [expr {($s0+$maj)&0xffffffff}]
                set z $g; set g $f; set f $e; set e [expr {($d+$t1)&0xffffffff}]
                set d $c; set c $b; set b $a; set a [expr {($t1+$t2)&0xffffffff}]
            }
            set next {}
            foreach x $h y [list $a $b $c $d $e $f $g $z] {lappend next [expr {($x+$y)&0xffffffff}]}
            set h $next
        }
        set result ""
        foreach x $h {::append result [format %08x $x]}
        return $result
    }

    variable text_ids {}
    proc _text_id {canonical} {
        variable text_ids
        if {[dict exists $text_ids $canonical]} {return [dict get $text_ids $canonical]}
        set id "text:[_sha256 $canonical]"
        if {[dict size $text_ids] >= 512} {set text_ids {}}
        dict set text_ids $canonical $id
        return $id
    }

    # Approximate template, not a replacement for the server SQL parser.
    # Normalize numbers and single-quoted literals; preserve identifiers,
    # comments and ambiguous double-quoted tokens.
    proc sql_text_key {sql} {
        set number {(?:0[xX][0-9a-fA-F]+|0[bB][01]+|(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?)}
        set pattern {`(?:``|[^`])*`|"(?:""|\\.|[^"\\])*"|'(?:''|\\.|[^'\\])*'|/\*(?:[^*]|\*+[^*/])*\*+/|--[ \t][^\r\n]*|#[^\r\n]*|}
        ::append pattern $number {(?![[:alnum:]_$])|[[:alnum:]_$]+|\S}
        set tokens {}
        foreach token [regexp -all -inline -- $pattern $sql] {
            if {$token in {"'" "\"" "`"}} {
                return [_text_id [list raw $sql]]
            }
            if {[string index $token 0] eq "'" || [regexp -- [format {^%s$} $number] $token]} {
                lappend tokens ?
            } else {
                lappend tokens $token
            }
        }
        return [_text_id [list normalized {*}$tokens]]
    }

    proc mysql_sql_identity {record} {
        if {[dict exists $record _ash_sql_id]} {return [dict get $record _ash_sql_id]}
        set nulls [expr {[dict exists $record _nulls] ? [dict get $record _nulls] : {}}]
        if {[dict exists $record digest] && "digest" ni $nulls && [dict get $record digest] ne ""} {
            return [dict get $record digest]
        }
        set text [mysql_sql_text $record]
        if {$text eq ""} {return ""}
        return [sql_text_key $text]
    }

    proc begin {db jobid database metadata} {
        init $db
        if {![$db onecolumn {SELECT count(*) FROM JOBMAIN WHERE jobid=$jobid}]} {
            error "ASH requires an existing benchmark Job ID"
        }
        if {$database ni {pg mysql maria vsql}} {error "ASH is unavailable for this database"}
        set started [getfirst $metadata {run_start server_now} [expr {[clock milliseconds]/1000.0}]]
        $db eval {INSERT INTO JOBASHINFO(jobid,database,state,started_at,metadata)
                  VALUES($jobid,$database,'running',$started,$metadata)}
    }

    proc append {db jobid source records} {
        if {$source ni {samples sqlstats chart plans}} {error "Unknown ASH storage source"}
        if {![llength $records]} {return 0}
        # Validate the entire batch before writing any part of it. A malformed
        # transfer must not silently turn a partially stored batch into success.
        set batch {}
        set ordinal 0
        foreach record $records {
            if {[catch {dict size $record}]} {error "ASH transfer row must be a native column dictionary"}
            set sample_time [getfirst $record {_epoch _poll_epoch}]
            if {![string is double -strict $sample_time] || [catch {expr {abs($sample_time)<Inf}} finite] || !$finite} {
                error "ASH transfer requires its database timestamp in _epoch"
            }
            set sql_id [getfirst $record {queryid QueryID query_id digest}]
            if {$source eq "samples" && [dict exists $record ash_id] && [dict exists $record digest]} {
                set sql_id [mysql_sql_identity $record]
                dict set record _ash_sql_id $sql_id
            }
            set session_id [getfirst $record {pid processlist_id thread_id}]
            set event_type [getfirst $record {wait_event_type}]
            set event_name [getfirst $record {wait_event}]
            set row_order [getfirst $record {_native_row_index} $ordinal]
            if {![string is integer -strict $row_order] || $row_order < 0} {
                error "ASH transfer row order must be a nonnegative integer"
            }
            incr ordinal
            if {$source eq "chart"} {dict set record _native_row_index $row_order}
            # Native MySQL ash_id is exact. Other sources retain a canonical
            # full native row identity so overlapping exports are idempotent.
            if {$source eq "samples" && [dict exists $record ash_id]} {
                set key [dict get $record ash_id]
            } else {
                set native {}
                foreach name [lsort [dict keys $record]] {
                    if {$source eq "samples" && [string match _* $name] && $name ne "_nulls"} continue
                    dict set native $name [dict get $record $name]
                }
                set key $native
            }
            lappend batch [list $key $sample_time $row_order $sql_id $session_id $event_type $event_name $record]
        }
        set inserted 0
        $db transaction immediate {
            if {![$db onecolumn {SELECT count(*) FROM JOBASHINFO WHERE jobid=$jobid}]} {
                error "ASH capture has not been initialized for this Job"
            }
            foreach values $batch {
                lassign $values sample_key sample_time row_order sql_id session_id event_type event_name payload
                $db eval {INSERT OR IGNORE INTO JOBASH
                    (jobid,source,sample_key,sample_time,row_order,sql_id,session_id,event_type,event_name,payload)
                    VALUES($jobid,$source,$sample_key,$sample_time,$row_order,$sql_id,$session_id,$event_type,$event_name,$payload)}
                incr inserted [$db changes]
            }
        }
        return $inserted
    }

    proc finish {db jobid {state complete} {error ""}} {
        if {$state ni {complete cancelled error failed}} {error "Invalid ASH capture completion state"}
        set ended [expr {[clock milliseconds]/1000.0}]
        set metadata [$db onecolumn {SELECT metadata FROM JOBASHINFO WHERE jobid=$jobid}]
        if {[dict exists $metadata run_end]} {
            set native_end [dict get $metadata run_end]
            if {![string is double -strict $native_end] ||
                [catch {expr {abs($native_end)<Inf}} finite] || !$finite} {
                error "ASH completion requires a finite native server timestamp"
            }
            set ended $native_end
        }
        $db eval {UPDATE JOBASHINFO SET state=$state,ended_at=$ended,error=$error
                  WHERE jobid=$jobid AND state='running'}
    }

    proc update_metadata {db jobid values} {
        $db transaction immediate {
            set metadata [$db onecolumn {SELECT metadata FROM JOBASHINFO WHERE jobid=$jobid}]
            if {$metadata eq ""} {error "ASH capture has not been initialized for this Job"}
            set metadata [dict merge $metadata $values]
            set started [getfirst $metadata {run_start server_now}]
            $db eval {UPDATE JOBASHINFO SET metadata=$metadata,started_at=$started
                      WHERE jobid=$jobid AND state='running'}
        }
    }

    proc append_snapshot {db jobid source records values} {
        # SQLite's Tcl transaction command supports nested transactions. Keep
        # the completion marker atomic with the batch, even when it is empty.
        set inserted 0
        $db transaction immediate {
            set inserted [append $db $jobid $source $records]
            update_metadata $db $jobid $values
        }
        return $inserted
    }

    # Legacy MySQL-family samples lack P_S nesting IDs. Prefer a specific
    # wait over the enclosing table handler, then the latest native ash_id
    # as a deterministic tie-breaker. Never collapse missing session IDs.
    # Rank before filtering by SQL/event so drill-downs agree with totals.
    proc legacy_ranked {} {
        return {WITH ranked AS (
            SELECT rowid AS rid, sample_time, event_type,
                   row_number() OVER (
                       PARTITION BY sample_time, session_id,
                         CASE WHEN coalesce(session_id,'')='' THEN rowid END
                       ORDER BY CASE event_name
                           WHEN 'idle/waiting' THEN 3 WHEN 'CPU' THEN 2
                           WHEN 'wait/io/table/sql/handler' THEN 1 ELSE 0 END,
                         CAST(sample_key AS INTEGER) DESC, rowid DESC
                   ) AS rn
            FROM JOBASH
            WHERE jobid=$jobid AND source='samples'
              AND sample_time BETWEEN $begin AND $end
        )}
    }

    proc legacy_samples {db jobid begin end options} {
        set query [legacy_ranked]
        ::append query { SELECT j.payload FROM ranked r JOIN JOBASH j ON j.rowid=r.rid WHERE r.rn=1}
        if {[dict exists $options detail_only] && [dict get $options detail_only]} {
            foreach {key column} {sql_id sql_id event_id event_name session_id session_id} {
                if {[dict exists $options $key]} {
                    set value [dict get $options $key]
                    ::append query " AND j.$column=\$value"
                    break
                }
            }
        }
        ::append query { ORDER BY j.sample_time,j.row_order,j.sample_key}
        return [$db eval $query]
    }

    # Keep the native time grid, capture windows and polling weights.
    # Each chart row is labelled with CEILING(UNIX_TIMESTAMP(ash_time)).
    # Scale its original AAS by the surviving fraction in that wait class.
    proc legacy_summary {db jobid begin end chart} {
        set query [legacy_ranked]
        ::append query { SELECT sample_time,event_type,count(*) AS n,sum(rn=1) AS kept
                         FROM ranked GROUP BY sample_time,event_type}
        set total 0
        set raw 0
        set counts {}
        set retained {}
        $db eval $query row {
            incr total $row(kept)
            incr raw $row(n)
            if {[llength $chart]} {
                set key [list [expr {wide(ceil($row(sample_time)))}] [::ashreplay::event_group mysql $row(event_type)]]
                dict incr counts $key $row(n)
                dict incr retained $key $row(kept)
            }
        }
        if {$raw == $total} {return [list $total $chart]}
        set corrected {}
        foreach point $chart {
            set key [list [expr {wide([dict get $point sample_id])}] [dict get $point wait_event_type]]
            if {[dict exists $counts $key]} {
                set n [dict get $counts $key]
                set kept [dict get $retained $key]
                if {!$kept} continue
                if {$kept != $n} {
                    set field [expr {[dict exists $point AAS] ? "AAS" : "aas"}]
                    dict set point $field [expr {round(1000.0*[dict get $point $field]*$kept/$n)/1000.0}]
                }
            }
            lappend corrected $point
        }
        return [list $total $corrected]
    }

    proc rows {db jobid source {begin ""} {end ""}} {
        set values {}
        set query {SELECT payload FROM JOBASH WHERE jobid=$jobid AND source=$source}
        if {$begin ne ""} {::append query { AND sample_time >= $begin}}
        if {$end ne ""} {::append query { AND sample_time <= $end}}
        ::append query { ORDER BY sample_time, row_order, sample_key}
        $db eval $query row {lappend values $row(payload)}
        return $values
    }

    # Indexed retrieval for SQL/event/session drill-down. The SQL ID is kept
    # TEXT throughout; converting PostgreSQL 64-bit IDs to JS numbers loses
    # precision and must never happen here.
    proc rows_matching {db jobid begin end column value} {
        if {$column ni {sql_id event_name session_id}} {
            error "Unsupported ASH drill-down selector"
        }
        if {![string is double -strict $begin] || ![string is double -strict $end] || $begin > $end} {
            error "Invalid ASH drill-down window"
        }
        set results {}
        set query "SELECT payload FROM JOBASH WHERE jobid=\$jobid AND source='samples' AND \"$column\"=\$value AND sample_time>=\$begin AND sample_time<=\$end ORDER BY sample_time,row_order,sample_key"
        $db eval $query row {lappend results $row(payload)}
        return $results
    }

    proc metadata {db jobid} {
        set result {}
        $db eval {SELECT * FROM JOBASHINFO WHERE jobid=$jobid} row {
            set result $row(metadata)
            foreach key {jobid database state started_at ended_at error} {
                dict set result $key $row($key)
            }
            dict set result run_start $row(started_at)
            if {![dict exists $result run_end] && $row(ended_at) ne ""} {
                dict set result run_end $row(ended_at)
            }
        }
        return $result
    }

    proc delete {db jobid} {
        $db transaction immediate {
            $db eval {DELETE FROM JOBASH WHERE jobid=$jobid;
                      DELETE FROM JOBASHINFO WHERE jobid=$jobid}
        }
    }
}
