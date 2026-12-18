extends RefCounted
## Local-space triangle streams shared by all bindings of one mesh surface.
## Published packets contain values only. No scene object is read on the render thread.
const MAX_BINDINGS:=131072
var extended:=false
var offline:=false
var waves:Dictionary={}
var _poses:Dictionary={}
var _source_arrays:Dictionary={}
var _pose_keys:Dictionary={}

# An author may supply a static PBR representation for a custom shader.
# This is always counted as an approximation, never an exact shader match.
func effective(m:Material)->Material:
	if extended and m is ShaderMaterial and not m.next_pass and m.has_meta("cage_rt_material"):
		var proxy=m.get_meta("cage_rt_material")
		if proxy is BaseMaterial3D:return proxy
	return m

func pose_signature(owner,n:MeshInstance3D,sig:Array)->void:
	var ref:=n.get_skin_reference()
	var count:=n.get_blend_shape_count()
	if not ref and not count:return
	var key:Array=[n.mesh,ref]
	if ref:
		owner._observe(ref.get_skin())
		var rig:=n.get_node_or_null(n.skeleton) as Skeleton3D
		if rig:
			key.append(rig.get_version())
			for i in rig.get_bone_count():key.append(rig.get_bone_global_pose(i))
	for i in count:key.append(n.get_blend_shape_value(i))
	_pose_keys[n.get_instance_id()]=key
	sig.append(key)

func pose_data(n:MeshInstance3D)->Dictionary:
	var id:=n.get_instance_id()
	var key:Array=_pose_keys.get(id,[])
	if key.is_empty() or not n.mesh is ArrayMesh:return {}
	if _poses.has(id) and _poses[id].key==key:return _poses[id]
	var mesh:Mesh=n.mesh
	if n.get_blend_shape_count():
		mesh=n.bake_mesh_from_current_blend_shape_mix()
		if not mesh or mesh.get_surface_count()!=n.mesh.get_surface_count():return {}
	var palette:Array=[]
	var ref:=n.get_skin_reference()
	if ref:
		var skin:=ref.get_skin()
		var rig:=n.get_node_or_null(n.skeleton) as Skeleton3D
		if not rig or not skin or not skin.get_bind_count():return {}
		for i in skin.get_bind_count():
			var name:=skin.get_bind_name(i)
			var b:=rig.find_bone(name) if not name.is_empty() else skin.get_bind_bone(i)
			if b<0 or b>=rig.get_bone_count():return {}
			palette.append(rig.get_bone_global_pose(b)*skin.get_bind_pose(i))
	invalidate_stream(id)
	_poses[id]={"key":key,"mesh":mesh,"palette":palette}
	return _poses[id]

const TAG_LIMIT:=1000000
var _cache:Dictionary={}
var _previous:Dictionary={}
var _next_tag:=1
var _serial:=0
var _previous_keys:Array=[]
var _previous_attrs:=PackedFloat32Array()
var _binding_version:=0
var _attribute_version:=0
var _attributes_changed:=false
var _geometry_version:=0
var _transform_version:=0
var _last_rows:=PackedFloat32Array()
var _last_transforms:Array=[]
var _last_layout:Array=[]
var _last_atlas:=PackedByteArray()
var _atlas_version:=0

# Authored Studio shader revisions only. Names, file paths and user metadata
# are not a shader ABI. An edit changes the digest and invalidates the adapter.
const BOUGHS_V1:="d7c43589f0e2f35a1a0a77fc485b1452233609d3009f9646620f51de17dad780"
const BRUSHED_V1:="85d0534571c4be4e19ce8fcd18ea0df82a56c478fc6d247139b29c341653e0c0"
const BRUSHED_PARAMS:=["base_tint","metal","rough","glow_tint","glow_power","grain","density"]
const MASK_BUDGET:=16*1024*1024
var _linear:=PackedByteArray()
var _pages:Dictionary={}
var _mask_cache:Dictionary={}
var _revisions:Dictionary={}

func adapter(m:ShaderMaterial)->String:
	if not m.shader:return ""
	var id:=m.shader.get_instance_id()
	if not _revisions.has(id):
		var digest:=m.shader.code.sha256_text()
		_revisions[id]="boughs_v1" if digest==BOUGHS_V1 else ("brushed_v1" if digest==BRUSHED_V1 else "")
	return _revisions[id]

func signature(owner,m:ShaderMaterial,sig:Array)->void:
	owner._observe(m.shader)
	var kind:=adapter(m)
	sig.append_array([m.shader,m.next_pass,kind])
	if kind=="boughs_v1":
		var t=m.get_shader_parameter("spray_mask")
		if t is Texture2D:owner._observe(t)
		sig.append_array([t,m.get_shader_parameter("polished")])
	elif kind=="brushed_v1":
		for key in BRUSHED_PARAMS:sig.append(m.get_shader_parameter(key))

static func _brush_ok(m:ShaderMaterial)->bool:
	for k in BRUSHED_PARAMS:
		var v=m.get_shader_parameter(k)
		if k in ["base_tint","glow_tint"]:
			if not v is Color or not Vector4(v.r,v.g,v.b,v.a).is_finite():return false
		else:
			if not (v is float or v is int) or not is_finite(v):return false
			if v<(4 if k=="density" else 0) or v>(240 if k=="density" else (6 if k=="glow_power" else 1)):return false
	return true

# Native-resolution, mip-zero, linear RGBA8. Offsets count uints, start
# at one and are exact in float32 even at the 16 MiB page pool limit.
func _page(t:Texture2D)->int:
	if not (t is ImageTexture or t is CompressedTexture2D):return -1
	var id:=t.get_instance_id()
	if _pages.has(id):return _pages[id]
	var size:=8+4*t.get_width()*t.get_height()
	if _pages.size()>=(128 if extended else 16) or _linear.size()+size>MASK_BUDGET:return -2
	if not _mask_cache.has(id):
		var im:=t.get_image()
		if not im or im.is_empty() or (im.is_compressed() and im.decompress()!=OK):return -1
		im.clear_mipmaps()
		im.convert(Image.FORMAT_RGBA8)
		var data:=im.get_data()
		if data.size()+8!=size:return -1
		_mask_cache[id]=data
	var start:=_linear.size()
	_linear.resize(start+8)
	_linear.encode_u32(start,t.get_width())
	_linear.encode_u32(start+4,t.get_height())
	_linear.append_array(_mask_cache[id])
	_pages[id]=1+int(start/4.0)
	return _pages[id]

func clear_geometry()->void:
	_source_arrays.clear()
	_poses.clear()
	_pose_keys.clear()
	_revisions.clear()
	_mask_cache.clear()
	_cache.clear()

func invalidate(id:int)->void:
	_source_arrays.erase(id)
	for k in _poses.keys():
		var key:Array=_poses[k].key
		if key[0].get_instance_id()==id or (key[1] and key[1].get_skin().get_instance_id()==id):_poses.erase(k)
	invalidate_stream(id)
	_revisions.erase(id)
	_mask_cache.erase(id)

func invalidate_stream(id:int)->void:
	# A mesh change can also mean a new name, material or vertex color.
	# Keep the old stream for comparison. Published dictionaries are immutable.
	if _cache.has(id):
		for surface in _cache[id].keys():
			var entry:Dictionary=_cache[id][surface]
			entry=entry.duplicate()
			entry["dirty"]=true
			_cache[id][surface]=entry

static func mesh_of(n:GeometryInstance3D)->Mesh:
	return n.multimesh.mesh if n is MultiMeshInstance3D else n.mesh

static func material_of(n:GeometryInstance3D,s:int)->Material:
	if n is MeshInstance3D:return n.get_active_material(s)
	return n.material_override if n.material_override else n.multimesh.mesh.surface_get_material(s)

func _prototype(mesh:Mesh,s:int,pose:Dictionary={},instance:int=0)->Dictionary:
	var source:=mesh.get_instance_id()
	var id:=instance if pose else source
	if not _cache.has(id):_cache[id]={}
	var old:Dictionary=_cache[id].get(s,{})
	if old and not old.get("dirty",false):return old
	if extended:
		if not _source_arrays.has(source):_source_arrays[source]={}
		if not _source_arrays[source].has(s):_source_arrays[source][s]=mesh.surface_get_arrays(s)
		var packed:Dictionary=CageGraphicsSettings.pack_trace_surface(_source_arrays[source][s],pose.get("palette",[]))
		if packed.is_empty():return {}
		_serial+=1
		packed.key=_serial
		if old and old.positions==packed.positions:
			packed.key=old.key
			if old.attributes!=packed.attributes:_attributes_changed=true
		_cache[id][s]=packed
		return packed
	var arrays:=mesh.surface_get_arrays(s)
	if arrays.size()!=Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:return {}
	var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	var indices:PackedInt32Array=arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX]!=null else PackedInt32Array()
	var count:=vertices.size() if indices.is_empty() else indices.size()
	if count%3 or count==0 or count>393216:return {}
	var vn:PackedVector3Array=arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL]!=null else PackedVector3Array()
	var uv:PackedVector2Array=arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV]!=null else PackedVector2Array()
	var colors:PackedColorArray=arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR]!=null else PackedColorArray()
	var textured:=uv.size()==vertices.size()
	var painted:=colors.size()==vertices.size()
	var xyz:=PackedFloat32Array()
	var attributes:=PackedFloat32Array()
	var bounds:=AABB()
	for i in range(0,count,3):
		var a:=i if indices.is_empty() else indices[i]
		var b:=i+1 if indices.is_empty() else indices[i+1]
		var c:=i+2 if indices.is_empty() else indices[i+2]
		if mini(a,mini(b,c))<0 or maxi(a,maxi(b,c))>=vertices.size():continue
		var normal:=(vertices[b]-vertices[a]).cross(vertices[c]-vertices[a]).normalized()
		if not normal.is_finite() or normal.is_zero_approx():continue
		if xyz.is_empty():bounds=AABB(vertices[a],Vector3.ZERO)
		attributes.append_array(PackedFloat32Array([normal.x,normal.y,normal.z,0]))
		for k in [a,b,c]:
			var v:=vertices[k]
			bounds=bounds.expand(v)
			xyz.append_array(PackedFloat32Array([v.x,v.y,v.z]))
			var n:=vn[k] if vn.size()==vertices.size() else normal
			if not n.is_finite() or n.is_zero_approx():n=normal
			var rgb:=(colors[k].to_rgba32()>>8)&0xffffff if painted else 0xffffff
			attributes.append_array(PackedFloat32Array([n.x,n.y,n.z,rgb]))
		var u:=uv[a] if textured else Vector2.ZERO
		var v1:=uv[b] if textured else Vector2.ZERO
		var w:=uv[c] if textured else Vector2.ZERO
		attributes.append_array(PackedFloat32Array([u.x,u.y,v1.x,v1.y,w.x,w.y,0,0]))
	if xyz.is_empty():return {}
	_serial+=1
	var proto:={"key":_serial,"positions":xyz,"attributes":attributes,"bounds":bounds,
		"textured":textured,"painted":painted,"count":int(xyz.size()/9.0),"invalid":int(count/3.0)-int(xyz.size()/9.0)}
	if old and old.positions==xyz:
		proto.key=old.key
		if old.attributes!=attributes:_attributes_changed=true
	_cache[id][s]=proto
	return proto

func _material_error(n:GeometryInstance3D,mesh:Mesh,s:int,m:Material)->String:
	if n is MeshInstance3D and n.skin and not extended:return "skin"
	if n.material_overlay:return "overlay"
	if n.transparency!=0:return "transparency"
	if mesh is ArrayMesh:
		if mesh.get_blend_shape_count()>0:return "blend_shapes"
		if mesh.surface_get_primitive_type(s)!=Mesh.PRIMITIVE_TRIANGLES:return "primitive"
	elif not mesh is PrimitiveMesh:return "mesh_type"
	if m:
		if m.next_pass:return "next_pass"
		if m is ShaderMaterial:
			match adapter(m):
				"boughs_v1":
					var polished=m.get_shader_parameter("polished")
					if polished!=null and not polished is bool:return "uniform"
					return "" if m.get_shader_parameter("spray_mask") is Texture2D else "mask_texture"
				"brushed_v1":return "" if _brush_ok(m) else "uniform"
			return "shader"
		if not m is BaseMaterial3D:return "shader"
		if m.normal_enabled:return "normal_map"
		if m.emission_texture:return "emission_texture"
		if m.transparency==BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
			if not m.albedo_texture or m.vertex_color_use_as_albedo or m.uv1_triplanar:return "mask_source"
			if m.albedo_color.a<=0. or m.alpha_scissor_threshold>m.albedo_color.a:return "transparent"
		elif m.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED:return "transparent"
		if m.metallic_texture or m.roughness_texture:return "pbr_texture"
	return ""

func capture(owner,candidates:Array,camera:Camera3D)->Dictionary:
	var audit=owner._coverage
	if audit:audit.reset_snapshot()
	owner._skipped=0
	owner._overflow=false
	owner._special_geometry=0
	_linear=PackedByteArray()
	_pages.clear()
	var adapters:Dictionary={}
	var masked_ranges:Array=[]
	owner._tex_ids.clear()
	owner._texels=PackedByteArray()
	owner._lighting_bounds.clear()
	owner._lighting_layers.clear()
	owner._light_distances.clear()
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
	var keys:Array=[]
	var layout:Array=[]
	var transforms:Array[Transform3D]=[]
	var old_transforms:Array[Transform3D]=[]
	var boxes:=PackedFloat32Array()
	var prototypes:Array=[]
	var offsets:Dictionary={}
	var live:Dictionary={}
	var bindings:Dictionary={}
	var rows:=PackedFloat32Array()
	var unique:=0
	var expanded:=0
	var rejected:Dictionary={}
	var instances:=0
	var skipped:=0
	var deformed:=0
	var proxies:=0
	var live_poses:Dictionary={}
	var changed:Array=[]
	# Never allow a tag to enter the analytical water range. New generations
	# invalidate temporal history, including a full reset of this namespace.
	if _next_tag+MAX_BINDINGS>=TAG_LIMIT:
		_previous.clear()
		_next_tag=1
	for node in candidates:
		var n:GeometryInstance3D=node
		var mm:MultiMesh=n.multimesh if n is MultiMeshInstance3D else null
		var copies:=1
		if mm:copies=mm.instance_count if mm.visible_instance_count<0 else mini(mm.instance_count,mm.visible_instance_count)
		var mesh:=mesh_of(n)
		var mesh_id:=mesh.get_instance_id()
		var pose:Dictionary={}
		var needs_pose:=false
		if extended and n is MeshInstance3D and (n.skin or n.get_skin_reference() or n.get_blend_shape_count()):
			live_poses[n.get_instance_id()]=true
			needs_pose=true
			pose=pose_data(n)
			if pose:
				mesh=pose.mesh
				live[n.get_instance_id()]=true
				deformed+=1
		live[mesh.get_instance_id()]=true
		var accepted:=0
		var accepted_copies:Dictionary={}
		var first_error:=""
		for s in mesh.get_surface_count():
			if audit:audit.surface(mesh,s,copies)
			var source:=material_of(n,s)
			var m:=effective(source)
			var water:bool=offline and n.is_class("CageWaterSurface3D") and n.supports_analytic_trace()
			if water:
				var strength:float=n.get_reflection_strength()
				var tint:Color=n.get_water_color().srgb_to_linear()
				var liquid:=StandardMaterial3D.new()
				liquid.albedo_color=tint.lerp(Color(.87,.94,.96),strength*.68).linear_to_srgb()
				liquid.metallic=strength
				liquid.roughness=lerpf(.22,.035,strength)
				liquid.metallic_specular=.55
				m=liquid
			var error:="pose" if needs_pose and pose.is_empty() else _material_error(n,mesh,s,m)
			var proto:Dictionary
			var idx:=-1
			var mat:=m as BaseMaterial3D
			var kind:=adapter(m) if m is ShaderMaterial else ""
			var mask:Texture2D
			var page:=0
			var cutoff:=0.
			if kind=="boughs_v1" and error.is_empty():
				mask=m.get_shader_parameter("spray_mask")
				cutoff=.345
			elif mat and mat.transparency==BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR and error.is_empty():
				mask=mat.albedo_texture
				cutoff=mat.alpha_scissor_threshold/mat.albedo_color.a
				kind="scissor"
			if error.is_empty():
				proto=_prototype(mesh,s,pose,n.get_instance_id())
				if proto.is_empty():error="empty_or_invalid_surface"
				elif not offsets.has(proto.key) and unique+proto.count>(524288 if extended else (131072 if owner.global_scope else 32768)):error="triangle_limit"
				elif transforms.size()+copies>(MAX_BINDINGS if extended else 65536):error="binding_limit"
				elif mask:
					if not proto.textured:error="uv"
					else:
						page=_page(mask)
						if page<0:error="mask_limit" if page==-2 else "mask_texture"
				if error.is_empty() and mat and mat.albedo_texture:
					if not proto.textured:error="uv"
					else:
						idx=owner._atlas_index(m.albedo_texture)
						if idx< -1:error="atlas_limit" if owner._tex_ids.size()>=(128 if extended else 16) else "texture"
			if not error.is_empty():
				if first_error.is_empty():first_error=error
				owner._skip(error)
				rejected[error]=int(rejected.get(error,0))+1
				continue
			if source!=m:proxies+=copies
			var alb:=mat.albedo_color.srgb_to_linear() if mat else Color(.36,.36,.36)
			var mirror:bool=(not water and owner._is_mirror(n)) or (not owner.global_scope and mat and mat.metallic>=.9 and mat.roughness<=.15)
			var emit:=Color.BLACK
			if mat and mat.emission_enabled and (extended or mat.emission_operator==BaseMaterial3D.EMISSION_OP_ADD):
				emit=mat.emission.srgb_to_linear()*mat.emission_energy_multiplier*(mat.emission_intensity if physical else 1.)
			var style:=((int(mat.diffuse_mode)&3)|((int(mat.specular_mode)&3)<<2)) if mat else 0
			if extended and mat and mat.emission_enabled and mat.emission_operator==BaseMaterial3D.EMISSION_OP_MULTIPLY:style|=1024
			if mat and mat.vertex_color_use_as_albedo:
				if proto.painted:style|=16
				if mat.vertex_color_is_srgb:style|=32
			var rough:=mat.roughness if mat else 1.
			var metal:=mat.metallic if mat else 0.
			var repeat_uv:=not mat or mat.texture_repeat
			var extra:=float(page)
			if mask:owner._special_geometry|=3
			if kind=="boughs_v1":
				alb=Color.WHITE
				rough=.88
				style=8|16|64
				var polished=m.get_shader_parameter("polished")
				if polished==null or polished:style|=128
				repeat_uv=false
			elif kind=="brushed_v1":
				alb=m.get_shader_parameter("base_tint").srgb_to_linear()
				rough=m.get_shader_parameter("rough")
				metal=m.get_shader_parameter("metal")
				emit=m.get_shader_parameter("glow_tint").srgb_to_linear()*m.get_shader_parameter("glow_power")
				style|=512
				extra=-float(m.get_shader_parameter("density"))
				cutoff=m.get_shader_parameter("grain")
			elif mask and mat.texture_filter in [0,2,4]:style|=256
			var scale_uv:=mat.uv1_scale if mat else Vector3.ONE
			var off:=mat.uv1_offset if mat else Vector3.ZERO
			var layers:=int(n.layers)&0xfffff
			var shadow:=int(n.cast_shadow)
			var field:=PackedFloat32Array()
			if water:
				# The built-in analytic grid uses local xz. Negative exponent
				# selects this coordinate space and a constant amplitude.
				var k:float=TAU/n.get_wave_length()
				var phase:float=n.get_wave_time()
				var amp:float=n.get_wave_amplitude()
				field=PackedFloat32Array([.8192319*k,.5734623*k,phase,0.,amp,0.,0.,-1.,
					-.3713907*k*1.63,.9284767*k*1.63,-1.37*phase,0.,.32*amp,0.,0.,-1.])
			elif offline and source is ShaderMaterial and source.has_meta("cage_final_waves"):
				var data=source.get_meta("cage_final_waves")
				var phase=source.get_shader_parameter("time")
				if data is PackedFloat32Array and data.size()%8==0 and data.size()<=128:
					field=data.duplicate()
					for k in range(2,field.size(),8):field[k]*=float(phase) if phase!=null else 0.
			var start:=transforms.size()
			for i in copies:
				var tx:=n.global_transform
				if mm:tx=tx*mm.get_instance_transform(i)
				var det:=tx.basis.determinant()
				if not tx.is_finite() or not is_finite(det) or absf(det)<1e-8:continue
				var bounds:AABB=tx*proto.bounds
				if not bounds.is_finite():continue
				if not offsets.has(proto.key):
					offsets[proto.key]=[keys.size(),unique]
					keys.append(proto.key)
					prototypes.append(proto)
					unique+=proto.count
				var ident:=[n.get_instance_id(),mm.get_instance_id() if mm else 0,i,mesh_id,s]
				var prev:Dictionary=_previous.get(ident,{})
				var tag:int=prev.get("tag",_next_tag)
				if prev.is_empty():_next_tag+=1
				bindings[ident]={"tag":tag,"tx":tx}
				accepted_copies[i]=true
				var slot:=transforms.size()
				if not field.is_empty():waves[slot]=field
				if prev.is_empty() or prev.tx!=tx:changed.append(slot)
				old_transforms.append(prev.get("tx",tx))
				transforms.append(tx)
				layout.append(offsets[proto.key][0])
				var mid:=bounds.get_center()
				boxes.append_array(PackedFloat32Array([bounds.position.x,bounds.position.y,bounds.position.z,bounds.end.x,bounds.end.y,bounds.end.z,mid.x,mid.y,mid.z]))
				if shadow==0 or layers!=1:owner._special_geometry|=1
				if shadow==3:owner._special_geometry|=2
				else:
					owner._lighting_all_bounds=bounds if owner._lighting_bounds.is_empty() else owner._lighting_all_bounds.merge(bounds)
					owner._lighting_bounds.append(bounds)
					owner._lighting_layers.append(layers)
				var tint:=mm.get_instance_color(i) if mm and mm.use_colors and ((mat and mat.vertex_color_use_as_albedo) or kind=="boughs_v1") else Color.WHITE
				# Ten vec4s per binding. Store inverse basis rows and the world origin separately to avoid cancellation at corners.
				rows.append_array(PackedFloat32Array([alb.r,alb.g,alb.b,int(mirror),layers,shadow,offsets[proto.key][1],tag,
					mat.metallic_specular if mat else .5,style,rough,metal,
					emit.r,emit.g,emit.b,idx,scale_uv.x,scale_uv.y,off.x,off.y]))
				var inv:=tx.affine_inverse()
				for r in 3:rows.append_array(PackedFloat32Array([inv.basis.x[r],inv.basis.y[r],inv.basis.z[r],tx.origin[r]]))
				rows.append_array(PackedFloat32Array([tint.r,tint.g,tint.b,int(repeat_uv),layout[-1],signf(det),extra,cutoff]))
				expanded+=proto.count
			var used:=transforms.size()-start
			if used:
				accepted+=1
				if mask:masked_ranges.append(Vector2i(start,transforms.size()))
				if kind!="":adapters[kind]=int(adapters.get(kind,0))+used
				if audit:
					audit.accepted(proto.count,used)
					audit.snapshot.invalid_triangles+=proto.invalid*used
			else:
				owner._skip("singular")
				if first_error.is_empty():first_error="singular"
		instances+=accepted_copies.size()
		var lost:=copies-accepted_copies.size()
		skipped+=lost
		if lost:
			var why:="singular" if accepted else (first_error if not first_error.is_empty() else "no_surface")
			rejected[why+"_instances"]=int(rejected.get(why+"_instances",0))+lost
			if audit:audit._add(audit.snapshot.instance_rejections,why,lost)
	if audit:audit.snapshot.accepted_instances=instances
	for id in _pose_keys.keys():
		if not live_poses.has(id):
			_poses.erase(id)
			_pose_keys.erase(id)
	for id in _source_arrays.keys():
		if not live.has(id):_source_arrays.erase(id)
	for id in _cache.keys():
		if not live.has(id):_cache.erase(id)
	for id in _mask_cache.keys():
		if not _pages.has(id):_mask_cache.erase(id)
	for id in _revisions.keys():
		if not is_instance_id_valid(id):_revisions.erase(id)
	if not _linear.is_empty():
		var base:=int(owner._texels.size()/4.0)
		owner._texels.append_array(_linear)
		for r in masked_ranges:
			for i in range(r.x,r.y):rows[i*40+38]+=base
	_previous=bindings
	if _previous_keys!=keys:
		_previous_keys=keys
		_geometry_version+=1
		_attributes_changed=true
	if _attributes_changed:
		_attributes_changed=false
		_previous_attrs=PackedFloat32Array()
		for p in prototypes:_previous_attrs.append_array(p.attributes)
		_attribute_version+=1
	if _last_transforms!=transforms or _last_layout!=layout:
		_last_transforms=transforms
		_last_layout=layout
		_transform_version+=1
	if _last_rows!=rows:
		_last_rows=rows
		_binding_version+=1
	if _last_atlas!=owner._texels:
		_last_atlas=owner._texels
		_atlas_version+=1
	var stats:={"version":2,"attributes":_attribute_version,"geometry":_geometry_version,"transform":_transform_version,"bindings":_binding_version,
		"atlas":_atlas_version,"mask_pages":_pages.size(),"mask_bytes":_linear.size(),"adapters":adapters,
		"deformed":deformed,"proxy_bindings":proxies,"texture_pages":owner._tex_ids.size(),"rest_pose_boughs":adapters.has("boughs_v1"),"prototypes":prototypes.size(),"instances":instances,"records":transforms.size(),
		"prototype_triangles":unique,"expanded_triangles":expanded,"skipped":skipped,"reasons":rejected}
	return {"stats":stats,"world":camera.get_world_3d().get_instance_id(),"camera":camera.get_instance_id(),
		"frame":Engine.get_process_frames(),"changed":changed,"keys":keys,"prototypes":prototypes,"layout":layout,
		"transforms":transforms,"previous":old_transforms,"rows":rows,"bounds":boxes,"attributes":_previous_attrs}
