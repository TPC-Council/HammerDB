print("SETTING CONFIGURATION")
dbset('db','ob')
dbset('bm','TPC-C')

diset('connection','ob_host','127.0.0.1')
diset('connection','ob_port','2881')
diset('connection','ob_tenant','hammerdb')
diset('connection','ob_cluster','{}')

warehouse = int(tclpy.eval('numberOfWHs'))
vu = int(tclpy.eval('numberOfCPUs'))
if warehouse > 2000:
    max_build_vu = warehouse // 10
    if vu > max_build_vu:
        vu = max_build_vu
diset('tpcc','ob_count_ware',warehouse)
diset('tpcc','ob_num_vu',vu)
diset('tpcc','ob_user','root')
diset('tpcc','ob_pass','{}')
diset('tpcc','ob_dbase','tpcc')
if (warehouse >= 200):
    diset('tpcc','ob_distributed_schema','true')
else:
    diset('tpcc','ob_distributed_schema','false')

print("SCHEMA BUILD STARTED")
buildschema()
print("SCHEMA BUILD COMPLETED")
exit()
