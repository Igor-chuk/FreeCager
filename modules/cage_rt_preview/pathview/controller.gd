extends Node
## Opt-in experimental camera pass. Project default is OFF. Rendering never falls back to CPU path tracing.
const Effect = preload("effect.gd")
const SnapshotV2 = preload("snapshot_v2.gd")
var _v2:bool="--cage-snapshot-v2" in OS.get_cmdline_user_args() or ProjectSettings.get_setting("rendering/cage/path_view/experimental_snapshot_v2",false)
var _extended:bool=_v2 and "--cage-extended-rt" in OS.get_cmdline_user_args()
var _builder=SnapshotV2.new() if _v2 else null
var _packet:Dictionary={}
var _unobserved:=false
const Coverage = preload("coverage.gd")
var _profiling:bool="--cage-rt-profile" in OS.get_cmdline_user_args()
var _coverage=Coverage.new() if _profiling else null
var _multimeshes:Dictionary={}
var mode:int=0 # 0 project, 1 disabled, 2 explicit RT (runtime GPU selection still applies).
var max_side:int=0
var quality:int=1
var surface_reflections:=true
var auto_use_probes:=false
var global_scope:=0 # 0 legacy, 1 full PT, 2 mirror-only, 3 scene RT (shadows + a specular ray, no diffuse bounces)
var _meshes:Dictionary={}
var _lights:Dictionary={}
var _tracking:=false
var _seen:=0
var _water_count:=0
var _material_water_count:=0
var _special_geometry:=0
var _mirrors:=0
var _fallback:Dictionary={}
var _fallback_update:=0.
var _probe_signature:int=0
var _skipped_instances:=0
var _camera:Camera3D
var _pending_camera:Camera3D
var _effect:CompositorEffect
var _prior:Compositor
var _composite:Compositor
var _reason:="waiting_for_camera"
var _sig:Array=[]
var _vertices:=PackedFloat32Array()
var _colors:=PackedFloat32Array()
var _normals:=PackedFloat32Array()
var _texels:=PackedByteArray()
var _image_cache:Dictionary={}
var _observed:Dictionary={}
var _change_epoch:=0
var _tex_ids:Dictionary={}
var _generation:=0
var _skipped:=0
var _overflow:=false
var _lighting_bounds:Array[AABB]=[]
var _lighting_layers:=PackedInt32Array()
var _lighting_all_bounds:=AABB()
var _light_distances:Dictionary={}
const LOCAL_LIGHT_LIMIT:=8
const SPATIAL_LIGHT_LIMIT:=128
var _spatial:bool=_v2 and ("--cage-secondary-lights" in OS.get_cmdline_user_args() or ProjectSettings.get_setting("rendering/cage/path_view/experimental_secondary_lights",false))
var _stable:bool=_v2 and ("--cage-stable-history" in OS.get_cmdline_user_args() or ProjectSettings.get_setting("rendering/cage/path_view/experimental_stable_history",false))
var _light_source:=PackedFloat32Array()
var _light_table:=PackedFloat32Array()
var _light_version:=0
var _light_count:=0

# World-space groups of at most eight local lights. Conservative sphere
# bounds are tested at the actual hit, including surfaces outside the camera.
# The same light can affect many receivers without being stored per object.
static func _light_groups(items:Array,groups:Array)->void:
	var bounds:=AABB(items[0].position,Vector3.ZERO)
	for item in items:bounds=bounds.expand(item.position)
	if items.size()>8:
		var axis:=bounds.size.max_axis_index()
		items.sort_custom(func(a,b):return a.position[axis]<b.position[axis] if a.position[axis]!=b.position[axis] else a.id<b.id)
		var mid:=items.size()>>1
		_light_groups(items.slice(0,mid),groups)
		_light_groups(items.slice(mid),groups)
		return
	for item in items:
		var r:=Vector3.ONE*float(item.data[3])
		bounds=bounds.expand(item.position-r).expand(item.position+r)
	groups.append({"bounds":bounds.grow(.0001),"items":items})

static func _pack_lights(items:Array)->PackedFloat32Array:
	var groups:Array=[]
	_light_groups(items,groups)
	var table:=PackedFloat32Array([groups.size(),items.size(),0,0])
	var cursor:=1+2*groups.size()
	for group in groups:
		var b:AABB=group.bounds
		table.append_array(PackedFloat32Array([b.position.x,b.position.y,b.position.z,cursor,b.end.x,b.end.y,b.end.z,group.items.size()]))
		cursor+=5*group.items.size()
	for group in groups:
		for item in group.items:table.append_array(item.data)
	return table

func get_status()->Dictionary:
	var result:=_runtime_status()
	result["snapshot_version"]=2 if _v2 else 1
	if _v2 and _packet.has("stats"):
		result["snapshot_v2"]=_packet.stats.duplicate(true)
		result["observation_fallback"]=_unobserved
		result["local_lights_budget"]=SPATIAL_LIGHT_LIMIT if _spatial else LOCAL_LIGHT_LIMIT
		result["secondary_candidates"]=_light_count
		result["secondary_overflow"]=maxi(0,_light_count-int(result.local_lights_budget))
		result["secondary_groups"]=int(_light_table[0]) if not _light_table.is_empty() else 0
		result["stable_history"]=_stable
	if _profiling and _reason not in ["disabled","waiting_for_camera"] and _coverage.scan.has("nodes"):
		result["coverage"]=_coverage.report()
	return result

func _runtime_status()->Dictionary:
	if not _effect or not _reason.is_empty():
		return {"backend":"raster_probe_reflections" if not _fallback.is_empty() else "raster","reason":_reason,"camera_color_composed":false,"scene_meshes":_meshes.size(),"probes":_fallback.size(),"mirrors":_mirrors,"skipped_surfaces":_skipped}
	var r:Dictionary=_effect.status()
	if global_scope==3 and r.get("camera_color_composed",false):
		var raw_backend:=str(r.get("backend",""))
		var prefix:="software_" if raw_backend.begins_with("software") else ""
		r["backend"]=prefix+("cage_compute_scene_rt" if "compute" in raw_backend else "vulkan_scene_rt")
		r["max_bounces"]=1;r["diffuse_bounces"]=0
		if str(r.get("reason","")).is_empty():r["reason"]="scene_shadow_and_specular_rays"
	r["skipped_surfaces"]=_skipped;r["skipped_instances"]=_skipped_instances;r["scene_meshes"]=_seen;r["mirrors"]=_mirrors;r["scope"]=global_scope;r["scene_rt_shadows"]=global_scope==3 and r.get("camera_color_composed",false);r["scene_rt_reflections"]=global_scope==3 and r.get("camera_color_composed",false);r["local_lights_budget"]=8;r["water_surfaces"]=_water_count;r["material_water_surfaces"]=_material_water_count;r["surface_reflections"]="traced" if surface_reflections and not auto_use_probes else ("raster_probe" if not _fallback.is_empty() else "raster")
	return r
func _detach()->void:
	if is_instance_valid(_pending_camera) and _pending_camera.get_meta("_cage_requested_path",0)==get_instance_id():
		_pending_camera.remove_meta("_cage_requested_path")
	_pending_camera=null
	if is_instance_valid(_camera):
		if _camera.compositor==_composite:_camera.compositor=_prior
		if _camera.get_meta("_cage_path_controller",0)==get_instance_id():_camera.remove_meta("_cage_path_controller")
	if _effect:_effect.dispose()
	_effect=null;_camera=null;_prior=null;_composite=null;_sig=[]
	if _v2:
		_packet={}
		_builder=SnapshotV2.new()
		_image_cache.clear()
		_texels=PackedByteArray()
		_light_table=PackedFloat32Array()
		_light_source=PackedFloat32Array()
		_light_count=0

func _exit_tree()->void:
	_clear_fallback()
	_detach()

func _is_mirror(n:Node)->bool:
	if n.is_class("CageWaterSurface3D"):return true
	if n.has_meta("cage_mirror"):return bool(n.get_meta("cage_mirror"))
	var named:=String(n.name).to_lower()
	return named=="mirror" or named.begins_with("mirror_") or named.begins_with("mirror.") or (named.begins_with("mirror") and named.trim_prefix("mirror").is_valid_int()) or n.is_in_group("cage_path_mirror")

func _invalidated(id:int)->void:
	_image_cache.erase(id);_change_epoch+=1
	if _v2:_builder.invalidate(id)
func _observe(res:Resource)->void:
	if not res:return
	var id:=res.get_instance_id()
	if _observed.has(id):return
	if _observed.size()>=2048:
		for key in _observed.keys():
			if not is_instance_id_valid(key):_observed.erase(key)
	if _observed.size()>=2048:
		if _v2:_unobserved=true
		return
	_observed[id]=true;res.changed.connect(_invalidated.bind(id))
func _track(n:Node)->void:
	if n is MeshInstance3D:_meshes[n.get_instance_id()]=true
	elif n is MultiMeshInstance3D and (_profiling or _v2):_multimeshes[n.get_instance_id()]=true
	elif n is Light3D:_lights[n.get_instance_id()]=true
func _untrack(n:Node)->void:
	var i:=n.get_instance_id()
	_meshes.erase(i);_multimeshes.erase(i);_lights.erase(i);_light_distances.erase(i)
	if _fallback.has(i):_release_fallback(i)
func _start_tracking()->void:
	if _tracking:return
	_tracking=true
	get_tree().node_added.connect(_track);get_tree().node_removed.connect(_untrack)
	for n in get_tree().root.find_children("*","MeshInstance3D",true,false):_track(n)
	if _profiling or _v2:
		for n in get_tree().root.find_children("*","MultiMeshInstance3D",true,false):_track(n)
	for n in get_tree().root.find_children("*","Light3D",true,false):_track(n)
func _objects(index:Dictionary)->Array:
	var list:Array=[]
	for i in index:
		var obj:=instance_from_id(i)
		if is_instance_valid(obj):list.append(obj)
	return list
func _release_fallback(i:int)->void:
	var rec:Dictionary=_fallback[i];_fallback.erase(i)
	var obj:=instance_from_id(i) as MeshInstance3D
	if obj and obj.material_override==rec.mat:obj.material_override=rec.old
	var probe:=instance_from_id(rec.id) as ReflectionProbe
	if probe and not probe.is_queued_for_deletion():probe.queue_free()
func _clear_fallback()->void:
	for i in _fallback.keys():_release_fallback(i)
func _probe_fallback(camera:Camera3D,dt:float)->void:
	if not surface_reflections:
		_clear_fallback();return
	if not global_scope or not RenderingServer.get_rendering_device():return
	_fallback_update-=dt
	if _fallback_update>0.:return
	_fallback_update=.4
	var stamp:Array=[_change_epoch]
	for n in _objects(_meshes):
		var me:=n as MeshInstance3D
		if me and me.mesh and me.get_world_3d()==camera.get_world_3d():
			_observe(me.mesh)
			for si in me.mesh.get_surface_count():
				var material:=me.get_active_material(si);_observe(material)
				if material is BaseMaterial3D:_observe(material.albedo_texture)
				stamp.append(material.get_instance_id() if material else 0)
			stamp.append_array([me.get_instance_id(),me.global_transform,me.is_visible_in_tree(),me.mesh.get_rid()])
	for n in _objects(_lights):
		var l:=n as Light3D
		if l and l.get_world_3d()==camera.get_world_3d():stamp.append_array([l.get_instance_id(),l.global_transform,l.light_energy,l.light_color,l.is_visible_in_tree()])
	var h:=hash(stamp);var dirty:bool=h!=_probe_signature;_probe_signature=h
	var keep:Dictionary={};_mirrors=0
	for n in _objects(_meshes):
		var m:=n as MeshInstance3D
		if not m or not m.mesh or not _is_mirror(m) or not m.is_visible_in_tree() or m.get_world_3d()!=camera.get_world_3d():continue
		_mirrors+=1
		if keep.size()>=4:continue
		var id:=m.get_instance_id();keep[id]=true
		if _fallback.has(id):continue
		var probe:=ReflectionProbe.new();probe.name="CAGEReflectionProbe";probe.size=(m.global_transform*m.get_aabb()).size.abs()+Vector3.ONE*1.5;probe.max_distance=40.;probe.box_projection=false;probe.blend_distance=.12
		var prior:=m.material_override
		var mat:Material=prior
		if not m.is_class("CageWaterSurface3D"):
			var polished:=StandardMaterial3D.new();polished.albedo_color=Color(.95,.96,.98);polished.metallic=1.;polished.roughness=.045;mat=polished;m.material_override=mat
		m.add_child(probe,false,Node.INTERNAL_MODE_BACK)
		probe.top_level=true;probe.global_position=m.to_global(m.get_aabb().get_center())+(m.global_transform.basis.y if m.is_class("CageWaterSurface3D") else m.global_transform.basis.z).normalized()*.15
		_fallback[id]={"id":probe.get_instance_id(),"mat":mat,"old":prior}
	for id in _fallback.keys():
		if not keep.has(id):_release_fallback(id)
		else:
			var obj:=instance_from_id(id) as MeshInstance3D;var probe:=instance_from_id(_fallback[id].id) as ReflectionProbe
			if obj and probe:
				var pos:=obj.to_global(obj.get_aabb().get_center())+(obj.global_transform.basis.y if obj.is_class("CageWaterSurface3D") else obj.global_transform.basis.z).normalized()*.15
				if pos.distance_squared_to(probe.global_position)>.0025:probe.global_position=pos
				if dirty:probe.update_mode=ReflectionProbe.UPDATE_ONCE


var _status_layer:CanvasLayer
var _status_label:Label
var _status_back:PanelContainer
var _status_timer:=0.
func _update_badge(dt:float)->void:
	if not global_scope:return
	_status_timer-=dt
	if _status_timer>0.:return
	_status_timer=.25
	var show:bool=OS.has_feature("editor") and ProjectSettings.get_setting("rendering/cage/studio/play_status",true)
	if not show:
		if _status_layer:_status_layer.visible=false
		return
	if not _status_layer:
		_status_layer=CanvasLayer.new();_status_layer.layer=110;add_child(_status_layer,false,Node.INTERNAL_MODE_BACK)
		_status_back=PanelContainer.new();_status_layer.add_child(_status_back);_status_back.mouse_filter=Control.MOUSE_FILTER_IGNORE
		var sty:=StyleBoxFlat.new();sty.bg_color=Color(.038,.055,.073,.93);sty.set_corner_radius_all(7)
		sty.content_margin_left=12.;sty.content_margin_right=12.;sty.content_margin_top=5.;sty.content_margin_bottom=5.
		sty.border_width_left=3;sty.border_color=Color(.25,.78,.70);_status_back.add_theme_stylebox_override("panel",sty)
		_status_back.position=Vector2(12,12);_status_label=Label.new();_status_label.add_theme_font_size_override("font_size",14)
		_status_back.add_child(_status_label)
	_status_layer.visible=true
	var ru:=TranslationServer.get_locale().begins_with("ru")
	var s:=get_status();var backend:String=s.get("backend","raster");var why:String=s.get("reason","")
	var b:=""
	if s.get("camera_color_composed",false):
		b=("Зеркала" if ru else "Mirrors") if global_scope==2 else (("RT-тени и отражения" if ru else "Scene RT shadows and reflections") if global_scope==3 else ("Трассировка путей" if ru else "Scene path tracing"))
		b+="  ·  "+("CAGE GPU Compute" if "compute" in backend else "Vulkan RT");b+=(" (программный)" if ru else " (software)") if backend.begins_with("software") else ""
		var dim:Vector2i=s.get("trace_size",Vector2i.ZERO)
		b+="  ·  %d×%d"%[dim.x,dim.y]
	else:
		b=("Растр + отражения проб" if ru else "Raster + probe reflections") if backend=="raster_probe_reflections" else ("Растр" if ru else "Raster")
		match why:
			"physical_gpu_not_reported":b+=("  ·  программный/неопознанный адаптер" if ru else "  ·  software or unrecognized adapter")
			"no_vulkan_rt_pipeline":b+=("  ·  драйвер не предоставляет Vulkan RT" if ru else "  ·  driver has no Vulkan RT")
			"forward_plus_required":b+=("  ·  нужен Forward+" if ru else "  ·  requires Forward+")
			"no_geometry_selected","no_supported_triangles":b+=("  ·  нет подходящих поверхностей" if ru else "  ·  no supported surfaces")
			"waiting_for_camera":b+=("  ·  добавь Camera3D" if ru else "  ·  add a Camera3D")
			"disabled":b+=("  ·  трассировка выключена" if ru else "  ·  tracing switched off")
			"one_path_view_per_camera":b+=("  ·  камера занята локальной трассировкой" if ru else "  ·  a local path pass owns the camera")
			_:b+=("  ·  "+why) if not why.is_empty() else ""
	var kept:int=s.get("skipped_surfaces",0)+s.get("skipped_instances",0)
	if kept>0:b+=("  ·  растр: %d" if ru else "  ·  raster fallback: %d")%kept
	_status_label.text=b

func _process(_delta:float)->void:
	_update_badge(_delta)
	var requested:bool=mode==2 or (mode==0 and ProjectSettings.get_setting("rendering/cage/path_view/enabled",false))
	if not requested or (not global_scope and not CageGraphicsSettings.is_local_tracing_allowed(self)):
		_clear_fallback()
		if _effect or is_instance_valid(_pending_camera):_detach()
		_reason="disabled";return
	var camera:=get_viewport().get_camera_3d()
	if not camera:
		if _effect or is_instance_valid(_pending_camera):_detach()
		_reason="waiting_for_camera";return
	if (_effect and _camera!=camera) or (is_instance_valid(_pending_camera) and _pending_camera!=camera):_detach()
	if global_scope:_start_tracking()
	var rd:=RenderingServer.get_rendering_device()
	if not rd or RenderingServer.get_current_rendering_method()!="forward_plus":
		if _effect:_detach()
		_probe_fallback(camera,_delta);_reason="forward_plus_required";return
	var driver:=RenderingServer.get_current_rendering_driver_name()
	if driver not in ["vulkan","metal","d3d12"]:
		if _effect:_detach()
		_probe_fallback(camera,_delta);_reason="unsupported_rendering_driver";return
	var adapter:=RenderingServer.get_video_adapter_type()
	var soft:=adapter==RenderingDevice.DEVICE_TYPE_CPU
	var gpu:=adapter in [RenderingDevice.DEVICE_TYPE_DISCRETE_GPU,RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU]
	if not gpu and not (soft and "--allow-software-lab" in OS.get_cmdline_user_args()):
		_probe_fallback(camera,_delta);_reason="physical_gpu_not_reported";return
	var prefer_vulkan_rt:=driver=="vulkan" and rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) and rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS)
	if "--cage-force-compute-rt" in OS.get_cmdline_user_args():prefer_vulkan_rt=false
	if auto_use_probes and global_scope==2:
		if _effect:_detach()
		_probe_fallback(camera,_delta);_reason="auto_frame_budget";return
	if auto_use_probes:_probe_fallback(camera,_delta)
	elif not _fallback.is_empty():_clear_fallback()
	if not _effect:
		var owner_id:int=camera.get_meta("_cage_path_controller",0)
		if owner_id!=0 and owner_id!=get_instance_id() and is_instance_id_valid(owner_id):
			_reason="one_path_view_per_camera";return
		var pending:int=camera.get_meta("_cage_requested_path",0)
		if pending!=0 and pending!=get_instance_id() and is_instance_id_valid(pending):
			_reason="one_path_view_per_camera";return
		_pending_camera=camera
		camera.set_meta("_cage_requested_path",get_instance_id())
		if camera.has_meta("_cage_native_planar_receiver"):
			_reason="switching_from_hybrid_plane";return
		_camera=camera
		_prior=_camera.compositor
		_composite=Compositor.new()
		var fx:Array[CompositorEffect]=[]
		if _prior:
			fx.assign(_prior.compositor_effects)
		else:
			for n in get_tree().get_nodes_in_group("cage_path_environment"):
				if n is WorldEnvironment and n.get_viewport().find_world_3d()==camera.get_world_3d() and n.compositor:
					fx.assign(n.compositor.compositor_effects);break
			if fx.is_empty():
				for n in get_tree().root.find_children("*","WorldEnvironment",true,false):
					if n is WorldEnvironment and n.get_viewport().find_world_3d()==camera.get_world_3d() and n.compositor:
						fx.assign(n.compositor.compositor_effects);break
		_effect=Effect.new();fx.append(_effect);_composite.compositor_effects=fx;_camera.compositor=_composite
		_camera.set_meta("_cage_path_controller",get_instance_id())
	var started:=Time.get_ticks_usec() if _profiling else 0
	if _profiling:_coverage.begin(_change_epoch)
	var selected:Array=[]
	var sig:Array=[_change_epoch,global_scope,false]
	if _v2:
		_builder.extended=_extended
		sig.append_array([camera.get_instance_id(),camera.get_world_3d().get_instance_id(),camera.cull_mask])
		if _unobserved:
			_builder.clear_geometry()
			_image_cache.clear()
			sig.append(Engine.get_process_frames())
			_unobserved=false
	_seen=0;_mirrors=0;_skipped_instances=0;_water_count=0;_material_water_count=0
	var water:=PackedFloat32Array()
	var scene_meshes:Array=_objects(_meshes) if global_scope else get_tree().get_nodes_in_group("cage_path_geometry")
	if global_scope and (_profiling or _v2):scene_meshes.append_array(_objects(_multimeshes))
	for n in scene_meshes:
		if _profiling:_coverage.visit(n,camera,get_tree().current_scene if global_scope==3 else null,_v2)
		var multi:=n is MultiMeshInstance3D
		if not (n is MeshInstance3D or (_v2 and multi)):continue
		if not n.is_visible_in_tree() or n.get_world_3d()!=camera.get_world_3d() or not (n.layers&camera.cull_mask):continue
		if multi and (not n.multimesh or n.multimesh.transform_format!=MultiMesh.TRANSFORM_3D or Coverage.count(n)==0):continue
		var mesh:Mesh=SnapshotV2.mesh_of(n) if multi else n.mesh
		if not mesh:continue
		if global_scope==3 and get_tree().current_scene and n!=get_tree().current_scene and not get_tree().current_scene.is_ancestor_of(n):continue
		_seen+=1
		if n.is_class("CageWaterSurface3D") and not n.supports_analytic_trace():
			if _profiling:_coverage.reject(n,"water_material")
			_material_water_count+=1
			_skipped_instances+=1
			continue
		if _is_mirror(n):_mirrors+=1
		if n.is_class("CageWaterSurface3D"):
			if _water_count>=4 or absf(n.global_transform.basis.determinant())<.0000001:
				if _profiling:_coverage.reject(n,"water_limit" if _water_count>=4 else "singular")
				_skipped_instances+=1;continue
			if _profiling:_coverage.scan.analytic_water+=1
			var wtx:Transform3D=n.global_transform.affine_inverse()
			var bs:Basis=wtx.basis
			for r in 3:
				water.append_array(PackedFloat32Array([bs.x[r],bs.y[r],bs.z[r],wtx.origin[r]]))
			var sz:Vector2=n.get_active_surface_size();var tint:Color=n.get_water_color().srgb_to_linear()
			water.append_array(PackedFloat32Array([sz.x*.5,sz.y*.5,n.get_wave_amplitude(),n.get_wave_length(),tint.r,tint.g,tint.b,n.get_wave_time(),n.get_reflection_strength(),0,0,0]))
			_water_count+=1;continue
		if selected.size()>=(16384 if _extended else (2048 if _v2 else 256)):
			if _profiling:_coverage.reject(n,"node_limit")
			if global_scope:_skipped_instances+=Coverage.count(n);continue
			_effect.commit({"on":false});_reason="geometry_limit";return
		var sign_start:=Time.get_ticks_usec() if _profiling else 0
		selected.append(n)
		_observe(mesh)
		if _extended and not multi:_builder.pose_signature(self,n,sig)
		# A placement edit cannot affect an unsupported shader-only node.
		# Keep visibility, counts, resources and adapter transitions in the key.
		var needs_transform:=not _extended
		if multi:
			var mm:MultiMesh=n.multimesh
			sig.append_array([mm.get_instance_id(),mm.instance_count,mm.visible_instance_count])
		sig.append_array([n.get_instance_id(),mesh.get_rid(),not multi and n.skin!=null,n.material_overlay!=null,n.transparency,n.layers,n.cast_shadow,_is_mirror(n)])
		for j in mesh.get_surface_count():
			var m:Material=SnapshotV2.material_of(n,j) if multi else n.get_active_material(j)
			_observe(m)
			if m is BaseMaterial3D:_observe(m.albedo_texture)
			if _v2 and m is ShaderMaterial:
				_builder.signature(self,m,sig)
				m=_builder.effective(m)
				_observe(m)
				if m is BaseMaterial3D:_observe(m.albedo_texture)
			if _extended and (not m is ShaderMaterial or _builder.adapter(m)!=""):needs_transform=true
			if _v2 and m is BaseMaterial3D:sig.append_array([m.alpha_scissor_threshold,m.texture_filter,m.uv1_triplanar,m.metallic_texture,m.roughness_texture])
			sig.append(m.get_instance_id() if m else 0)
			if m is BaseMaterial3D:sig.append_array([m.albedo_color,m.vertex_color_use_as_albedo,m.vertex_color_is_srgb,m.transparency,m.albedo_texture,m.next_pass,m.metallic,m.roughness,m.metallic_specular,m.diffuse_mode,m.specular_mode,m.uv1_scale,m.uv1_offset,m.texture_repeat,m.emission_enabled,m.emission_operator,m.emission,m.emission_energy_multiplier,m.emission_intensity,m.emission_texture,m.normal_enabled])
		if needs_transform:
			sig.append(n.global_transform)
			if multi:sig.append(n.multimesh.get_instance_data_revision())
		if _profiling:_coverage.cpu.signature+=Time.get_ticks_usec()-sign_start
	if _profiling:_coverage.cpu.traversal=Time.get_ticks_usec()-started-_coverage.cpu.signature
	_reason=""
	# The placeholder acceleration geometry belongs only to a scene with visible water.
	sig[2]=_water_count>0
	var stamp:=Time.get_ticks_usec() if _profiling else 0
	var rebuild:=sig!=_sig
	if _profiling:_coverage.cpu.signature+=Time.get_ticks_usec()-stamp
	if rebuild:
		if _profiling:stamp=Time.get_ticks_usec()
		_sig=sig
		if _v2:
			_packet=_builder.capture(self,selected,camera)
			_vertices=PackedFloat32Array()
		else:_snapshot(selected)
		_generation+=1
		if _profiling:_coverage.cpu.snapshot=Time.get_ticks_usec()-stamp
	var has_packet:bool=_v2 and not _packet.transforms.is_empty()
	if _v2:_skipped_instances+=_packet.stats.skipped
	if not has_packet and _vertices.is_empty() and _water_count>0:
		# A water-only scene still needs a nonempty native Vulkan TLAS for reflected rays.
		_vertices=PackedFloat32Array([1e7,1e7,1e7,1e7+2,1e7,1e7,1e7,1e7+2,1e7]);_colors=PackedFloat32Array([0,0,0,0]);_normals.resize(32);_normals[30]=1.;_normals[3]=1.;_generation+=1
	if not has_packet and _vertices.is_empty():
		_reason="geometry_limit" if _overflow else ("no_geometry_selected" if selected.is_empty() else "no_supported_triangles")
		_effect.commit({"on":false});return
	var sky:=Color(.42,.62,.92);var ground:=Color(.13,.13,.15);var ambient:=Color(0,0,0)
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
	var exposure:float=get_parent()._trace_exposure(camera)
	var env:Environment=camera.environment if camera.environment else camera.get_world_3d().environment
	if env:
		if env.background_mode==Environment.BG_COLOR:
			var bg:=env.background_color.srgb_to_linear()*env.background_energy_multiplier*(env.background_intensity if physical else 1.0)*exposure
			sky=bg;ground=bg
		# Match Forward+ authoring: flat ambient colors are already scene-referred;
		# camera exposure normalizes physical sources and emission, not this fill.
		if env.ambient_light_source==Environment.AMBIENT_SOURCE_COLOR:
			ambient=env.ambient_light_color.srgb_to_linear()*env.ambient_light_energy
		elif env.ambient_light_source==Environment.AMBIENT_SOURCE_BG and env.background_mode==Environment.BG_COLOR:
			ambient=env.background_color.srgb_to_linear()*env.background_energy_multiplier
	var sun:=Vector3.UP;var sc:=Color.WHITE;var power:=0.;var locals:=PackedFloat32Array()
	var candidates:Array[Dictionary]=[]
	var sun_params:=PackedFloat32Array([0.,0.,0.,0.])
	var raster_shadow_end:float=0.
	var picked_sun:=false
	var scene_lights:Array=_objects(_lights) if global_scope else get_tree().get_nodes_in_group("cage_path_sun")
	for l in scene_lights:
		if not l is Light3D or l.get_world_3d()!=camera.get_world_3d() or not l.is_visible_in_tree() or absf(l.light_energy)<.00001:continue
		if global_scope==3 and get_tree().current_scene and l!=get_tree().current_scene and not get_tree().current_scene.is_ancestor_of(l):continue
		var srgb:Color=l.light_color
		var linear:=srgb.srgb_to_linear() * (l.get_correlated_color() as Color if physical else Color.WHITE)
		var strength:float=l.light_energy * (-1.0 if l.light_negative else 1.0) * exposure
		var shadow:float=l.shadow_opacity if l.shadow_enabled else 0.
		var receivers:=int(l.light_cull_mask)&0xfffff
		var casters:=int(l.shadow_caster_mask)&0xfffff
		if l is DirectionalLight3D and not picked_sun:
			if l.sky_mode==DirectionalLight3D.SKY_MODE_SKY_ONLY:continue
			raster_shadow_end=l.directional_shadow_max_distance
			picked_sun=true;sun=l.global_transform.basis.z.normalized();sc=linear
			power=strength*(l.light_intensity_lux/PI if physical else 1.0)
			sun_params=PackedFloat32Array([shadow,receivers,casters,l.light_specular])
		elif l is OmniLight3D or l is SpotLight3D:
			var lp:Vector3=l.global_position
			var intensity:float=(l.light_intensity_lumens/(PI*PI*(4.0 if l is OmniLight3D else 1.0))) if physical else 1.0
			var lc:=linear*(strength*intensity)
			var radius:float=l.omni_range if l is OmniLight3D else l.spot_range
			var id:int=l.get_instance_id()
			var distance2:=_light_distance_to_geometry(id,lp,radius,receivers)
			if distance2>=radius*radius:continue
			var att:float=l.omni_attenuation if l is OmniLight3D else l.spot_attenuation
			var normalized_distance2:=distance2/(radius*radius)
			var fade:=1.-normalized_distance2*normalized_distance2
			var rank:=absf(lc.get_luminance())*fade*fade*pow(maxf(distance2,1.),-.5*att)
			var dir:Vector3=-l.global_transform.basis.z.normalized()
			var cone:float=cos(deg_to_rad(l.spot_angle)) if l is SpotLight3D else -2.
			var cone_exp:float=1./maxf(.0001,l.spot_angle_attenuation) if l is SpotLight3D else 1.
			candidates.append({"rank":rank,"id":id,"data":PackedFloat32Array([lp.x,lp.y,lp.z,radius,lc.r,lc.g,lc.b,att,dir.x,dir.y,dir.z,cone,
				cone_exp,shadow,receivers,casters,l.light_specular*2.0,l.distance_fade_begin,l.distance_fade_shadow,l.distance_fade_length if l.distance_fade_enabled else 0.])})
	candidates.sort_custom(func(a:Dictionary,b:Dictionary)->bool: return a.rank>b.rank if a.rank!=b.rank else a.id<b.id)
	for i in mini(LOCAL_LIGHT_LIMIT,candidates.size()):locals.append_array(candidates[i].data)
	if _spatial:
		var source:=PackedFloat32Array()
		var items:Array=[]
		if has_packet and candidates.size()>LOCAL_LIGHT_LIMIT:
			for i in mini(SPATIAL_LIGHT_LIMIT,candidates.size()):
				var light:=candidates[i]
				source.append_array(light.data)
				items.append({"position":Vector3(light.data[0],light.data[1],light.data[2]),"id":light.id,"data":light.data})
		if source!=_light_source:
			_light_source=source
			_light_table=_pack_lights(items) if not items.is_empty() else PackedFloat32Array()
			_light_version+=1
			_generation+=1
	_light_count=candidates.size()
	var history:Array=[]
	if has_packet and _stable:
		var st:Dictionary=_packet.stats
		# A no-op resource notification is not a camera cut. Remain
		# conservative on any real occluder, texture, pose or light change.
		history=[_packet.world,_packet.camera,st.geometry,st.attributes,st.bindings,st.transform,st.atlas,_light_version]
	if _profiling:stamp=Time.get_ticks_usec()
	_effect.commit({"on":true,"packet":_packet if has_packet else {},"prefer_vulkan_rt":prefer_vulkan_rt,"mirrors_only":global_scope==2,"scene_rt":global_scope==3,"mirror_on":surface_reflections and not auto_use_probes,"gen":_generation,"vertices":_vertices,"colors":_colors,"normals":_normals,"texels":_texels,"local_lights":locals,"water":water,"sun":sun,"sun_color":sc,"sun_energy":power,"sun_params":sun_params,"raster_shadow_end":raster_shadow_end,"raster_primary":global_scope==1 or global_scope==3,"emission_exposure":exposure,"sky":sky,"ground":ground,"ambient":ambient,"max_side":max_side,"quality":quality,"far_z":camera.far,"software":soft,"special_geometry":_special_geometry,
		"light_table":_light_table,"light_version":_light_version,"history_versions":history,
		"edge_aa":ProjectSettings.get_setting("rendering/cage/studio/trace_edge_aa",true)})
	if _profiling:
		_coverage.cpu.publish=Time.get_ticks_usec()-stamp
		_coverage.cpu.total=Time.get_ticks_usec()-started

# Restrict the secondary-light budget to lamps whose range and cull mask
# intersect actual captured geometry. Distant lamps must not steal a slot
# from a reflected hit. Cache stationary light bounds between scene snapshots.
func _light_distance_to_geometry(id:int,pos:Vector3,radius:float,layers:int)->float:
	var limit:=radius*radius
	if _lighting_bounds.is_empty() or pos.distance_squared_to(pos.clamp(_lighting_all_bounds.position,_lighting_all_bounds.end))>=limit:return limit
	var key:=[pos,radius,layers]
	var previous:Dictionary=_light_distances.get(id,{})
	if previous.get("key")==key:return previous.distance2
	var best:=limit
	for i in _lighting_bounds.size():
		if (_lighting_layers[i]&layers)==0:continue
		var b:=_lighting_bounds[i]
		best=minf(best,pos.distance_squared_to(pos.clamp(b.position,b.end)))
		if best<=0.:break
	_light_distances[id]={"key":key,"distance2":best}
	return best

# Bounded atlas: never read a runtime ViewportTexture or GPU-only procedural texture;
# standard imported albedo images and ImageTexture are cached, 16 pages or up to 128 pages (8 MiB) in extended mode.
func _atlas_index(t:Texture2D)->int:
	if not t:return -1
	var id:=t.get_instance_id()
	if _tex_ids.has(id):return _tex_ids[id]
	if _tex_ids.size()>=(128 if _extended else 16) or (not t is CompressedTexture2D and not t is ImageTexture):return -2
	if not _image_cache.has(id):
		var im:=t.get_image()
		if not im or im.is_empty():return -2
		if im.is_compressed() and im.decompress()!=OK:return -2
		im.clear_mipmaps();im.convert(Image.FORMAT_RGBA8);im.resize(128,128,Image.INTERPOLATE_BILINEAR)
		if _image_cache.size()>=(128 if _extended else 32):_image_cache.clear()
		_image_cache[id]=im.get_data()
	var index:=_tex_ids.size();_tex_ids[id]=index;_texels.append_array(_image_cache[id]);return index

func _skip(reason:String,count:int=1)->void:
	_skipped+=count
	if _profiling:_coverage.skip(reason,count)

func _snapshot(selected:Array)->void:
	if _profiling:_coverage.reset_snapshot()
	_vertices=PackedFloat32Array();_colors=PackedFloat32Array();_normals=PackedFloat32Array();_skipped=0;_overflow=false;_texels=PackedByteArray();_tex_ids.clear();_special_geometry=0
	_lighting_bounds.clear();_lighting_layers.clear();_light_distances.clear()
	var surface_tag:=0
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
	for n:MeshInstance3D in selected:
		var mesh:=n.mesh
		var before_vertex_count:=_vertices.size()
		if n.skin or n.material_overlay or n.transparency!=0 or (mesh is ArrayMesh and mesh.get_blend_shape_count()>0):
			var reject:="skin" if n.skin else ("overlay" if n.material_overlay else ("transparency" if n.transparency!=0 else "blend_shapes"))
			if _profiling:
				for j in mesh.get_surface_count():_coverage.surface(mesh,j)
				_coverage._add(_coverage.snapshot.instance_rejections,reject)
			_skip(reject,mesh.get_surface_count());continue
		for s in mesh.get_surface_count():
			if _profiling:_coverage.surface(mesh,s)
			var mat:Material=n.get_active_material(s)
			if mat and (not mat is BaseMaterial3D or mat.normal_enabled or mat.emission_texture or mat.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED or mat.next_pass):
				_skip("shader" if not mat is BaseMaterial3D else ("normal_map" if mat.normal_enabled else ("emission_texture" if mat.emission_texture else ("transparent" if mat.transparency else "next_pass"))));continue
			if mesh is ArrayMesh and mesh.surface_get_primitive_type(s)!=Mesh.PRIMITIVE_TRIANGLES:
				_skip("primitive");continue
			if not (mesh is ArrayMesh or mesh is PrimitiveMesh):
				_skip("mesh_type");continue
			var a:=mesh.surface_get_arrays(s)
			if a.size()!=Mesh.ARRAY_MAX:_skip("invalid_arrays");continue
			var vv:PackedVector3Array=a[Mesh.ARRAY_VERTEX] if a[Mesh.ARRAY_VERTEX]!=null else PackedVector3Array()
			var ii:PackedInt32Array=a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
			var count:=vv.size() if ii.is_empty() else ii.size()
			if global_scope and int(_vertices.size()/3.0)+count>393216:
				_skip("triangle_limit");continue
			if count%3!=0 or (not global_scope and int(_vertices.size()/3.0)+count>98304):
				_vertices.clear();_colors.clear();_normals.clear();_skip("invalid_count" if count%3!=0 else "triangle_limit");_overflow=true;return
			var idx:=_atlas_index(mat.albedo_texture) if mat else -1
			if idx < -1:_skip("atlas_limit" if _tex_ids.size()>=16 else "texture");continue
			var uv:PackedVector2Array=a[Mesh.ARRAY_TEX_UV] if a[Mesh.ARRAY_TEX_UV]!=null else PackedVector2Array()
			if idx>=0 and uv.size()!=vv.size():_skip("uv");continue
			var uv_scale:=Vector2(mat.uv1_scale.x,mat.uv1_scale.y) if mat else Vector2.ONE
			var uv_off:=Vector2(mat.uv1_offset.x,mat.uv1_offset.y) if mat else Vector2.ZERO
			var emit:Color=Color.BLACK
			# BaseMaterial3D multiplies its emission by texture_emission,
			# NOT by ALBEDO. Unbound texture_emission defaults to black.
			# Textured emitters are still raster-only (see filter above).
			if mat and mat.emission_enabled and mat.emission_operator==BaseMaterial3D.EMISSION_OP_ADD:
				emit=mat.emission.srgb_to_linear()*mat.emission_energy_multiplier*(mat.emission_intensity if physical else 1.0)
			var alb:Color=mat.albedo_color.srgb_to_linear() if mat else Color(.36,.36,.36)
			var mir:bool=_is_mirror(n) or (not global_scope and mat is BaseMaterial3D and mat.metallic>=.90 and mat.roughness<=.15)
			var vn:PackedVector3Array=a[Mesh.ARRAY_NORMAL] if a[Mesh.ARRAY_NORMAL]!=null else PackedVector3Array()
			if absf(n.global_transform.basis.determinant())<.00000001:_skip("singular");continue
			var start_face:=_vertices.size()
			surface_tag+=1
			var shadow_mode:=int(n.cast_shadow)
			var layers:=int(n.layers)&0xfffff
			if shadow_mode==0 or layers!=1:_special_geometry|=1
			if shadow_mode==3:_special_geometry|=2
			var style:float=(int(mat.diffuse_mode)&3)|((int(mat.specular_mode)&3)<<2) if mat else 0.
			var paint:=PackedColorArray()
			if mat and mat.vertex_color_use_as_albedo and a[Mesh.ARRAY_COLOR]!=null:
				paint=a[Mesh.ARRAY_COLOR]
			var painted:=not paint.is_empty() and paint.size()==vv.size()
			if painted:
				style+=16.0
				if mat.vertex_color_is_srgb:style+=32.0
			var spec:float=mat.metallic_specular if mat else .5
			var normal_xform:=n.global_transform.basis.inverse().transposed()
			for face in range(0,count,3):
				var i0:=face if ii.is_empty() else ii[face];var i1:=face+1 if ii.is_empty() else ii[face+1];var i2:=face+2 if ii.is_empty() else ii[face+2]
				if mini(i0,mini(i1,i2))<0 or maxi(i0,maxi(i1,i2))>=vv.size():continue
				var x:=n.global_transform*vv[i0];var y:=n.global_transform*vv[i1];var z:=n.global_transform*vv[i2]
				var normal:Vector3=(y-x).cross(z-x).normalized()
				if not x.is_finite() or not y.is_finite() or not z.is_finite() or normal.is_zero_approx():continue
				_vertices.append_array(PackedFloat32Array([x.x,x.y,x.z,y.x,y.y,y.z,z.x,z.y,z.z]))
				_colors.append_array(PackedFloat32Array([alb.r,alb.g,alb.b,1.0 if mir else 0.0]))
				_normals.append_array(PackedFloat32Array([normal.x,normal.y,normal.z,layers]))
				var corner:=0
				for vi in [i0,i1,i2]:
					var per:Vector3=(normal_xform*vn[vi]).normalized() if vn.size()==vv.size() else normal
					if not per.is_finite() or per.is_zero_approx():per=normal
					_normals.append_array(PackedFloat32Array([per.x,per.y,per.z,float(shadow_mode) if corner==0 else (spec if corner==1 else style)]))
					corner+=1

				var u0:Vector2=uv[i0]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				var u1:Vector2=uv[i1]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				var u2:Vector2=uv[i2]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				# Keep the existing 8 vec4 layout. Opaque COLOR is RGB8, so
				# each corner is exactly representable in 24 float mantissa bits.
				# Frame[5].w retains the repeat bit as its sign; offset the
				# first color by 1 so black/repeat and black/clamp differ.
				var repeat_code:=1 if not mat or mat.texture_repeat else 0
				var tint1:=0
				var tint2:=0
				if painted:
					repeat_code=(1+((paint[i0].to_rgba32()>>8)&0xffffff))*(1 if repeat_code else -1)
					tint1=(paint[i1].to_rgba32()>>8)&0xffffff
					tint2=(paint[i2].to_rgba32()>>8)&0xffffff
				_normals.append_array(PackedFloat32Array([u0.x,u0.y,u1.x,u1.y,u2.x,u2.y,idx,repeat_code,emit.r,emit.g,emit.b,tint1,mat.roughness if mat else 1.,mat.metallic if mat else 0.,surface_tag,tint2]))
			if _profiling:
				var valid:=int((_vertices.size()-start_face)/9.0)
				_coverage.snapshot.invalid_triangles+=int(count/3.0)-valid
				if valid>0:_coverage.accepted(valid)
				else:_skip("empty_surface")
		if _profiling:
			if _vertices.size()>before_vertex_count:_coverage.snapshot.accepted_instances+=1
			else:_coverage._add(_coverage.snapshot.instance_rejections,"no_accepted_surface")
		if _vertices.size()>before_vertex_count and int(n.cast_shadow)!=3:
			var bounds:=n.global_transform*n.get_aabb()
			_lighting_all_bounds=bounds if _lighting_bounds.is_empty() else _lighting_all_bounds.merge(bounds)
			_lighting_bounds.append(bounds)
			_lighting_layers.append(int(n.layers)&0xfffff)

# Called on a detached, short-lived controller. The offline job keeps only values.
func capture_final(root:Node,camera:Camera3D,options:Dictionary)->Dictionary:
	_v2=true
	_extended=true
	_profiling=false
	_coverage=null
	_builder=SnapshotV2.new()
	_builder.extended=true
	_builder.offline=true
	global_scope=3
	var selected:Array=[]
	var lights:=PackedFloat32Array()
	var nodes:Array=[root]
	var world:=camera.get_world_3d()
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
	var ignored_lights:=0
	while not nodes.is_empty():
		var node:Node=nodes.pop_back()
		for child in node.get_children():nodes.push_back(child)
		if not node is Node3D or not node.is_visible_in_tree() or node.get_world_3d()!=world:continue
		if node is Light3D:
			var l:Light3D=node
			if l.light_negative:
				ignored_lights+=1
				continue
			var pos:=l.global_position
			var dir:=-l.global_transform.basis.z.normalized()
			var radius:=-1.
			var att:=0.
			var cone:=-2.
			var exponent:=1.
			var energy:=l.light_energy
			if l is DirectionalLight3D:
				if l.sky_mode==DirectionalLight3D.SKY_MODE_SKY_ONLY:continue
				att=deg_to_rad(l.light_angular_distance*.5)
				if physical:energy*=l.light_intensity_lux/PI
			elif l is OmniLight3D or l is SpotLight3D:
				if physical:energy*=l.light_intensity_lumens/(PI*PI*(4. if l is OmniLight3D else 1.))
				radius=l.omni_range if l is OmniLight3D else l.spot_range
				att=l.omni_attenuation if l is OmniLight3D else l.spot_attenuation
				if l is SpotLight3D:
					cone=cos(deg_to_rad(l.spot_angle))
					exponent=1./maxf(.0001,l.spot_angle_attenuation)
			else:
				ignored_lights+=1
				continue
			var c:=l.light_color.srgb_to_linear()*energy
			if physical:c*=l.get_correlated_color()
			lights.append_array(PackedFloat32Array([pos.x,pos.y,pos.z,radius,c.r,c.g,c.b,att,dir.x,dir.y,dir.z,cone,exponent,
				l.shadow_opacity if l.shadow_enabled else 0.,l.light_cull_mask&0xfffff,l.shadow_caster_mask&0xfffff]))
		elif node is MeshInstance3D or node is MultiMeshInstance3D:
			if not (node.layers&camera.cull_mask):continue
			if node is MeshInstance3D:
				if not node.mesh:continue
				_builder.pose_signature(self,node,[])
			elif not node.multimesh or not node.multimesh.mesh or node.multimesh.transform_format!=MultiMesh.TRANSFORM_3D or not Coverage.count(node):continue
			selected.append(node)
	var packet:Dictionary=_builder.capture(self,selected,camera)
	var sky:=Color(.42,.62,.92)
	var ground:=Color(.13,.13,.15)
	var env:=camera.environment if camera.environment else world.environment
	if env and env.background_mode==Environment.BG_COLOR:
		sky=env.background_color.srgb_to_linear()*env.background_energy_multiplier*(env.background_intensity if physical else 1.)
		ground=sky
	var pano:=PackedFloat32Array()
	var rotation:=Basis.IDENTITY
	var fill:=Color.BLACK
	var fog:=Color.BLACK
	var density:=0.
	if env:
		if env.background_mode==Environment.BG_SKY and env.sky and not options.has("sky") and not options.has("ground") and RenderingServer.get_rendering_device():
			var image:=RenderingServer.environment_bake_panorama(env.get_rid(),false,Vector2i(512,256))
			if image and not image.is_empty() and image.get_size()==Vector2i(512,256):
				image.convert(Image.FORMAT_RGBF)
				pano=image.get_data().to_float32_array()
				rotation=Basis.from_euler(env.sky_rotation).inverse()
		if env.ambient_light_source==Environment.AMBIENT_SOURCE_COLOR and not options.has("sky"):
			fill=env.ambient_light_color.srgb_to_linear()*env.ambient_light_energy
		if env.fog_enabled and env.fog_mode==Environment.FOG_MODE_EXPONENTIAL and options.get("fog",true):
			fog=env.fog_light_color.srgb_to_linear()*env.fog_light_energy
			density=env.fog_density
	packet.stats.baked_sky=not pano.is_empty()
	packet.stats.fog_density=density
	packet.stats.ignored_lights=ignored_lights
	packet.stats.approximate_sky=pano.is_empty() and not options.has("sky") and (not env or env.background_mode!=Environment.BG_COLOR)
	packet.stats.lights=lights.size()>>4
	# Keep the checkpoint key independent of ObjectIDs and frame counters.
	var points:Array=[]
	for proto in packet.prototypes:points.append(proto.positions)
	var d:={"panorama":pano,"rotation":rotation,"ambient":fill,"fog":fog,"density":density,"waves":_builder.waves,"points":points,"rows":packet.rows,"transforms":packet.transforms,"attributes":packet.attributes,"texels":_texels,
		"lights":lights,"sky":options.get("sky",sky),"ground":options.get("ground",ground),
		"camera":camera.get_camera_transform(),"fov":camera.fov,"near":camera.near,"far":camera.far,
		"aspect":camera.keep_aspect,"projection":camera.projection,"size":camera.size}
	var ctx:=HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for value in d.values():ctx.update(var_to_bytes(value))
	for field in ["width","height","seed","samples","depth","noise","aperture","focus"]:
		ctx.update(var_to_bytes(options.get(field)))
	d["digest"]=ctx.finish()
	d["stats"]=packet.stats
	return d
