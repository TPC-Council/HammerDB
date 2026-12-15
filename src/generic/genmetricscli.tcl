proc metset {args} {
    global agent_hostname agent_id 
    upvar #0 genericdict genericdict
    if {[ llength $args ] != 2} {
        putscli {Usage: metset [agent_hostname|agent_id] value}
    } else {
        set option [ lindex [ split  $args ]  0 ]
        set ind [ lsearch {agent_hostname agent_id} $option ]
        if { $ind eq -1 } {
            putscli "Error: invalid option"
            putscli {Usage: metset [agent_hostname|agent_id]  value}
            return
        }
        set val [ lindex [ split  $args ]  1 ]
    		if { [ interp exists metrics_interp ] } {
                tk_messageBox -icon warning -message "Stop Metrics before setting configuration"
                return
        } 
        switch  $option {
            agent_id { 
                set agent_id $val
                if { ![string is integer -strict $agent_id] } {
                    tk_messageBox -message "agent_id be an integer"
                    putscli -nonewline "setting to value: "
                    set agent_id 10000
                } else {
                if { [catch {dict set genericdict metrics agent_id $agent_id}] } {
                    putscli "Failed to set Metrics agent id"
                } else {
                    putscli "Metrics agent id set to $agent_id"
		    SQLiteUpdateKeyValue "generic" metrics agent_id $agent_id
                }
                }
            }
            agent_hostname { 
                set agent_hostname $val
                if { [catch {dict set genericdict metrics agent_hostname $agent_hostname}] } {
                    putscli "Failed to set Metrics agent hostname"
                } else {
                    putscli "Metrics agent hostname set to $agent_hostname"
		    SQLiteUpdateKeyValue "generic" metrics agent_hostname $agent_hostname
                }
            }
            default {
                putscli "Unknown metset option"
                putscli {Usage: metset [agent_hostname|agent_id] value}
            }
}}}

proc metstart {} {
		global agent_hostname agent_id 
    		if { [ interp exists metrics_interp ] } {
                putscli "CPU metrics are already running on [ info hostname ], call metstop to stop"
		return
		} else {
                upvar #0 genericdict genericdict
                if {[dict exists $genericdict metrics ]} {
			set agent_hostname [ dict get $genericdict metrics agent_hostname ]
			set agent_id [ dict get $genericdict metrics agent_id ]
		} else {
			set agent_hostname "localhost"
			set agent_id "10000"
		}
                global tcl_platform
                set dirname [ find_exec_dir ]
                if { $dirname eq "FNF" } {
                puts "Error: Cannot find a Valid Executable Directory"
                return
                }
                set UserDefaultDir $dirname
                ::tcl::tm::path add [zipfs root]app/modules "$UserDefaultDir/modules"
                package require comm
                namespace import comm::*
                package require socktest
                namespace import socktest::*
	        if { $agent_hostname eq "localhost" || $agent_hostname eq [ info hostname ] } { 
                set result [ sockmesg [ socktest localhost $agent_id 5000 ]]
                if { $result eq "OK" } {
                } else {
                putscli "Starting Local Metrics Agent on [ info hostname ]"
                if {$tcl_platform(platform)=="windows"} {
                    if {[file exists "$dirname/agent/agent.bat"]} {
                        set agentfile "agent.bat"
                        } else {
                        set agentfile "agent"
                    }
                if {[catch {exec cmd /c "cd /d $dirname/agent && $agentfile $agent_id" &} message ]} {
	        putscli "Error starting metrics agent: $message"
    	        }
                } else {
		  if {[catch {exec sh -c "cd $dirname/agent && ./agent $agent_id >/dev/null 2>/dev/null" &} message ]} {
                  putscli $message
                }
                }}
    		} else {
                set result [ sockmesg [ socktest $agent_hostname $agent_id 1000 ]]
                if { $result eq "OK" } { 
		#there is a remote agent running we can connect to; 
		} else {
                putscli "Remote Metrics Agent is not running on $agent_hostname, $agent_id" 
                return
		}
    		}
                set ::metrics_start_ready 0
                after 2000 {climetrics}
                set metrics_start_timeout [after 60000 {
                    if {[info exists ::metrics_start_ready] && $::metrics_start_ready == 0} {
                        set ::metrics_start_ready -1
                    }
                }]
                # Prevent the nested event loop from re-entering the CLI input handler.
                # Preserve any existing handler for interactive sessions; non-interactive
                # runs may not have an stdin fileevent registered.
                set stdin_handler ""
                if {![catch {fileevent stdin readable} handler] && $handler ne ""} {
                    set stdin_handler $handler
                    fileevent stdin readable {}
                }
                try {
                    vwait ::metrics_start_ready
                } finally {
                    after cancel $metrics_start_timeout
                    if {$stdin_handler ne ""} {
                        fileevent stdin readable $stdin_handler
                    }
                }
                if {$::metrics_start_ready < 0} {
                    putscli "CPU metrics failed to start on [ info hostname ]"
                    catch { DisplayMetrics destroy }
                    catch { interp delete metrics_interp }
                    return
                }
}}

proc metstatus {} {
global tcl_platform agent_hostname agent_id
set UserDefaultDir [ file dirname [ info script ] ]
::tcl::tm::path add [zipfs root]app/modules "../$UserDefaultDir/modules"
package require comm
namespace import comm::*
package require socktest
namespace import socktest::*
 if { ![ interp exists metrics_interp ] } {
putscli "CPU Metrics are not running on [ info hostname ]"
 } else {
putscli "CPU Metrics are running on [ info hostname ]"
set result [ sockmesg [ socktest $agent_hostname $agent_id 1000 ]] 
if { $result eq "OK" } {
putscli "Metrics Agent running on $agent_hostname:$agent_id"
} 
}
}

proc metstop {} {
global tcl_platform agent_hostname agent_id 
set UserDefaultDir [ file dirname [ info script ] ]
::tcl::tm::path add [zipfs root]app/modules "../$UserDefaultDir/modules"
package require comm
namespace import comm::*
package require socktest
namespace import socktest::*
set result [ sockmesg [ socktest $agent_hostname $agent_id 1000 ]]
if { $result eq "OK" } {
	  if { [ interp exists metrics_interp ] } {
	#A display is already connected so stopping display will close or reinitialize agent
  	putscli "Stopping Metrics Agent and Display on $agent_hostname:$agent_id"
	#Delay to make sure agent has finished sending before returning
         after 10000
	 catch {DisplayMetrics destroy}
	 catch {interp delete metrics_interp}
  	} else {
	#A display is not already connected so #set up port to send stop message to agent
    if { [catch {::comm new STOPMetrics -listen 1 -local 0 -silent "TRUE" -port {}} b] } {
    tk_messageBox -message "Stopping Metrics Agent and Display on $agent_hostname:$agent_id failed to create port"
    } else {
        set displayid [ STOPMetrics self ]
        if { $agent_hostname eq "localhost" || $agent_hostname eq [ info hostname ] } {
            set displayhost "127.0.0.1"
        } else {
            set displayhost [ info hostname ]
        }
        #puts "Metric close port open @ $displayid on $displayhost"
	if { [catch {::comm send -async "$agent_id $agent_hostname" "catch {Agent STOP \"$displayid $displayhost\"} "} b] } {
     putscli "Stopping Metrics Agent and Display on $agent_hostname:$agent_id failed to send message $b"
            } else {
     putscli "Stopping Metrics Agent on $agent_hostname:$agent_id"
	    }
	}
     catch { STOPMetrics destroy }
	}
} else {
  putscli "No Metrics Agent detected on id: $agent_hostname:$agent_id"
}
return
}

proc climetrics {} {
    global agent_hostname agent_id
    if {  [ info exists hostname ] } { ; } else { set hostname "localhost" }
    if {  [ info exists id ] } { ; } else { set id 0 }
    putscli "Connecting to Agent to Display CPU Metrics"
    if { [ interp exists metrics_interp ] } {
        interp delete metrics_interp
    }
    interp create metrics_interp
    after 0 {interp eval {metrics_interp} [ConfigureNetworkDisplayCLI $agent_id $agent_hostname]}
    #Agent runs the Display from here so additional threads not required
    return
}


proc ConfigureNetworkDisplayCLI {agentid agenthostname} {
    #set up port
    if { [catch {::comm new DisplayMetrics -listen 1 -local 0 -silent "TRUE" -port {}} b] } {
        putscli "Creation of Port Failed : $b" 
    } else {
        set displayid [ DisplayMetrics self ]
        if { $agenthostname eq "localhost" || $agenthostname eq [ info hostname ] } {
            set displayhost "127.0.0.1"
        } else {
            set displayhost [ info hostname ]
        }
        putscli "Metric receive port open @ $displayid on $displayhost"
        DisplayMetrics hook lost {
            if { [catch { DisplayMetrics destroy } b] } {
                putscli "Agent Connection lost but Failed to close network port : $b" 
            } else {
                #ed_kill_cpu_metrics
                putscli "Metrics Connection closed"
            }
        }
        #Test Agent Port
        namespace import socktest::*
        putscli "Connecting to HammerDB Agent @ $agenthostname:$agentid"
        puts -nonewline "Testing Agent Connectivity..."
        set result [ sockmesg [ socktest $agenthostname $agentid 1000 ]]
        #Test is OK so call agent to call back
        if { $result eq "OK" } {
            putscli $result
            putscli "Metrics Connected"
            if { [catch {::comm send -async "$agentid $agenthostname" "catch {Agent connect \"$displayid $displayhost\"} "} b] } {
                putscli "Connection to agent lost: $b"
                catch { DisplayMetrics destroy }
            }
        } else {
            putscli $result
            putscli "Connection failed verify agent hostname and id @ $agenthostname:$agentid"
                if {$::tcl_platform(platform)!="windows"} {
                putscli "Check sysstat package is installed and mpstat command is available to agent"
                }
            DoDisplay 1 "AGENT CONNECTION FAILED" local
            return
        } 
    }
}

proc DoDiscovery {sysinfo_data caller} {
global agent_hostname jobid discovery_data
    set discovery_data $sysinfo_data
    set cpumodel ""
    set cpucount 0
    set system_vendor ""
    set system_type ""
    set os_name ""
    set memory ""
    set nic ""
    set storage ""
    set cloud_instance ""
    set other_software ""
    set extra ""
    if { [catch {
        if { [dict exists $sysinfo_data cpumodel] } { set cpumodel [dict get $sysinfo_data cpumodel] }
        if { [dict exists $sysinfo_data cpucount] } { set cpucount [dict get $sysinfo_data cpucount] }
        if { [dict exists $sysinfo_data system_vendor] } { set system_vendor [dict get $sysinfo_data system_vendor] }
        if { [dict exists $sysinfo_data system_type] } { set system_type [dict get $sysinfo_data system_type] }
        if { [dict exists $sysinfo_data os_name] } { set os_name [dict get $sysinfo_data os_name] }
        if { [dict exists $sysinfo_data memory] } { set memory [dict get $sysinfo_data memory] }
        if { [dict exists $sysinfo_data nic] } { set nic [dict get $sysinfo_data nic] }
        if { [dict exists $sysinfo_data storage] } { set storage [dict get $sysinfo_data storage] }
        if { [dict exists $sysinfo_data cloud_instance] } { set cloud_instance [dict get $sysinfo_data cloud_instance] }
        if { [dict exists $sysinfo_data other_software] } { set other_software [dict get $sysinfo_data other_software] }
        if { [dict exists $sysinfo_data extra] } { set extra [dict get $sysinfo_data extra] }
    } err] } {
        putscli "Error parsing system discovery data: $err"
        return
    }
    if { $cpumodel ne "" } {
        putscli "System Discovery: $system_vendor $system_type | OS: $os_name | Memory: $memory"
        if { [info exists jobid] && $jobid ne "" && $jobid != 0 } {
            if { [string match Benchmark* $jobid] } {
                set jobid [regsub {Benchmark.*=} $jobid ""]
            }
            hdbjobs eval {INSERT INTO JOBSYSTEM(jobid,hostname,cpumodel,cpucount,system_vendor,system_type,os_name,memory,nic,storage,cloud_instance,other_software,extra) VALUES($jobid,$agent_hostname,$cpumodel,$cpucount,$system_vendor,$system_type,$os_name,$memory,$nic,$storage,$cloud_instance,$other_software,$extra) ON CONFLICT(jobid) DO UPDATE SET hostname=excluded.hostname,cpumodel=excluded.cpumodel,cpucount=excluded.cpucount,system_vendor=excluded.system_vendor,system_type=excluded.system_type,os_name=excluded.os_name,memory=excluded.memory,nic=excluded.nic,storage=excluded.storage,cloud_instance=excluded.cloud_instance,other_software=excluded.other_software,extra=excluded.extra}
        } else {
            hdbjobs eval {INSERT INTO JOBSYSTEM(jobid,hostname,cpumodel,cpucount,system_vendor,system_type,os_name,memory,nic,storage,cloud_instance,other_software,extra) VALUES('@@@',$agent_hostname,$cpumodel,$cpucount,$system_vendor,$system_type,$os_name,$memory,$nic,$storage,$cloud_instance,$other_software,$extra) ON CONFLICT(jobid) DO UPDATE SET hostname=excluded.hostname,cpumodel=excluded.cpumodel,cpucount=excluded.cpucount,system_vendor=excluded.system_vendor,system_type=excluded.system_type,os_name=excluded.os_name,memory=excluded.memory,nic=excluded.nic,storage=excluded.storage,cloud_instance=excluded.cloud_instance,other_software=excluded.other_software,extra=excluded.extra}
        }
    }
}

proc DoDisplay {maxcpu cpu_model caller} {
global agent_hostname jobid discovery_data metrics_cpucount metrics_start_ready
	set metrics_cpucount $maxcpu
        if {[string match "AGENT CONNECTION FAILED*" $cpu_model] || [string match "AGENT BUSY*" $cpu_model]} {
            set metrics_start_ready -1
        } else {
            set metrics_start_ready 1
        }
	putscli "Started CPU Metrics for $cpu_model:($maxcpu CPUs)"
	if { [ info exists cpu_model ] && ![ string match "AGENT CONNECTION FAILED" $cpu_model ] } {
	#Only insert CPU-only data if DoDiscovery has not already stored system data
	if { ![info exists discovery_data] || $discovery_data eq "" } {
	if { [ info exists jobid] && $jobid != "" && $jobid != 0 } {
        if { [ string match Benchmark* $jobid ] } { 
        set jobid [ regsub {Benchmark.*=} $jobid ""]
	}		
        hdbjobs eval {INSERT INTO JOBSYSTEM(jobid,hostname,cpumodel,cpucount) VALUES($jobid,$agent_hostname,$cpu_model,$maxcpu) ON CONFLICT(jobid) DO UPDATE SET jobid=excluded.jobid,hostname=excluded.hostname,cpumodel=excluded.cpumodel,cpucount=excluded.cpucount}
    	} else {
	#Started CPU metrics before a job is running, insert a placeholder making sure only one placeholder is current
        hdbjobs eval {INSERT INTO JOBSYSTEM(jobid,hostname,cpumodel,cpucount) VALUES('@@@',$agent_hostname,$cpu_model,$maxcpu) ON CONFLICT(jobid) DO UPDATE SET hostname=excluded.hostname,cpumodel=excluded.cpumodel,cpucount=excluded.cpucount}
	}
	}
	} else { 
putscli "AGENT CONNECTION FAILED"
	}
}

proc addstats { usr sys irq idle } {
	global usrlist syslist irqlist idlelist
foreach x { usrlist syslist irqlist idlelist } y { usr sys irq idle } {
	lappend $x [ set $y ]
	}
}

proc addiostats { iops mbps } {
    global iopslist mbpslist
    foreach x { iopslist mbpslist } y { iops mbps } {
        lappend $x [set $y]
        if {[llength [set $x]] > 5} {
            set $x [lrange [set $x] end-4 end]
        }
    }
}

proc StatsOneLine {line} {
global jobid usrlist syslist irqlist idlelist iopslist mbpslist agent_hostname metrics_cpucount
proc gmean L {
    expr pow([join $L *],1./[llength $L])
}
proc amean L {
    set sum 0.0
    foreach v $L {
        set sum [expr {$sum + $v}]
    }
    expr {$sum / double([llength $L])}
}

    #Called by agent remotely
    if { [llength $line] eq 3 && [lindex $line 0] eq "IOSTAT" } {
        lassign $line tag iops mbps
        if {[string is double -strict $iops] && [string is double -strict $mbps]} {
            addiostats $iops $mbps
        }
        return
    }
    #Different formats some include AMPM some don't
    if { [ llength $line ] eq 12 } {
        lassign $line when ampm cpu usr nice sys iowait irq soft steal guest idle
    } else {
        if { [ llength $line ] eq 11 } {
            lassign $line when cpu usr nice sys iowait irq soft steal guest idle
        } else {
            putscli "CPU Metrics error: expecting 11 or 12 columns in mpstat data but got [ llength $line ]"
            set cpu 0
        }
    }
    #For the all CPU line add a list and insert the average over 10 seconds into the JOBMETRIC table
    if {[string match "all" $cpu]} {
            addstats $usr $sys $irq $idle
	}
	if { [ info exists usrlist ] && [ llength $usrlist ] eq 5 } {
	foreach x { usrlist syslist irqlist idlelist } y { usrgmean sysgmean irqgmean idlegmean } {
	set $y [format "%3.2f" [ gmean [ set $x ]]]
	}
    set iopsmean 0.00
    set mbpsmean 0.00
    if {[info exists iopslist] && [llength $iopslist] > 0} {
        set iopsmean [format "%.0f" [amean $iopslist]]
    }
    if {[info exists mbpslist] && [llength $mbpslist] > 0} {
        set mbpsmean [format "%.2f" [amean $mbpslist]]
    }
    	if { [ interp exists metrics_interp ] } {
	putscli "CPU all usr%-$usrgmean sys%-$sysgmean irq%-$irqgmean idle%-$idlegmean IOPS-$iopsmean MB/s-$mbpsmean"
	 if { [ info exists jobid] && $jobid != "" && $jobid != 0 } {
         if { [ string match Benchmark* $jobid ] } {
         set jobid [ regsub {Benchmark.*=} $jobid ""]
	 }
        hdbjobs eval {INSERT INTO JOBMETRIC(jobid,usr,sys,irq,idle,iops,mbps) VALUES($jobid,$usrgmean,$sysgmean,$irqgmean,$idlegmean,$iopsmean,$mbpsmean)}
        #Metrics started before job was running, if placeholder in jobsystem update with correct jobid
        set jobhost [ hdbjobs eval {select hostname from JOBSYSTEM where JOBID=$jobid} ]
        if {$jobhost eq ""} {
        set placehold [ hdbjobs eval {select hostname from JOBSYSTEM where JOBID="@@@"} ]
        if {$placehold eq ""} {
        #The jobid is not present in the jobsystem table and there is no placeholder
        #Likely metrics are continual running for multiple jobs so find system data from previous job
        hdbjobs eval {select hostname,cpumodel,system_vendor,system_type,os_name,memory,nic,storage,cloud_instance,other_software,extra from JOBSYSTEM where hostname=$agent_hostname LIMIT 1} {
        hdbjobs eval {INSERT INTO JOBSYSTEM(jobid,hostname,cpumodel,cpucount,system_vendor,system_type,os_name,memory,nic,storage,cloud_instance,other_software,extra) VALUES($jobid,$agent_hostname,$cpumodel,$metrics_cpucount,$system_vendor,$system_type,$os_name,$memory,$nic,$storage,$cloud_instance,$other_software,$extra)}}
        } else {
        hdbjobs eval {select hostname,cpumodel,cpucount from JOBSYSTEM where JOBID="@@@"} {
        hdbjobs eval {update JOBSYSTEM set jobid = $jobid where JOBID="@@@"}
                }
                }
    	} else {
	#The jobid is present in the jobsystem table
			;
        }
	}
	}
	foreach x { usrlist syslist irqlist idlelist } {
	set $x [list]
	}
	}
}
