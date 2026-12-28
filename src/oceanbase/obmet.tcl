namespace eval obmet {
    namespace export obmetrics ob_post_kill_dbmon_cleanup

    # Keep the desktop monitor's cursors and display state local to this database.
    variable public

    proc obmetrics {} {
        global dbmon_threadID
        if {[info exists dbmon_threadID]} {
            if {![thread::exists $dbmon_threadID] || [tsv::get application themonitor] eq "NOWVUSER"} {
                unset dbmon_threadID
            } else {
                puts "Database Monitor active in background"
                return
            }
        }
        ed_status_message -finish "... Starting Metrics ..."
        ed_stop_metrics
        .ed_mainFrame.buttons.dashboard configure -state disabled
        init_publics
        if {[catch {connect_to_ob} message]} {callback_err $message}
    }

    proc init_publics {} {
        variable public
        array unset public
        array set public {
            main .ed_mainFrame.me.m connected 0 run 1 thread_actv 0
            sleep,fast 15 ash,loadhours 2 ash,sample_id 0 ash,data {}
            ash,sqldetails txt ash,realsqlid {} ash,overtimeid {}
        }
        set public(ash,bucket_secs) $public(sleep,fast)
        set public(ash,keep_secs) [expr {$public(ash,loadhours) * 3600}]
        set public(ash,groups) {
            CPU #328552 User_IO #3876ad System_IO #43a6bf Concurrency #dd7458
            Application #8864ab Configuration #9d8257 Commit #cf9638
            Network #407c7c Scheduler #bd628a Cluster #6875b2 Other #8992a1
        }
    }

    proc connect_to_ob {} {
        global masterthread dbmon_threadID configoceanbase dbdict bm
        variable public
        setlocaltcountvars $configoceanbase 1
        if {[string equal -nocase $ob_tenant sys]} {error "OceanBase ASH requires a business tenant"}
        if {[string equal -nocase $ob_host localhost]} {set ob_host 127.0.0.1}
        if {$bm eq "TPC-C"} {
            set user [ob_username $ob_user $ob_tenant $ob_cluster]
            set password [ob_password $ob_pass]
        } else {
            set user [ob_username $ob_tpch_user $ob_tenant $ob_cluster]
            set password [ob_password $ob_tpch_pass]
        }
        set ssl_options [check_ob_ssl $configoceanbase]
        set public(parent) $masterthread
        ob_dbmon_thread_init
        tsv::set application themonitor $dbmon_threadID
        thread::send $dbmon_threadID [list set ::auto_path $::auto_path]
        thread::send $dbmon_threadID [list ::tcl::tm::path add {*}[::tcl::tm::path list]]
        puts "Metrics Connecting to host:$ob_host port:$ob_port"
        thread::send -async $dbmon_threadID [list ob_logon $masterthread [dict get $dbdict oceanbase library] \
            $ob_host $ob_port $ssl_options $user $password $ob_query_timeout]
    }

    proc ob_dbmon_thread_init {} {
        global dbmon_threadID
        set dbmon_threadID [thread::create {
            proc ob_logon {parent library host port ssl_options user password timeout} {
                global handle
                if {[catch {
                    package require $library
                    set handle [obmysqlconnect -host $host -port $port {*}$ssl_options -user $user -password $password]
                    obmysqlexec $handle "SET SESSION ob_query_timeout = [expr {wide($timeout) * 1000000}]"
                    obmysqlexec $handle {SET SESSION time_zone = '+00:00'}
                    set tenant [lindex [::obmysql::sel $handle {SELECT effective_tenant_id()} -flatlist] 0]
                    if {![string is wideinteger -strict $tenant] || $tenant < 2} {
                        error "OceanBase ASH requires a business tenant"
                    }
                    ::obmysql::sel $handle {SELECT * FROM oceanbase.GV$OB_ACTIVE_SESSION_HISTORY WHERE 1=0}
                    set fields [string toupper [::obmysql::col $handle -current name]]
                    # Access to the plan cache is optional for the ASH chart.
                    if {[catch {
                        ::obmysql::sel $handle {SELECT * FROM oceanbase.GV$OB_PLAN_CACHE_PLAN_STAT WHERE 1=0}
                        set plans [string toupper [::obmysql::col $handle -current name]]
                    }]} {set plans {}}
                } message]} {
                    thread::send -async $parent [list ::obmet::callback_err $message]
                    return
                }
                thread::send -async $parent [list ::obmet::callback_connect $handle $tenant $fields $plans]
            }

            proc ob_all {parent handle cursor sql fetch} {
                if {[catch {::obmysql::sel $handle $sql -list} rows]} {
                    thread::send -async $parent [list ::obmet::callback_err $rows]
                    return
                }
                tsv::set fetched $cursor $rows
                thread::send -async $parent [list ::obmet::callback_fetch $cursor $fetch]
            }

            proc ob_logoff {} {
                global handle
                if {[info exists handle]} {catch {obmysqlclose $handle}}
                thread::release
            }

            thread::wait
        }]
    }

    proc callback_connect {handle tenant fields plans} {
        variable public
        if {!$public(run)} {return}
        set public(handle) $handle
        if {[catch {
            package require ashreplay 1.0
            set_obcursors $tenant $fields $plans
            create_metrics_screen
            ash_init
        } message]} {
            callback_err $message
            return
        }
        set public(connected) 1
        puts "Metrics Connected"
        .ed_mainFrame.buttons.dashboard configure -state normal
        mon_loop
    }

    proc callback_err {message} {
        variable public
        if {!$public(run)} {return}
        puts "Database Metrics Error: $message"
        if {!$public(connected)} {
            ob_post_kill_dbmon_cleanup
            ed_kill_metrics
        } else {
            set public(error) $message
            set public(thread_actv) 0
        }
    }

    proc callback_fetch {cursor fetch} {
        variable public
        set rows [tsv::get fetched $cursor]
        tsv::unset fetched $cursor
        if {!$public(run)} {return}
        if {[catch {$fetch $rows} message]} {callback_err $message}
        set public(thread_actv) 0
    }

    proc mon_execute {id args} {
        variable public
        global dbmon_threadID
        if {!$public(run) || $public(thread_actv)} {return 0}
        set public(thread_actv) 1
        set public(error) {}
        if {[catch {
            set sql [format $public(sql,$id) {*}$args]
            thread::send -async $dbmon_threadID [list ob_all $public(parent) $public(handle) crsr,$id $sql ${id}_fetch]
        } message]} {
            callback_err $message
        } else {
            vwait ::obmet::public(thread_actv)
        }
        return [expr {$public(run) && $public(error) eq ""}]
    }

    proc mon_loop {} {
        variable public
        if {!$public(run) || [tsv::get application themonitor] in {QUIT NOWVUSER}} {return}
        if {!$public(thread_actv) && [mon_execute ashtime]} {
            set end $public(ash,now)
            set begin $public(ash,sample_id)
            if {$begin < $end - $public(ash,keep_secs) || $begin > $end} {
                set public(ash,data) {}
                set begin [expr {$end - $public(ash,keep_secs)}]
            }
            if {$end > $begin && [mon_execute ash $begin $end]} {
                set graph $public(ash,graph)
                if {[lindex [$graph marker configure marker1 -hide] 4]} {
                    set left [expr {max($public(ash,first), $end - 4 * $public(ash,bucket_secs))}]
                    $graph marker configure marker1 -hide 0 -coords [list $left 0 $left Inf $end Inf $end 0]
                    ash_details $left $end
                }
            }
        }
        if {$public(run)} {after [expr {1000 * $public(sleep,fast)}] ::obmet::mon_loop}
    }

    proc ob_post_kill_dbmon_cleanup {{waiting 0}} {
        variable public
        global dbmon_threadID
        if {!$waiting} {
            if {![info exists public(run)] || !$public(run)} {return}
            set public(run) 0
            set public(thread_actv) 0
            after cancel ::obmet::mon_loop
            .ed_mainFrame.buttons.dashboard configure -state disabled
            if {[info exists dbmon_threadID] && [tsv::get application themonitor] eq $dbmon_threadID &&
                [thread::exists $dbmon_threadID]} {
                thread::send -async $dbmon_threadID ob_logoff
            }
        }
        if {[info exists dbmon_threadID] && [tsv::get application themonitor] eq $dbmon_threadID} {
            if {[thread::exists $dbmon_threadID]} {
                after 200 ::obmet::ob_post_kill_dbmon_cleanup 1
                return
            }
            unset dbmon_threadID
            tsv::set application themonitor READY
        }
        .ed_mainFrame.buttons.dashboard configure -state normal
    }

    proc set_obcursors {tenant fields plans} {
        variable public
        # OceanBase samples the tenant itself. No event scheduler or sampler table is needed.
        set bucket $public(ash,bucket_secs)
        set weight [expr {"WEIGHT" in $fields ? "COALESCE(WEIGHT,1)" : "1"}]
        set public(sql,ashtime) "SELECT FLOOR(UNIX_TIMESTAMP(NOW())/$bucket)*$bucket"
        set source "SELECT SAMPLE_TIME, SVR_IP, SVR_PORT, SESSION_ID, USER_ID, SQL_ID,
            SESSION_STATE, WAIT_CLASS, CASE WHEN SESSION_STATE='ON CPU' THEN 'ON CPU' ELSE EVENT END AS EVENT,
            $weight AS SAMPLE_WEIGHT
            FROM oceanbase.GV\$OB_ACTIVE_SESSION_HISTORY
            WHERE CON_ID=$tenant AND SESSION_TYPE='FOREGROUND'
            AND (SESSION_STATE='ON CPU' OR UPPER(WAIT_CLASS)<>'IDLE')
            AND SAMPLE_TIME>=FROM_UNIXTIME(%lld) AND SAMPLE_TIME<FROM_UNIXTIME(%lld)"
        set chart "SELECT FLOOR(UNIX_TIMESTAMP(SAMPLE_TIME)/$bucket)*$bucket AS BUCKET_START,
            SESSION_STATE, WAIT_CLASS, SUM(SAMPLE_WEIGHT) FROM ($source) ash"
        set by_time "GROUP BY BUCKET_START, SESSION_STATE, WAIT_CLASS ORDER BY BUCKET_START"
        set public(sql,ash) "$chart $by_time"
        set public(sql,sqlovertime) "$chart WHERE SQL_ID='%s' $by_time"
        set public(sql,ash_sqldetails) "SELECT SQL_ID, SUM(SAMPLE_WEIGHT)
            FROM ($source) ash WHERE SQL_ID IS NOT NULL GROUP BY SQL_ID ORDER BY SUM(SAMPLE_WEIGHT) DESC"
        set public(sql,ash_sqlsessions) "SELECT SVR_IP, SVR_PORT, SESSION_ID, USER_ID, SESSION_STATE,
            WAIT_CLASS, SUM(SAMPLE_WEIGHT) FROM ($source) ash
            GROUP BY SVR_IP, SVR_PORT, SESSION_ID, USER_ID, SESSION_STATE, WAIT_CLASS"
        set events "SELECT EVENT, SESSION_STATE, WAIT_CLASS, SUM(SAMPLE_WEIGHT) FROM ($source) ash"
        set by_event "GROUP BY EVENT, SESSION_STATE, WAIT_CLASS ORDER BY SUM(SAMPLE_WEIGHT) DESC"
        set public(sql,ash_sqlevents) "$events $by_event"
        set public(sql,sqlio) "$events WHERE UPPER(WAIT_CLASS) IN ('USER_IO','SYSTEM_IO','USER IO','SYSTEM IO') $by_event"
        set public(sql,ash_eventsqls) "SELECT SQL_ID, SUM(SAMPLE_WEIGHT) FROM ($source) ash
            WHERE EVENT=CONVERT(X'%s' USING utf8mb4) GROUP BY SQL_ID ORDER BY SUM(SAMPLE_WEIGHT) DESC LIMIT 20"

        if {"SQL_ID" ni $plans} {return}
        set cache "FROM oceanbase.GV\$OB_PLAN_CACHE_PLAN_STAT WHERE SQL_ID='%s'"
        if {"TENANT_ID" in $plans} {append cache " AND TENANT_ID=$tenant"}
        if {"STATEMENT" in $plans} {
            set text STATEMENT
            if {"QUERY_SQL" in $plans} {set text {COALESCE(NULLIF(QUERY_SQL,''),STATEMENT)}}
            set public(sql,ash_sqltxt) "SELECT $text $cache LIMIT 1"
        }
        if {"EXECUTIONS" in $plans} {
            set public(ash,stats) {}
            foreach name {SVR_IP SVR_PORT PLAN_ID EXECUTIONS ELAPSED_TIME CPU_TIME ROWS_PROCESSED LAST_ACTIVE_TIME} {
                if {$name in $plans} {lappend public(ash,stats) $name}
            }
            set public(sql,ash_sqlstats) "SELECT [join $public(ash,stats) ,] $cache LIMIT 20"
        }
    }

    proc create_metrics_screen {} {
        variable public
        global metframe defaultBackground
        set metframe .ed_mainFrame.me
        set main $public(main)
        frame $main -background $defaultBackground -borderwidth 0
        frame $main.f -borderwidth 0
        pack $main -expand 1 -fill both
        pack $main.f -expand 1 -fill both
        bind $main <Destroy> ::obmet::ob_post_kill_dbmon_cleanup
        .ed_mainFrame.notebook tab $metframe -state normal
        .ed_mainFrame.notebook select $metframe
        if {[string match "*dark*" $::ttk::currentTheme]} {
            set public(bg) black
            set public(fg) white
            set public(graphselect) $defaultBackground
        } else {
            set public(bg) white
            set public(fg) black
            set public(graphselect) #E0E0E0
        }
        set public(medfont) [list basic [expr {[font actual basic -size] - 2}]]
    }

    proc ash_init {} {
        variable public
        set ash_frame $public(main).f.a
        ttk::panedwindow $ash_frame -orient vertical
        pack $ash_frame -expand 1 -fill both
        ttk::frame $ash_frame.gf
        ttk::panedwindow $ash_frame.topdetails -orient horizontal
        $ash_frame add $ash_frame.gf -weight 1
        $ash_frame add $ash_frame.topdetails -weight 2
        graphsetup $ash_frame.gf

        set tops $ash_frame.topdetails.hold_details
        set output $ash_frame.topdetails.output
        ttk::frame $tops
        ttk::frame $output
        $ash_frame.topdetails add $tops -weight 1
        $ash_frame.topdetails add $output -weight 1
        foreach {kind columns} {
            sql {0 SQL_ID left 0 %Total_DB_Time right 0 Activity right}
            evt {0 Event left 0 %Total_Time right 0 Activity right 0 Group left}
            ses {0 User left 0 %Active right 0 Activity right 0 Session left}
        } {
            ttk::frame $tops.$kind
            pack $tops.$kind -side top -expand 1 -fill both
            set tbl $tops.$kind.tbl
            set vsb $tops.$kind.vsb
            tablelist::tablelist $tbl -columns $columns -labelrelief flat -stretch all \
                -background $public(bg) -foreground $public(fg) -font $public(medfont) \
                -width 60 -height 5 -yscrollcommand [list $vsb set] -selectmode browse
            ttk::scrollbar $vsb -command [list $tbl yview]
            pack $vsb -side right -fill y
            pack $tbl -side left -expand 1 -fill both
            set public(ash,${kind}tbl) $tbl
            bind [$tbl bodytag] <Button-1> [list ::obmet::select_activity $kind %W %x %y]
        }

        set public(ash,output_frame) $output
        ttk::frame $output.b
        pack $output.b -side top -anchor nw
        foreach {mode label} {txt {sql text} sqlio {sql io} stats {sql stats} cpu CPU} {
            ttk::button $output.b.$mode -text $label -command [list ::obmet::sql_details $mode]
            pack $output.b.$mode -side left
        }
        ttk::frame $output.txt
        set public(ash,output) $output.txt.text
        text $output.txt.text -wrap word -state disabled -font TkFixedFont -width 40 -height 12 \
            -background $public(bg) -foreground $public(fg) -yscrollcommand [list $output.txt.scroll set]
        ttk::scrollbar $output.txt.scroll -command [list $output.txt.text yview]
        pack $output.txt.scroll -side right -fill y
        pack $output.txt.text -expand 1 -fill both
        pack $output.txt -expand 1 -fill both
    }

    proc graphsetup {frame} {
        variable public
        global defaultBackground
        set graph $frame.ash_graph
        set public(ash,graph) $graph
        barchart $graph -title "Active Session History" -font $public(medfont) \
            -background $defaultBackground -foreground $public(fg) -plotbackground $public(bg) \
            -relief flat -borderwidth 0 -barmode overlap -height 240
        $graph legend configure -position right -anchor nw -relief flat -borderwidth 0 \
            -font $public(medfont) -fg $public(fg) -bg $defaultBackground
        $graph axis configure x -minorticks 0 -command ::obmet::cur_time -color $public(fg) -tickfont $public(medfont)
        $graph axis configure y -title AS -min 0 -color $public(fg) -titlecolor $public(fg) -tickfont $public(medfont)
        dict for {name color} $public(ash,groups) {
            $graph element create line$name -label [string map {_ { }} $name] -relief flat \
                -barwidth $public(ash,bucket_secs) -fg $color -bg $color
        }
        $graph marker create polygon -name marker1 -coords {0 0 0 Inf 1 Inf 1 0} \
            -fill $public(graphselect) -outline $public(fg) -under 1 -hide 1
        bind $graph <ButtonPress-1> {::obmet::select_time start %x}
        bind $graph <B1-Motion> {::obmet::select_time move %x}
        bind $graph <ButtonRelease-1> {::obmet::select_time end %x}
        pack $graph -expand 1 -fill both
    }

    proc cur_time {graph tick} {
        return [clock format [expr {wide($tick)}] -format %H:%M:%S]
    }

    proc select_time {action x} {
        variable public
        if {!$public(ash,sample_id) || $public(thread_actv)} {return}
        set graph $public(ash,graph)
        set bucket $public(ash,bucket_secs)
        set t [expr {wide(floor([$graph axis invtransform x $x] / $bucket)) * $bucket}]
        set t [expr {max($public(ash,first), min($public(ash,sample_id) - $bucket, $t))}]
        if {$action eq "start"} {set public(ash,start) $t}
        if {![info exists public(ash,start)]} {return}
        set left [expr {min($public(ash,start), $t)}]
        set right [expr {max($public(ash,start), $t) + $bucket}]
        $graph marker configure marker1 -hide 0 -coords [list $left 0 $left Inf $right Inf $right 0]
        if {$action eq "end"} {
            unset public(ash,start)
            if {$right - $left == $bucket} {$graph marker configure marker1 -hide 1}
            ash_details $left $right
        }
    }

    proc ashtime_fetch {rows} {
        variable public
        set public(ash,now) [expr {wide([lindex $rows 0 0])}]
    }

    proc get_event_type {state wait_class} {
        variable public
        if {$state eq "ON CPU"} {return CPU}
        set key [string map {{ } _} $wait_class]
        foreach name [dict keys $public(ash,groups)] {
            if {[string equal -nocase $name $key]} {return $name}
        }
        return Other
    }

    proc chart_data {rows} {
        set data {}
        foreach row $rows {
            lassign $row timestamp state wait_class weight
            set group [get_event_type $state $wait_class]
            set key [expr {wide($timestamp)}]
            set value 0
            if {[dict exists $data $key $group]} {set value [dict get $data $key $group]}
            dict set data $key $group [::ashreplay::accumulate $value $weight]
        }
        return $data
    }

    proc ash_fetch {rows} {
        variable public
        set end $public(ash,now)
        set data [dict merge $public(ash,data) [chart_data $rows]]
        set first [expr {$end - $public(ash,keep_secs)}]
        if {!$public(ash,sample_id) || $end < $public(ash,sample_id)} {
            set first [expr {[llength $rows] ? wide([lindex $rows 0 0]) : $end - $public(ash,bucket_secs)}]
        } else {
            set first [expr {max($first, $public(ash,first))}]
        }
        foreach timestamp [dict keys $data] {
            if {$timestamp < $first} {dict unset data $timestamp}
        }
        set public(ash,first) $first
        set public(ash,sample_id) $end
        set public(ash,data) $data
        if {$public(ash,overtimeid) eq ""} {ash_bars $data}
    }

    proc ash_bars {data} {
        variable public
        set graph $public(ash,graph)
        set bucket $public(ash,bucket_secs)
        set first $public(ash,first)
        set end $public(ash,sample_id)
        set x {}
        for {set t $first} {$t < $end} {incr t $bucket} {
            lappend x [expr {$t + $bucket / 2.0}]
            foreach name [dict keys $public(ash,groups)] {
                set weight 0
                if {[dict exists $data $t $name]} {set weight [dict get $data $t $name]}
                lappend y($name) [::ashreplay::overtime_aas $weight $bucket]
            }
        }
        foreach name [dict keys $public(ash,groups)] {
            $graph element configure line$name -xdata $x -ydata $y($name)
        }
        $graph axis configure x -min $first -max $end -stepsize [expr {max($bucket, ($end - $first) / 8)}]
    }

    proc ash_details {begin end} {
        variable public
        if {$public(ash,overtimeid) ne ""} {
            set public(ash,overtimeid) {}
            ash_bars $public(ash,data)
        }
        set public(ash,beg) $begin
        set public(ash,end) $end
        set public(ash,realsqlid) {}
        foreach tbl {sqltbl evttbl sestbl} {$public(ash,$tbl) delete 0 end}
        mon_execute ash_sqldetails $begin $end
        mon_execute ash_sqlevents $begin $end
        mon_execute ash_sqlsessions $begin $end
        if {$public(run) && $public(ash,sqldetails) ne "cpu"} {ash_sqltxt $public(ash,realsqlid)}
    }

    proc ash_sqldetails_fetch {rows} {
        variable public
        set total 0
        foreach row $rows {set total [expr {$total + [lindex $row 1]}]}
        set tbl $public(ash,sqltbl)
        foreach row $rows {
            lassign $row id weight
            if {![regexp {^[[:xdigit:]]{32}$} $id]} {continue}
            $tbl insert end [list $id [::ashreplay::percent sql $weight $total] $weight]
        }
        if {[$tbl size]} {
            $tbl selection set 0
            set public(ash,realsqlid) [$tbl cellcget 0,0 -text]
        }
    }

    proc ash_sqlevents_fetch {rows} {
        variable public
        set total 0
        foreach row $rows {set total [expr {$total + [lindex $row 3]}]}
        foreach row $rows {
            lassign $row event state wait_class weight
            $public(ash,evttbl) insert end [list $event [::ashreplay::percent event $weight $total] \
                $weight [get_event_type $state $wait_class]]
        }
    }

    proc ash_sqlsessions_fetch {rows} {
        variable public
        set counts {}
        set public(ash,sessions) {}
        set delta [::ashreplay::delta $public(ash,beg) $public(ash,end) $public(ash,bucket_secs)]
        foreach row $rows {
            lassign $row ip port session user state wait_class weight
            set id "$ip:$port/$session"
            set group [get_event_type $state $wait_class]
            if {![dict exists $counts $id]} {dict set counts $id 0}
            dict set counts $id [expr {[dict get $counts $id] + $weight}]
            dict lappend public(ash,sessions) $id "$group: $weight"
            set account($id) $user
        }
        set sessions {}
        dict for {id weight} $counts {
            lappend sessions [list $account($id) [::ashreplay::percent session $weight $delta] $weight $id]
        }
        foreach row [lsort -real -decreasing -index 2 $sessions] {$public(ash,sestbl) insert end $row}
    }

    proc select_activity {kind widget x y} {
        variable public
        if {$public(thread_actv)} {return}
        lassign [tablelist::convEventFields $widget $x $y] w x y
        set tbl $public(ash,${kind}tbl)
        set row [$tbl containing $y]
        if {$row < 0} {return}
        set id [$tbl cellcget $row,0 -text]
        switch $kind {
            sql {
                if {$public(ash,realsqlid) eq $id && $public(ash,overtimeid) eq ""} {
                    set public(ash,overtimeid) $id
                    mon_execute sqlovertime $public(ash,first) $public(ash,sample_id) $id
                } else {
                    set public(ash,overtimeid) {}
                    ash_bars $public(ash,data)
                }
                if {$public(run)} {ash_sqltxt $id}
            }
            evt {
                set event [binary encode hex [encoding convertto utf-8 $id]]
                set public(ash,sqldetails) event
                mon_execute ash_eventsqls $public(ash,beg) $public(ash,end) $event
            }
            ses {
                set id [$tbl cellcget $row,3 -text]
                set public(ash,sqldetails) session
                display_text "Session $id\n[join [dict get $public(ash,sessions) $id] \n]"
            }
        }
    }

    proc sqlovertime_fetch {rows} {
        ash_bars [chart_data $rows]
    }

    proc ash_sqltxt {id} {
        variable public
        set public(ash,realsqlid) $id
        if {$public(ash,sqldetails) eq "stats"} {sql_details stats} else {sql_details txt}
    }

    proc display_text {message} {
        variable public
        set output $public(ash,output_frame)
        foreach child [list $output.f $output.sv] {
            if {[winfo exists $child]} {pack forget $child}
        }
        pack $output.txt -expand 1 -fill both
        set text $public(ash,output)
        $text configure -state normal
        $text delete 1.0 end
        $text insert end $message
        $text configure -state disabled
    }

    proc sql_details {mode} {
        variable public
        if {$public(thread_actv)} {return}
        set previous $public(ash,sqldetails)
        set public(ash,sqldetails) $mode
        switch $mode {
            cpu {
                pack forget $public(ash,output_frame).txt
                cpumetrics $previous
            }
            sqlio {
                set end $public(ash,sample_id)
                mon_execute sqlio [expr {$end - $public(ash,keep_secs)}] $end
            }
            txt - stats {
                set id $public(ash,realsqlid)
                set cursor ash_sql$mode
                if {$id eq ""} {
                    display_text "No SQL ID was sampled in this interval."
                } elseif {![info exists public(sql,$cursor)]} {
                    display_text "Plan cache details are unavailable for this account."
                } elseif {![mon_execute $cursor $id] && $public(run)} {
                    display_text $public(error)
                }
            }
        }
    }

    proc ash_sqltxt_fetch {rows} {
        if {[llength $rows]} {
            display_text [lindex $rows 0 0]
        } else {
            display_text "This SQL is no longer present in the tenant plan cache."
        }
    }

    proc ash_sqlstats_fetch {rows} {
        variable public
        set text "Plan cache statistics for $public(ash,realsqlid)\n"
        foreach row $rows {
            append text "\n"
            foreach name $public(ash,stats) value $row {append text "$name: $value\n"}
        }
        display_text $text
    }

    proc ash_eventsqls_fetch {rows} {
        set text "SQL IDs sampled for this event\n"
        foreach row $rows {append text "[lindex $row 0]: [lindex $row 1]\n"}
        display_text $text
    }

    proc sqlio_fetch {rows} {
        set text "I/O waits in the last two hours\n"
        foreach row $rows {
            lassign $row event state wait_class weight
            append text "$event ($wait_class): $weight\n"
        }
        display_text $text
    }
}
