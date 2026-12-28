puts "SETTING CONFIGURATION"
dbset db ob
dbset bm TPC-C

diset connection ob_host 127.0.0.1
diset connection ob_port 2881
diset connection ob_tenant hammerdb
diset connection ob_cluster {}

set warehouse [ numberOfWHs ]
set vu [ numberOfCPUs ]
if { $warehouse > 2000 } {
    set max_build_vu [ expr { int($warehouse / 10) } ]
    if { $vu > $max_build_vu } {
        set vu $max_build_vu
    }
}
diset tpcc ob_count_ware $warehouse
diset tpcc ob_num_vu $vu
diset tpcc ob_user root
diset tpcc ob_pass {}
diset tpcc ob_dbase tpcc
if { $warehouse >= 200 } {
    diset tpcc ob_distributed_schema true
} else {
    diset tpcc ob_distributed_schema false
}
puts "SCHEMA BUILD STARTED"
buildschema
puts "SCHEMA BUILD COMPLETED"
