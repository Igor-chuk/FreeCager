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
var _materials:=PackedFloat32Array()
var _light_ids:Dictionary={}
var _tracking_lights:=false
var _lit_layers:=0
var _has_bounds:=false
var _bounds:=AABB()
var _shadow_only:=false
var _filter_casters:=false
const MAX_DIRECT:=4
const MAX_LOCAL:=12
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
		sig.append_array([t.get_instance_id(),t.global_transform,t.mesh.get_rid(),t.layers,int(t.cast_shadow)])
		for j in range(t.mesh.get_surface_count()):
			var mat:=t.get_active_material(j) as StandardMaterial3D
			sig.append(mat.get_instance_id() if mat else 0)
			if mat:sig.append_array([mat.albedo_color,mat.transparency,mat.albedo_texture,mat.shading_mode,mat.roughness,mat.metallic,mat.metallic_specular,mat.diffuse_mode,mat.specular_mode,mat.emission_enabled,mat.emission_texture,mat.emission,mat.emission_energy_multiplier,mat.emission_intensity])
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
	var lights:=PackedFloat32Array()
	var rd:=RenderingServer.get_rendering_device()
	if mode=="hybrid" and allowed and rd and rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) and rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS) and not _vertices.is_empty():
		lights=_light_state()
	_effect.commit({"mode":mode,"gen":_version,"vertices":_vertices,"materials":_materials,"lights":lights,"rt_allowed":allowed,"software":software,"mirror":_mirror.global_transform,"extent":(_mirror.mesh as QuadMesh).size*.5,"mix":clampf(reflectance,0.0,1.0),"debug_every_frame":debug_every_frame})

func _add_light(n:Node)->void:
	if n is Light3D:_light_ids[n.get_instance_id()]=true

func _remove_light(n:Node)->void:
	if n is Light3D:_light_ids.erase(n.get_instance_id())

func _light_state()->PackedFloat32Array:
	if not _tracking_lights:
		_tracking_lights=true
		get_tree().node_added.connect(_add_light)
		get_tree().node_removed.connect(_remove_light)
		for n in get_tree().root.find_children("*","Light3D",true,false):_add_light(n)
	var world:=_camera.get_world_3d()
	var env:Environment=_camera.environment if _camera.environment else world.environment
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
	var exposure:float=get_parent()._trace_exposure(_camera)
	var ambient:=Color(0,0,0)
	if env:
		if env.ambient_light_source==Environment.AMBIENT_SOURCE_COLOR:
			ambient=env.ambient_light_color.srgb_to_linear()*env.ambient_light_energy
		elif env.ambient_light_source==Environment.AMBIENT_SOURCE_BG and env.background_mode==Environment.BG_COLOR:
			ambient=env.background_color.srgb_to_linear()*env.background_energy_multiplier
	var directions:Array[Dictionary]=[]
	var lamps:Array[Dictionary]=[]
	for id in _light_ids:
		var l:=instance_from_id(id) as Light3D
		if not l or not l.is_visible_in_tree() or l.get_world_3d()!=world or absf(l.light_energy)<.00001:continue
		var receiver:=int(l.light_cull_mask)&0xfffff
		if (receiver&_lit_layers)==0:continue
		var color:=l.light_color.srgb_to_linear() * (l.get_correlated_color() as Color if physical else Color.WHITE)
		var strength:float=l.light_energy * (-1.0 if l.light_negative else 1.0) * exposure
		var opacity:float=l.shadow_opacity if l.shadow_enabled else 0.
		var caster:=int(l.shadow_caster_mask)&0xfffff
		if l is DirectionalLight3D:
			if l.sky_mode==DirectionalLight3D.SKY_MODE_SKY_ONLY:continue
			var d:=l.global_transform.basis.z.normalized()
			var rgb:=color*strength*(l.light_intensity_lux/PI if physical else 1.)
			directions.append({"rank":absf(rgb.get_luminance()),"id":id,"data":PackedFloat32Array([d.x,d.y,d.z,opacity,rgb.r,rgb.g,rgb.b,l.light_specular,receiver,caster,0.,0.])})
		elif l is OmniLight3D or l is SpotLight3D:
			var pos:=l.global_position
			var radius:float=l.omni_range if l is OmniLight3D else l.spot_range
			var r:=pos.distance_to(pos.clamp(_bounds.position,_bounds.end)) if _has_bounds else 0.
			if r>=radius:continue
			var intensity:float=(l.light_intensity_lumens/(PI*PI*(4. if l is OmniLight3D else 1.))) if physical else 1.
			var rgb:=color*strength*intensity
			var attenuation:float=l.omni_attenuation if l is OmniLight3D else l.spot_attenuation
			var aim:Vector3=-l.global_transform.basis.z.normalized()
			var cone:=cos(deg_to_rad(l.spot_angle)) if l is SpotLight3D else -2.
			var exp:=1./maxf(.0001,l.spot_angle_attenuation) if l is SpotLight3D else 1.
			var cutoff:=1.-pow(r/radius,4.)
			var rank:=absf(rgb.get_luminance())*cutoff*cutoff*pow(maxf(r,1.),-attenuation)
			lamps.append({"rank":rank,"id":id,"data":PackedFloat32Array([pos.x,pos.y,pos.z,radius,rgb.r,rgb.g,rgb.b,attenuation,aim.x,aim.y,aim.z,cone,
				exp,opacity,receiver,caster,l.light_specular*2.,l.distance_fade_begin,l.distance_fade_shadow,l.distance_fade_length if l.distance_fade_enabled else 0.])})
	# Prefer lights capable of affecting the registered target bounds, then the
	# strongest estimated contribution. Scene insertion order is only a tie.
	var order:=func(a:Dictionary,b:Dictionary)->bool: return a.rank>b.rank if a.rank!=b.rank else a.id<b.id
	directions.sort_custom(order);lamps.sort_custom(order)
	var dcount:=mini(directions.size(),MAX_DIRECT)
	var lcount:=mini(lamps.size(),MAX_LOCAL)
	var eye:=_camera.get_camera_transform()
	var packed:=PackedFloat32Array([ambient.r,ambient.g,ambient.b,exposure,dcount,lcount,int(_shadow_only),int(_filter_casters),eye.origin.x,eye.origin.y,eye.origin.z,0.,eye.basis.z.x,eye.basis.z.y,eye.basis.z.z,0.])
	for i in dcount:packed.append_array(directions[i].data)
	packed.resize(16+MAX_DIRECT*12)
	for i in lcount:packed.append_array(lamps[i].data)
	packed.resize(16+MAX_DIRECT*12+MAX_LOCAL*20)
	return packed

func _snapshot(surfaces:Array[MeshInstance3D])->void:
	_vertices=PackedFloat32Array();_materials=PackedFloat32Array()
	_lit_layers=0;_has_bounds=false;_shadow_only=false;_filter_casters=false
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
	for node in surfaces:
		var xf:=node.global_transform
		if absf(xf.basis.determinant())<.00000001:continue
		var normal_xf:=xf.basis.inverse().transposed()
		var layers:=int(node.layers)&0xfffff
		var shadows:=int(node.cast_shadow)
		for s in range(node.mesh.get_surface_count()):
			var mat:=node.get_active_material(s) as StandardMaterial3D
			if not mat or mat.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED or mat.albedo_texture:continue
			if node.mesh is ArrayMesh and (node.mesh as ArrayMesh).surface_get_primitive_type(s)!=Mesh.PRIMITIVE_TRIANGLES:continue
			var a:=node.mesh.surface_get_arrays(s)
			if a.size()!=Mesh.ARRAY_MAX:continue
			var vv:PackedVector3Array=a[Mesh.ARRAY_VERTEX] if a[Mesh.ARRAY_VERTEX]!=null else PackedVector3Array()
			var ii:PackedInt32Array=a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
			var nn:PackedVector3Array=a[Mesh.ARRAY_NORMAL] if a[Mesh.ARRAY_NORMAL]!=null else PackedVector3Array()
			var count:=ii.size() if not ii.is_empty() else vv.size()
			if count%3!=0 or count+_vertices.size()/3.0>3*32768:
				_vertices.clear();_materials.clear();return
			var base:=mat.albedo_color.srgb_to_linear()
			var emission:=Color(0,0,0)
			if mat.emission_enabled and not mat.emission_texture:
				emission=mat.emission.srgb_to_linear()*mat.emission_energy_multiplier*(mat.emission_intensity if physical else 1.)
			var unshaded:=mat.shading_mode==BaseMaterial3D.SHADING_MODE_UNSHADED
			var flags:=(int(mat.diffuse_mode)&3)|((int(mat.specular_mode)&3)<<2)|(16 if unshaded else 0)
			if not unshaded and shadows!=3:
				_lit_layers|=layers
				var bounds:=xf*node.get_aabb()
				_bounds=_bounds.merge(bounds) if _has_bounds else bounds
				_has_bounds=true
			_shadow_only=_shadow_only or shadows==3
			_filter_casters=_filter_casters or shadows==0
			for face in range(0,count,3):
				var i:=face if ii.is_empty() else ii[face]
				var j:=face+1 if ii.is_empty() else ii[face+1]
				var k:=face+2 if ii.is_empty() else ii[face+2]
				if mini(i,mini(j,k))<0 or maxi(i,maxi(j,k))>=vv.size():continue
				var x:=xf*vv[i];var y:=xf*vv[j];var z:=xf*vv[k]
				var gn:=(z-x).cross(y-x).normalized() # Godot front faces are clockwise.
				if not x.is_finite() or not y.is_finite() or not z.is_finite() or gn.is_zero_approx():continue
				var n0:=(normal_xf*nn[i]).normalized() if nn.size()==vv.size() else gn
				var n1:=(normal_xf*nn[j]).normalized() if nn.size()==vv.size() else gn
				var n2:=(normal_xf*nn[k]).normalized() if nn.size()==vv.size() else gn
				if not n0.is_finite() or n0.is_zero_approx():n0=gn
				if not n1.is_finite() or n1.is_zero_approx():n1=gn
				if not n2.is_finite() or n2.is_zero_approx():n2=gn
				_vertices.append_array(PackedFloat32Array([x.x,x.y,x.z,y.x,y.y,y.z,z.x,z.y,z.z]))
				_materials.append_array(PackedFloat32Array([base.r,base.g,base.b,flags,emission.r,emission.g,emission.b,mat.metallic_specular,
					gn.x,gn.y,gn.z,layers,n0.x,n0.y,n0.z,shadows,n1.x,n1.y,n1.z,mat.roughness,n2.x,n2.y,n2.z,mat.metallic]))
