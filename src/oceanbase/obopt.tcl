proc ob_username {user tenant cluster} {
    global configoceanbase
    if {[dict get $configoceanbase connection ob_compatibility_mode] ne "mysql"} {
        error "OceanBase currently supports only MySQL-compatible tenants"
    }
    foreach part [list $user $tenant $cluster] {
        if {[regexp {[@#:\s]} $part]} {error "Use separate user, tenant and cluster fields without @, #, : or whitespace"}
    }
    if {$user eq ""} {error "OceanBase user is required"}
    if {$cluster ne ""} {
        if {$tenant eq ""} {error "OceanBase tenant is required with a cluster"}
        return "$user@$tenant#$cluster"
    }
    # OB Cloud endpoints already identify the tenant, so a bare user is valid.
    if {$tenant eq ""} {return $user}
    return "$user@$tenant"
}

proc ob_password {value} {
    # diset/GUI store quotemeta escapes. Decode only that alphabet, leaving
    # literal backslashes (for example in a password containing \n) alone.
    if {[info exists ::quote_passwords] && !$::quote_passwords} {return $value}
    return [regsub -all {\\([][#$;{}])} $value {\1}]
}

proc check_ob_ssl {configuration} {
    set c [dict get $configuration connection]
    if {[dict get $c ob_ssl] ne "true"} {return {-ssl false}}
    set result {-ssl true}
    set key [expr {$::tcl_platform(platform) eq "windows" ? "ob_ssl_windows_capath" : "ob_ssl_linux_capath"}]
    set path [dict get $c $key]
    set ca [dict get $c ob_ssl_ca]
    set two_way [expr {[dict get $c ob_ssl_two_way] eq "true"}]
    if {$ca ne ""} {
        set file [file join $path $ca]
        if {![file readable $file]} {error "SSL CA file is not readable: $file"}
        lappend result -sslca $file
    } elseif {$path ne ""} {
        if {![file isdirectory $path]} {error "SSL CApath is not a directory: $path"}
        lappend result -sslcapath $path
    }
    if {$two_way} {
        foreach {field flag} {ob_ssl_cert -sslcert ob_ssl_key -sslkey} {
            set file [file join $path [dict get $c $field]]
            if {![file isfile $file] || ![file readable $file]} {error "SSL client file is not readable: $file"}
            lappend result $flag $file
        }
    }
    if {[dict get $c ob_ssl_cipher] ne "server"} {lappend result -sslciphers [dict get $c ob_ssl_cipher]}
    return $result
}

# Each generated script runs in a separate interpreter. Use the registered
# binding and apply the OceanBase session timeout on every connection.
proc ob_connection_script {} {
    global dbdict configoceanbase
    set library [dict get $dbdict oceanbase library]
    set timeout [dict get $configoceanbase connection ob_query_timeout]
    if {![string is integer -strict $timeout] || $timeout < 1} {
        error "OceanBase query timeout must be a positive number of seconds"
    }
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end "
#LOAD LIBRARIES AND MODULES
[list set library $library]
set ::query_timeout $timeout
"
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {
if {[catch {package require $library} message]} {error "Failed to load $library - $message"}

proc ConnectToOceanBase {host port ssl_options user password {db {}}} {
    global query_timeout
    # Connector/C would use a Unix socket for localhost. OceanBase uses TCP.
    if {[string equal -nocase $host localhost]} {set host 127.0.0.1}
    set handle [obmysqlconnect -host $host -port $port {*}$ssl_options -user $user -password $password]
    try {
        obmysqlexec $handle "SET SESSION ob_query_timeout = [expr {wide($query_timeout) * 1000000}]"
        if {$db ne ""} {obmysqluse $handle $db}
        obmysql::autocommit $handle 0
        return $handle
    } on error {message options} {
        obmysqlclose $handle
        return -options $options $message
    }
}
}
}

proc configobtpcc {option} {obopt::show_options tpcc $option}
proc configobtpch {option} {obopt::show_options tpch $option}
proc countobopts {bm} {obopt::show_options [expr {$bm eq "TPC-C" ? "tpcc" : "tpch"}] counter}

proc metobopts {} {
    global bm agent_hostname agent_id start_display cpu_only
    if {![info exists agent_hostname]} {set agent_hostname localhost}
    if {![info exists agent_id]} {set agent_id 0}
    if {![info exists start_display]} {set start_display true}
    if {![info exists cpu_only]} {set cpu_only false}
    obopt::show_options [expr {$bm eq "TPC-C" ? "tpcc" : "tpch"}] metrics
}

namespace eval obopt {
    variable options_context
    variable option_widgets

    proc option_fields {group option} {
        if {$option eq "counter"} {
            return {{tc_refresh_rate {Refresh Rate (secs)} entry} {tc_log_to_temp {Log Output to Temp} boolean}
                {tc_unique_log_name {Use Unique Log Name} boolean} {tc_log_timestamps {Log Timestamps} boolean}}
        }
        if {$option eq "metrics"} {
            return {{agent_id {Agent ID} entry} {agent_hostname {Agent Hostname} entry}
                {start {Agent Start} button} {stop {Agent Stop} button} {status {Agent Status} button}
                {cpu_only {CPU Metrics Only} boolean} {start_display {Start Display with Local Agent} boolean}}
        }
        if {$group eq "tpcc"} {
            set schema {{ob_count_ware {Warehouses} warehouse} {ob_num_vu {Virtual Users to Build Schema} spin}
                {ob_history_pk {History Primary Key} boolean}
                {ob_distributed_schema {Distributed schema} boolean} {ob_partition_count {Partition count} entry}}
            set driver {{ob_driver {Driver Script} driver} {ob_total_iterations {Total Transactions per User} entry}
                {ob_raiseerror {Exit on OceanBase Error} boolean} {ob_keyandthink {Keying and Thinking Time} boolean}
                {ob_prepared {Prepare Statements} boolean} {ob_no_stored_procs {No Stored Procedures} boolean}
                {ob_rampup {Minutes of Rampup Time} entry} {ob_duration {Minutes for Test Duration} entry}
                {ob_allwarehouse {Use All Warehouses} boolean} {ob_timeprofile {Time Profile} boolean}
                {ob_async_scale {Asynchronous Scaling} boolean} {ob_async_client {Asynch Clients per Virtual User} entry}
                {ob_async_delay {Asynch Client Login Delay (ms)} entry} {ob_async_verbose {Asynchronous Verbose} boolean}
                {ob_connect_pool {Cluster Connect Pool} boolean}}
        } else {
            set schema {{ob_scale_fact {Scale Factor} scale}
                {ob_num_tpch_threads {Virtual Users to Build Schema} spin}
                {ob_tpch_optimized_schema {Distributed schema} boolean} {ob_tpch_partition_count {Partition count} entry}}
            set driver {{ob_total_querysets {Total Query Sets per User} entry} {ob_raise_query_error {Exit on OceanBase Error} boolean}
                {ob_verbose {Verbose Output} boolean} {ob_refresh_on {Refresh Function} boolean}
                {ob_update_sets {Number of Update Sets} entry} {ob_trickle_refresh {Trickle Refresh Delay (ms)} entry}
                {ob_refresh_verbose {Refresh Verbose} boolean} {ob_cloud_query {Cloud Analytic Queries} boolean}}
        }
        switch $option {
            build {return $schema}
            drive {return $driver}
            all {return [concat $schema $driver]}
            default {error "Unknown OceanBase options: $option"}
        }
    }

    proc option_row {frame row section key label kind} {
        variable options
        variable option_widgets
        ttk::label $frame.l$row -text "$label :"
        set widget $frame.e$row
        set valuevar ::obopt::options($section,$key)
        if {$section eq "metrics"} {set valuevar ::$key}
        switch $kind {
            button {
                switch $key {
                    start {
                        ttk::button $widget -text Start -command {
                            if {$agent_hostname eq "localhost" || $agent_hostname eq [info hostname]} {
                                agstart $agent_id $start_display
                            } else {
                                tk_messageBox -message "Agent hostname must be local to start, start manually on remote hosts"
                            }
                        }
                    }
                    stop {ttk::button $widget -text Stop -command {agstop $agent_hostname $agent_id}}
                    status {ttk::button $widget -text Status -command {agstatus $agent_hostname $agent_id}}
                }
            }
            boolean {ttk::checkbutton $widget -variable $valuevar -onvalue true -offvalue false -command [list ::obopt::option_changed $key]}
            flag {ttk::checkbutton $widget -variable $valuevar -onvalue 1 -offvalue 0 -command [list ::obopt::option_changed $key]}
            driver {
                ttk::frame $widget
                foreach {value text} {test {Test Driver Script} timed {Timed Driver Script}} {
                    ttk::radiobutton $widget.$value -text $text -value $value -variable $valuevar -command [list ::obopt::option_changed $key]
                    pack $widget.$value -anchor w
                }
            }
            sslmode {
                ttk::frame $widget
                foreach {value text} {false {SSL One-Way} true {SSL Two-Way}} {
                    ttk::radiobutton $widget.$value -text $text -value $value -variable $valuevar -command [list ::obopt::option_changed $key]
                    pack $widget.$value -side left -padx 2
                }
            }
            scale {ttk::combobox $widget -textvariable $valuevar -values {1 10 30 100 300 1000 3000 10000 30000 100000} -width 28}
            warehouse {ttk::spinbox $widget -textvariable $valuevar -values [get_warehouse_list_for_spinbox] -width 28}
            spin {ttk::spinbox $widget -textvariable $valuevar -from 1 -to 512 -width 28}
            mode {ttk::combobox $widget -textvariable $valuevar -values {mysql} -state readonly -width 28}
            default {
                ttk::entry $widget -textvariable $valuevar -width 30
                if {$kind eq "password"} {$widget configure -show *}
            }
        }
        grid $frame.l$row -row $row -column 0 -sticky e -padx 5 -pady 3
        grid $widget -row $row -column 1 -sticky ew -padx 5 -pady 3
        set option_widgets($key) $widget
    }

    proc option_enabled {key enabled} {
        variable option_widgets
        if {![info exists option_widgets($key)]} {return}
        set widget $option_widgets($key)
        if {$enabled} {$widget state !disabled} else {$widget state disabled}
        foreach child [winfo children $widget] {
            if {$enabled} {$child state !disabled} else {$child state disabled}
        }
    }

    proc option_changed {key} {
        variable options
        variable options_context
        set group [lindex $options_context 0]
        if {$group eq "tpcc"} {
            switch $key {
                ob_driver {
                    if {$options(tpcc,ob_driver) eq "test"} {
                        set options(tpcc,ob_async_scale) false
                        set options(tpcc,ob_async_verbose) false
                        set options(tpcc,ob_timeprofile) false
                        set options(tpcc,ob_allwarehouse) false
                    }
                }
                ob_async_scale {if {$options(tpcc,ob_async_scale) eq "true"} {set options(tpcc,ob_keyandthink) true}}
                ob_keyandthink {if {$options(tpcc,ob_keyandthink) eq "false"} {set options(tpcc,ob_async_scale) false}}
                ob_connect_pool {
                    if {$options(tpcc,ob_connect_pool) eq "true"} {
                        set options(tpcc,ob_prepared) true
                        set options(tpcc,ob_no_stored_procs) false
                    }
                }
                ob_prepared {if {$options(tpcc,ob_prepared) eq "true"} {set options(tpcc,ob_no_stored_procs) false}}
                ob_no_stored_procs {if {$options(tpcc,ob_no_stored_procs) eq "true"} {set options(tpcc,ob_prepared) false}}
            }
        }
        update_option_states
    }

    proc update_option_states {} {
        variable options
        variable options_context
        lassign $options_context group option
        set ssl [expr {$options(connection,ob_ssl) eq "true"}]
        foreach key {ob_ssl_two_way ob_ssl_linux_capath ob_ssl_windows_capath ob_ssl_ca ob_ssl_cipher} {option_enabled $key $ssl}
        foreach key {ob_ssl_cert ob_ssl_key} {option_enabled $key [expr {$ssl && $options(connection,ob_ssl_two_way) eq "true"}]}
        if {$option eq "metrics"} {return}
        if {$option eq "counter"} {
            foreach key {tc_unique_log_name tc_log_timestamps} {option_enabled $key $options(counter,tc_log_to_temp)}
        } elseif {$group eq "tpcc"} {
            set timed [expr {$options(tpcc,ob_driver) eq "timed"}]
            foreach key {ob_rampup ob_duration ob_allwarehouse ob_timeprofile ob_async_scale} {option_enabled $key $timed}
            foreach key {ob_async_client ob_async_delay ob_async_verbose} {option_enabled $key [expr {$timed && $options(tpcc,ob_async_scale) eq "true"}]}
            option_enabled ob_keyandthink [expr {$options(tpcc,ob_async_scale) ne "true"}]
            option_enabled ob_prepared [expr {$options(tpcc,ob_connect_pool) ne "true" && $options(tpcc,ob_no_stored_procs) ne "true"}]
            option_enabled ob_no_stored_procs [expr {$options(tpcc,ob_connect_pool) ne "true" && $options(tpcc,ob_prepared) ne "true"}]
            option_enabled ob_partition_count [expr {$options(tpcc,ob_distributed_schema) eq "true"}]
        } else {
            foreach key {ob_update_sets ob_trickle_refresh ob_refresh_verbose} {option_enabled $key [expr {$options(tpch,ob_refresh_on) eq "true"}]}
            option_enabled ob_tpch_partition_count [expr {$options(tpch,ob_tpch_optimized_schema) eq "true"}]
        }
    }

    proc show_options {group option} {
        global configoceanbase genericdict
        variable options
        variable options_context
        variable option_widgets
        variable window
        if {[info exists window]} {catch {destroy $window}}
        set window [expr {$option eq "metrics" ? ".metric" : ".oboptions"}]
        catch {destroy $window}
        array unset options
        array unset option_widgets
        set options_context [list $group $option]
        foreach section [list connection $group] {
            set values [dict get $configoceanbase $section]
            dict for {key value} $values {
                if {$key in {ob_pass ob_tpch_pass}} {set value [::ob_password $value]}
                set options($section,$key) $value
            }
        }
        if {$option eq "counter"} {
            dict for {key value} [dict get $genericdict transaction_counter] {set options(counter,$key) $value}
        }
        ttk::toplevel $window
        wm transient $window .ed_mainFrame
        set workload [expr {$group eq "tpcc" ? "TPROC-C" : "TPROC-H"}]
        set caption [dict get {all Schema build Build drive Driver counter {Transaction Counter} metrics Metrics} $option]
        wm title $window "OceanBase $workload $caption Options"
        ttk::frame $window.mode -padding 8
        option_row $window.mode 1 connection ob_compatibility_mode {Tenant Mode} mode
        grid columnconfigure $window.mode 1 -weight 1
        pack $window.mode -fill x -padx 5
        ttk::notebook $window.tabs
        ttk::frame $window.tabs.connection -padding 8
        ttk::frame $window.tabs.settings -padding 8
        $window.tabs add $window.tabs.connection -text Connection
        $window.tabs add $window.tabs.settings -text Settings
        pack $window.tabs -fill both -expand 1 -padx 5 -pady 5
        set frame $window.tabs.connection
        set fields {{ob_host {OceanBase Host} entry} {ob_port {OceanBase Port} entry}
            {ob_ssl {SSL} boolean} {ob_ssl_two_way {SSL Mode} sslmode}}
        set capath [expr {$::tcl_platform(platform) eq "windows" ? "ob_ssl_windows_capath" : "ob_ssl_linux_capath"}]
        lappend fields [list $capath {SSL CApath} entry]
        set fields [concat $fields {{ob_ssl_ca {SSL CA} entry} {ob_ssl_cert {SSL Cert} entry} {ob_ssl_key {SSL Key} entry}
            {ob_ssl_cipher {SSL Cipher} entry} {ob_tenant {Tenant Name} entry} {ob_cluster {Cluster Name} entry}
            {ob_query_timeout {Query Timeout (secs)} entry}}]
        set row 0
        foreach field $fields {lassign $field key label kind; option_row $frame [incr row] connection $key $label $kind}
        foreach {key label kind} [expr {$group eq "tpcc" ?
            {ob_user {OceanBase User} entry ob_pass {OceanBase User Password} password ob_dbase {TPROC-C OceanBase Database} entry} :
            {ob_tpch_user {OceanBase User} entry ob_tpch_pass {OceanBase User Password} password ob_tpch_dbase {TPROC-H OceanBase Database} entry}}] {
            if {$option in {counter metrics} && [string match *dbase $key]} {continue}
            option_row $frame [incr row] $group $key $label $kind
        }
        grid columnconfigure $frame 1 -weight 1
        set parent $window.tabs.settings
        ttk::frame $parent.fields -padding 4
        pack $parent.fields -fill both -expand 1
        set frame $parent.fields
        set row 0
        foreach field [option_fields $group $option] {
            lassign $field key label kind
            set section $group
            if {$option in {counter metrics}} {set section $option}
            if {$option eq "counter" && $kind eq "boolean"} {set kind flag}
            option_row $frame [incr row] $section $key $label $kind
        }
        if {$group eq "tpcc" && $option in {all drive}} {
            ttk::label $frame.poolhelp -text "Pool endpoints: config/connectpool/obcpool.xml" -wraplength 440
            grid $frame.poolhelp -row [incr row] -column 0 -columnspan 2 -sticky w -padx 5 -pady 5
        }
        grid columnconfigure $frame 1 -weight 1
        ttk::frame $window.buttons
        ttk::button $window.buttons.cancel -text Cancel -command [list destroy $window]
        ttk::button $window.buttons.ok -text OK -command ::obopt::save_options
        pack $window.buttons.cancel $window.buttons.ok -side right -padx 5 -pady 5
        pack $window.buttons -fill x
        update_option_states
        if {$option in {drive counter metrics}} {$window.tabs select $window.tabs.settings}
        wm geometry $window +50+50
    }

    proc save_options {} {
        global configoceanbase genericdict agent_id
        variable window
        variable options
        variable option_widgets
        variable options_context
        lassign $options_context group option
        if {$option eq "metrics" && ![string is integer -strict $agent_id]} {
            tk_messageBox -parent $window -icon error -message "Agent id must be an integer"
            return
        }
        if {$option eq "counter"} {
            set interval $options(counter,tc_refresh_rate)
            if {![string is integer -strict $interval] || $interval < 1 || $interval >= 60} {
                tk_messageBox -parent $window -icon error -message "Refresh rate must be more than 0 secs and less than 60 secs"
                return
            }
        }
        if {$option in {all build}} {
            if {$group eq "tpcc"} {
                set options(tpcc,ob_count_ware) [verify_warehouse $options(tpcc,ob_count_ware) 100000]
                set options(tpcc,ob_num_vu) [verify_build_threads $options(tpcc,ob_num_vu) $options(tpcc,ob_count_ware)]
            } else {
                set options(tpch,ob_num_tpch_threads) [verify_build_threads $options(tpch,ob_num_tpch_threads) 512]
            }
        }
        set fields {}
        foreach key [array names option_widgets] {
            if {![string match ob_* $key]} {continue}
            set section [expr {[dict exists $configoceanbase connection $key] ? "connection" : $group}]
            set widget $option_widgets($key)
            if {[winfo class $widget] in {TEntry TSpinbox TCombobox}} {
                dict set fields $section $key [list $widget get]
            } else {
                dict set fields $section $key $options($section,$key)
            }
        }
        set previous $configoceanbase
        copyfieldstoconfig configoceanbase $fields $group
        set passkey [expr {$group eq "tpcc" ? "ob_pass" : "ob_tpch_pass"}]
        dict set configoceanbase $group $passkey [quotemeta [dict get $configoceanbase $group $passkey]]
        if {[catch {check_ob_ssl $configoceanbase} message]} {
            set configoceanbase $previous
            tk_messageBox -parent $window -icon error -message $message
            return
        }
        Dict2SQLite "oceanbase" $configoceanbase
        if {$option eq "counter"} {
            foreach key {tc_refresh_rate tc_log_to_temp tc_unique_log_name tc_log_timestamps} {
                dict set genericdict transaction_counter $key $options(counter,$key)
            }
            catch {destroy .tc}
        }
        destroy $window
        if {$option eq "drive"} {
            if {$group eq "tpcc"} {loadtpcc} else {loadtpch}
        }
    }
}
