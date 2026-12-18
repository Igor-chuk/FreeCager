extends SceneTree
# Stage next to coverage.gd, e.g. via test_data.py.
const Coverage=preload("coverage.gd")

func _initialize():
	run.call_deferred()

func run():
	var audit:=Coverage.new()
	var cam:=Camera3D.new()
	root.add_child(cam)
	var n:=MultiMeshInstance3D.new()
	var mm:=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.mesh=BoxMesh.new()
	mm.instance_count=5
	n.multimesh=mm
	root.add_child(n)
	audit.begin(1)
	audit.visit(n,cam,null,false)
	assert(audit.scan.instance_rejections.multimesh_v1==5)
	n.hide()
	n.layers=1<<18
	cam.cull_mask=1
	mm.visible_instance_count=2
	audit.begin(1)
	audit.visit(n,cam,null,false)
	assert(audit.scan.instance_rejections=={"hidden":2})
	assert(audit.scan.secondary=={"layers":1,"multimesh_v1":1})
	assert(audit.scan.hidden_tail==3)
	n.show()
	cam.cull_mask=1<<18
	audit.begin(1)
	audit.visit(n,cam,null,true)
	assert(audit.scan.eligible_instances==2)
	mm.visible_instance_count=0
	audit.begin(1)
	audit.visit(n,cam,null,true)
	assert(audit.scan.node_rejections.empty_prefix==1)
	audit.reset_snapshot()
	audit.surface(mm.mesh,0,2)
	assert(audit.snapshot.triangles==24)
	print("COVERAGE PASS")
	quit()
