extends Node
## Opt-in bounded Forward+ effect for one camera, one unshaded XY QuadMesh.
const Effect = preload("effect.gd")
var reflectance := 0.88
var debug_every_frame := false
var _camera:Camera3D
var _mirror:MeshInstance3D
var _targets:Array=[]
var _mode := "off"
var _effect:CompositorEffect
var _prior:Compositor
var _composite:Compositor
var _version:=0
var _signature := []
var _vertices:=PackedFloat32Array()
var _colors:=PackedFloat32Array()
var _unavailable := ""

func configure(camera: Camera3D, mirror: MeshInstance3D, static_opaque_targets: Array, mode:String="hybrid")->bool:
	detach()
	_unavailable=""
	if not is_instance_valid(camera) or not is_instance_valid(mirror) or not (mirror.mesh is QuadMesh):
		_unavailable="explicit_camera_and_xy_quad_required";return false
	if RenderingServer.get_rendering_device()==null or RenderingServer.get_current_rendering_method()!="forward_plus":
		_unavailable="forward_plus_required";return false
	if absf(mirror.global_transform.basis.determinant())<.000001:
		_unavailable="singular_mirror";return false
	_camera=camera;_mirror=mirror
	set_targets(static_opaque_targets)
	_prior=camera.compositor
	_composite=Compositor.new()
	var fx:Array[CompositorEffect]=[]
	if _prior:
		fx.assign(_prior.compositor_effects)
	else:
		for node in get_tree().root.find_children("*","WorldEnvironment",true,false):
			if node is WorldEnvironment and node.get_viewport().find_world_3d()==camera.get_world_3d() and node.compositor:
				fx.assign(node.compositor.compositor_effects);break
	_effect=Effect.new()
	fx.append(_effect)
	_composite.compositor_effects=fx
	_camera.compositor=_composite
	return set_mode(mode)

func set_targets(static_opaque_targets:Array)->void:
	_targets.clear()
	for target in static_opaque_targets:
		if target!=_mirror and is_instance_valid(target) and target is MeshInstance3D and _targets.size()<256:
			_targets.append(weakref(target))

func set_mode(mode:String)->bool:
	if mode not in ["off","ssr","hybrid"]:return false
	_mode=mode
	if _effect:
		_effect.enabled=mode!="off"
		_publish()
	return true

func get_status()->Dictionary:
	if not _unavailable.is_empty():return {"backend":"raster","reason":_unavailable,"traced":0}
	if _mode=="off" or not _effect:return {"backend":"off","reason":"disabled","traced":0}
	return _effect.status()

func detach()->void:
	if is_instance_valid(_camera) and _camera.compositor==_composite:_camera.compositor=_prior
	if _effect:_effect.dispose()
	_effect=null;_composite=null;_prior=null;_camera=null;_mirror=null;_targets.clear();_signature.clear()
	_mode="off"

func _exit_tree()->void:
	detach()

func _process(_delta:float)->void:
	if not _effect or _mode=="off":return
	if not is_instance_valid(_camera) or not is_instance_valid(_mirror) or not _mirror.is_inside_tree() or not (_mirror.mesh is QuadMesh):
		detach();_unavailable="receiver_removed";return
	_publish()

func _publish()->void:
	if not _effect:return
	if _mode=="off":
		_effect.commit({"mode":"off"});return
	var valid:Array[MeshInstance3D]=[]
	var sig: Array=[]
	for weak in _targets:
		var t:MeshInstance3D=weak.get_ref()
		if not t or not t.is_inside_tree() or not t.is_visible_in_tree() or (t.layers&_camera.cull_mask)==0 or not t.mesh or t.skin:continue
		if not (t.mesh is ArrayMesh or t.mesh is BoxMesh):continue
		if t.mesh is ArrayMesh and (t.mesh as ArrayMesh).get_blend_shape_count()>0:continue
		sig.append(t.get_instance_id());sig.append(t.global_transform);sig.append(t.mesh.get_rid())
		for j in range(t.mesh.get_surface_count()):
			var mat:=t.get_active_material(j) as StandardMaterial3D
			sig.append(mat.get_instance_id() if mat else 0)
			if mat:sig.append(mat.albedo_color);sig.append(mat.transparency);sig.append(mat.albedo_texture);sig.append(mat.shading_mode)
		valid.append(t)
	if sig!=_signature:
		_signature=sig
		_snapshot(valid)
		_version+=1
	var type:=RenderingServer.get_video_adapter_type()
	var software:=type==RenderingDevice.DEVICE_TYPE_CPU
	var gpu:=type in [RenderingDevice.DEVICE_TYPE_DISCRETE_GPU,RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU]
	var allowed:bool=RenderingServer.get_current_rendering_driver_name()=="vulkan" and (gpu or (software and "--allow-software-lab" in OS.get_cmdline_user_args()))
	var mode:=_mode if _mirror.is_visible_in_tree() and (_mirror.layers&_camera.cull_mask)!=0 and absf(_mirror.global_transform.basis.determinant())>.000001 else "off"
	_effect.commit({"mode":mode,"gen":_version,"vertices":_vertices,"colors":_colors,"rt_allowed":allowed,"software":software,"mirror":_mirror.global_transform,"extent":(_mirror.mesh as QuadMesh).size*.5,"mix":clampf(reflectance,0.0,1.0),"debug_every_frame":debug_every_frame})

func _snapshot(surfaces:Array[MeshInstance3D])->void:
	_vertices=PackedFloat32Array();_colors=PackedFloat32Array()
	for node in surfaces:
		for s in range(node.mesh.get_surface_count()):
			var mat:=node.get_active_material(s) as StandardMaterial3D
			if not mat or mat.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED or mat.albedo_texture:continue
			if node.mesh is ArrayMesh and (node.mesh as ArrayMesh).surface_get_primitive_type(s)!=Mesh.PRIMITIVE_TRIANGLES:continue
			var a:=node.mesh.surface_get_arrays(s)
			if a.size()!=Mesh.ARRAY_MAX:continue
			var vv:PackedVector3Array=a[Mesh.ARRAY_VERTEX] if a[Mesh.ARRAY_VERTEX]!=null else PackedVector3Array()
			var ii:PackedInt32Array=a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
			var count:=ii.size() if not ii.is_empty() else vv.size()
			if count%3!=0 or count+_vertices.size()/3.0>3*32768:
				_vertices.clear();_colors.clear();return
			var value:=mat.albedo_color.srgb_to_linear()
			for i in range(count):
				var index:=i if ii.is_empty() else ii[i]
				if index<0 or index>=vv.size():
					_vertices.clear();_colors.clear();return
				var v:=node.global_transform*vv[index]
				_vertices.append_array(PackedFloat32Array([v.x,v.y,v.z]))
				if i%3==0:_colors.append_array(PackedFloat32Array([value.r,value.g,value.b,1]))
