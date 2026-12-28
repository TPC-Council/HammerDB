import os
tmpdir = os.getenv('TMP')

print("SETTING CONFIGURATION")
dbset('db','ob')
dbset('bm','TPC-H')

diset('connection','ob_host','127.0.0.1')
diset('connection','ob_port','2881')
diset('connection','ob_tenant','hammerdb')
diset('connection','ob_cluster','{}')

diset('tpch','ob_scale_fact','10')
diset('tpch','ob_tpch_user','root')
diset('tpch','ob_tpch_pass','{}')
diset('tpch','ob_tpch_dbase','tpch')

loadscript()
print("TEST STARTED")
vuset('vu','1')
vucreate()
jobid = tclpy.eval('vurun')
vudestroy()
print("TEST COMPLETE")
file_path = os.path.join(tmpdir , "ob_tproch" )
fd = open(file_path, "w")
fd.write(jobid)
fd.close()
exit()
