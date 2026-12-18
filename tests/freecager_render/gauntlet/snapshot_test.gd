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
	assert(e.stats.geometry==d.stats.geometry and e.rows[7]==old_tag)
	mesh.size=Vector3(1,1.2,1)
	builder.invalidate(mesh.get_instance_id())
	var resized:=builder.capture(owner,[copies],cam)
	assert(resized.stats.geometry!=e.stats.geometry and resized.rows[7]==old_tag)
	mm.visible_instance_count=0
	var f:=builder.capture(owner,[copies],cam)
	assert(f.rows.is_empty() and f.stats.instances==0)
	check_authored(owner,cam)
	check_reload(owner,cam,copies)
	await check_extended(owner,cam)
	owner.free()
	print("SNAPSHOT V2 PASS")
	quit()

func check_authored(owner,cam):
	var builder:=Snapshot.new()
	var a:=MeshInstance3D.new()
	a.mesh=QuadMesh.new()
	root.add_child(a)
	var desc:=preload("materials.gd").DEFAULT.duplicate()
	desc.type="Brushed"
	desc.roughness=.45
	desc.grain_scale=63.
	var brush:ShaderMaterial=preload("materials.gd").make("sample",desc,true)
	a.material_override=brush
	var p:=builder.capture(owner,[a],cam)
	assert(p.stats.adapters=={"brushed_v1":1} and p.rows[38]==-63.)
	brush.set_shader_parameter("rough",.8)
	var q:=builder.capture(owner,[a],cam)
	assert(p.stats.geometry==q.stats.geometry and q.stats.bindings!=p.stats.bindings)
	assert(is_equal_approx(q.rows[10],.8) and is_equal_approx(p.rows[10],.45))
	brush.set_shader_parameter("grain",1.01)
	assert(builder.capture(owner,[a],cam).stats.reasons.get("uniform")==1)
	brush.shader.code+="\n// unrecognized revision"
	builder.invalidate(brush.shader.get_instance_id())
	assert(builder.capture(owner,[a],cam).stats.reasons.get("shader")==1)
	var leaves:=ShaderMaterial.new()
	leaves.shader=Shader.new()
	leaves.shader.code=preload("boughs.gd").Cutout
	leaves.set_shader_parameter("spray_mask",preload("boughs.gd").new().mask())
	a.material_override=leaves
	var r:=builder.capture(owner,[a],cam)
	assert(r.stats.adapters=={"boughs_v1":1} and r.stats.rest_pose_boughs)
	assert(r.stats.mask_bytes==98312 and owner._texels.decode_u32(4)==192)
	assert(r.rows[38]==1 and is_equal_approx(r.rows[39],.345))
	var list:=[]
	for i in 17:
		var n:=MeshInstance3D.new()
		n.mesh=a.mesh
		var m:=StandardMaterial3D.new()
		m.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		m.albedo_texture=ImageTexture.create_from_image(Image.create(4,4,false,Image.FORMAT_RGBA8))
		n.material_override=m
		root.add_child(n)
		list.append(n)
	var s:=builder.capture(owner,list,cam)
	assert(s.stats.records==16 and s.stats.mask_pages==16 and s.stats.reasons.get("mask_limit")==1)
	assert(s.rows[38]==16*16384+1 and s.rows[15*40+38]==16*16384+1+15*18)
	for n in list:n.free()
	a.free()
	print("AUTHORED MATERIALS PASS")

func check_reload(owner,cam,copies):
	var builder:=Snapshot.new()
	copies.multimesh.visible_instance_count=-1
	var before:=builder.capture(owner,[copies],cam)
	var packed:=PackedScene.new()
	assert(packed.pack(copies)==OK)
	assert(ResourceSaver.save(packed,"res://instances.tscn")==OK)
	var disk:=ResourceLoader.load("res://instances.tscn","PackedScene",ResourceLoader.CACHE_MODE_IGNORE_DEEP)
	var n:=disk.instantiate() as MultiMeshInstance3D
	root.add_child(n)
	var after:=builder.capture(owner,[n],cam)
	assert(after.stats.records==1 and after.stats.skipped==1)
	assert(before.transforms==after.transforms and before.rows[7]!=after.rows[7])
	assert(after.rows[4]==1<<18 and after.rows[34]==1.)
	n.free()
	print("SCENE SAVE RELOAD PASS")

func check_extended(owner,cam):
	var builder:=Snapshot.new()
	builder.extended=true
	owner._extended=true
	var rig:=Skeleton3D.new()
	root.add_child(rig)
	rig.add_bone("moving")
	rig.reset_bone_poses()
	var obj:=MeshInstance3D.new()
	var a:=[]
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX]=PackedVector3Array([Vector3.ZERO,Vector3.UP,Vector3.RIGHT])
	a[Mesh.ARRAY_BONES]=PackedInt32Array([0,0,0,0,0,0,0,0,0,0,0,0])
	a[Mesh.ARRAY_WEIGHTS]=PackedFloat32Array([1,0,0,0,1,0,0,0,1,0,0,0])
	var m:=ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a)
	obj.mesh=m
	obj.skeleton=NodePath("..")
	obj.skin=rig.create_skin_from_rest_transforms()
	rig.add_child(obj)
	var shader:=ShaderMaterial.new()
	shader.shader=Shader.new()
	shader.shader.code="shader_type spatial;"
	shader.set_meta("cage_rt_material",StandardMaterial3D.new())
	obj.material_override=shader
	rig.force_update_all_bone_transforms()
	await process_frame
	builder.pose_signature(owner,obj,[])
	var rest:=builder.capture(owner,[obj],cam)
	assert(rest.stats.deformed==1 and rest.stats.proxy_bindings==1)
	assert(builder.capture(owner,[obj],cam).keys==rest.keys)
	rig.set_bone_pose_position(0,Vector3(0,0,2))
	rig.force_update_all_bone_transforms()
	await process_frame
	builder.pose_signature(owner,obj,[])
	var moved:=builder.capture(owner,[obj],cam)
	assert(moved.keys!=rest.keys and moved.rows[7]==rest.rows[7])
	assert(is_equal_approx(moved.prototypes[0].positions[2]-rest.prototypes[0].positions[2],2.0))
	rig.free()
	print("POSE AND PROXY PASS")
