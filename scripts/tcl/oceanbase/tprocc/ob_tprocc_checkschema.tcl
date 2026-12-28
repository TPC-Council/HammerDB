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
puts "CHECK SCHEMA STARTED"
checkschema
puts "CHECK SCHEMA COMPLETED"
