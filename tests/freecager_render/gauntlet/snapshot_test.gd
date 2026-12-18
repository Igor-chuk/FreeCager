extends SceneTree
const Controller=preload("controller.gd")
const Snapshot=preload("snapshot_v2.gd")
func _initialize():
	run.call_deferred()

func run():
	var owner:=Controller.new()
	owner.global_scope=3
	var builder:=Snapshot.new()
	var cam:=Camera3D.new()
	root.add_child(cam)
	var mesh:=BoxMesh.new()
	var copies:=MultiMeshInstance3D.new()
	var mm:=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.use_colors=true
	mm.mesh=mesh
	mm.instance_count=2
	copies.multimesh=mm
	copies.layers=1<<18
	copies.position=Vector3(1,2,3)
	var mat:=StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo=true
	copies.material_override=mat
	root.add_child(copies)
	for i in 2:
		mm.set_instance_transform(i,Transform3D(Basis.IDENTITY.scaled(Vector3(-2,1.5,.5)),Vector3(i*4,0,0)))
		mm.set_instance_color(i,Color.GREEN if i else Color.RED)
	var a:=builder.capture(owner,[copies],cam)
	assert(a.stats.prototypes==1 and a.stats.records==2 and a.stats.expanded_triangles==24)
	assert(a.transforms[1].origin==Vector3(5,2,3) and a.rows[37]==-1)
	assert(a.rows[4]==1<<18 and a.rows[32]==1 and a.rows[73]==1)
	var old_tag:float=a.rows[47]
	mm.set_instance_transform(1,Transform3D(Basis.IDENTITY,Vector3(6,0,0)))
	var b:=builder.capture(owner,[copies],cam)
	assert(b.stats.geometry==a.stats.geometry and b.stats.transform!=a.stats.transform)
	assert(b.previous[1]==a.transforms[1] and b.changed==[1] and b.rows[47]==old_tag)
	mm.set_instance_color(1,Color.BLUE)
	var c:=builder.capture(owner,[copies],cam)
	assert(c.stats.transform==b.stats.transform and c.stats.bindings!=b.stats.bindings)
	assert(b.rows[73]==1 and c.rows[74]==1 and a.rows[73]==1)
	mm.set_instance_transform(0,Transform3D(Basis.IDENTITY.scaled(Vector3(0,1,1)),Vector3.ZERO))
	var d:=builder.capture(owner,[copies],cam)
	assert(d.stats.records==1 and d.stats.skipped==1 and d.rows[7]==old_tag)
	builder.invalidate(mesh.get_instance_id())
	var e:=builder.capture(owner,[copies],cam)
	assert(e.stats.geometry!=d.stats.geometry and e.rows[7]==old_tag)
	mm.visible_instance_count=0
	var f:=builder.capture(owner,[copies],cam)
	assert(f.rows.is_empty() and f.stats.instances==0)
	owner.free()
	print("SNAPSHOT V2 PASS")
	quit()
