#!/bin/tclsh

puts "SETTING CONFIGURATION"
dbset db ob
dbset bm TPC-H

diset connection ob_host 127.0.0.1
diset connection ob_port 2881
diset connection ob_tenant hammerdb
diset connection ob_cluster {}

diset tpch ob_tpch_user root
diset tpch ob_tpch_pass {}
diset tpch ob_tpch_dbase tpch
puts " CHECK SCHEMA STARTED"
checkschema
puts "CHECK SCHEMA COMPLETED"
