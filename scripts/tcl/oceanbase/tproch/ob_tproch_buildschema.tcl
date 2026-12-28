puts "SETTING CONFIGURATION"
dbset db ob
dbset bm TPC-H

diset connection ob_host 127.0.0.1
diset connection ob_port 2881
diset connection ob_tenant hammerdb
diset connection ob_cluster {}
diset connection ob_query_timeout 600

diset tpch ob_scale_fact 10
diset tpch ob_num_tpch_threads [ numberOfCPUs ]
diset tpch ob_tpch_user root
diset tpch ob_tpch_pass {}
diset tpch ob_tpch_dbase tpch
puts "SCHEMA BUILD STARTED"
buildschema
puts "SCHEMA BUILD COMPLETED"
