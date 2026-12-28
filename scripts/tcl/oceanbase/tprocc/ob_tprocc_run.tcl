set tmpdir $::env(TMP)
puts "SETTING CONFIGURATION"
dbset db ob
dbset bm TPC-C

diset connection ob_host 127.0.0.1
diset connection ob_port 2881
diset connection ob_tenant hammerdb
diset connection ob_cluster {}

diset tpcc ob_user root
diset tpcc ob_pass {}
diset tpcc ob_dbase tpcc
diset tpcc ob_driver timed
diset tpcc ob_rampup 2
diset tpcc ob_duration 5
diset tpcc ob_allwarehouse true
diset tpcc ob_timeprofile true

loadscript
puts "TEST STARTED"
vuset vu vcpu
vucreate
tcstart
tcstatus
set jobid [ vurun ]
vudestroy
tcstop
puts "TEST COMPLETE"
set of [ open $tmpdir/ob_tprocc w ]
puts $of $jobid
close $of
