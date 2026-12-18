extends RefCounted
## Local-space triangle streams shared by all bindings of one mesh surface.
## Published packets contain values only. No scene object is read on the render thread.
const MAX_BINDINGS:=65536
const TAG_LIMIT:=1000000
var _cache:Dictionary={}
var _previous:Dictionary={}
var _next_tag:=1
var _serial:=0
var _previous_keys:Array=[]
var _previous_attrs:=PackedFloat32Array()
var _binding_version:=0
var _geometry_version:=0
var _transform_version:=0
var _last_rows:=PackedFloat32Array()
var _last_transforms:Array=[]
var _last_layout:Array=[]
var _last_atlas:=PackedByteArray()
var _atlas_version:=0

func clear_geometry()->void:
	_cache.clear()

func invalidate(id:int)->void:
	_cache.erase(id)

static func mesh_of(n:GeometryInstance3D)->Mesh:
	return n.multimesh.mesh if n is MultiMeshInstance3D else n.mesh

static func material_of(n:GeometryInstance3D,s:int)->Material:
	if n is MeshInstance3D:return n.get_active_material(s)
	return n.material_override if n.material_override else n.multimesh.mesh.surface_get_material(s)

func _prototype(mesh:Mesh,s:int)->Dictionary:
	var id:=mesh.get_instance_id()
	if not _cache.has(id):_cache[id]={}
	if _cache[id].has(s):return _cache[id][s]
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
	_cache[id][s]=proto
	return proto

func _material_error(n:GeometryInstance3D,mesh:Mesh,s:int,m:Material)->String:
	if n is MeshInstance3D and n.skin:return "skin"
	if n.material_overlay:return "overlay"
	if n.transparency!=0:return "transparency"
	if mesh is ArrayMesh:
		if mesh.get_blend_shape_count()>0:return "blend_shapes"
		if mesh.surface_get_primitive_type(s)!=Mesh.PRIMITIVE_TRIANGLES:return "primitive"
	elif not mesh is PrimitiveMesh:return "mesh_type"
	if m:
		if not m is BaseMaterial3D:return "shader"
		if m.normal_enabled:return "normal_map"
		if m.emission_texture:return "emission_texture"
		if m.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED:return "transparent"
		if m.next_pass:return "next_pass"
		if m.metallic_texture or m.roughness_texture:return "pbr_texture"
	return ""

func capture(owner,candidates:Array,camera:Camera3D)->Dictionary:
	var audit=owner._coverage
	if audit:audit.reset_snapshot()
	owner._skipped=0
	owner._overflow=false
	owner._special_geometry=0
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
		live[mesh_id]=true
		var accepted:=0
		var accepted_copies:Dictionary={}
		var first_error:=""
		for s in mesh.get_surface_count():
			if audit:audit.surface(mesh,s,copies)
			var m:=material_of(n,s)
			var error:=_material_error(n,mesh,s,m)
			var proto:Dictionary
			var idx:=-1
			if error.is_empty():
				proto=_prototype(mesh,s)
				if proto.is_empty():error="empty_or_invalid_surface"
				elif not offsets.has(proto.key) and unique+proto.count>(131072 if owner.global_scope else 32768):error="triangle_limit"
				elif transforms.size()+copies>MAX_BINDINGS:error="binding_limit"
				elif m and m.albedo_texture:
					if not proto.textured:error="uv"
					else:
						idx=owner._atlas_index(m.albedo_texture)
						if idx< -1:error="atlas_limit" if owner._tex_ids.size()>=16 else "texture"
			if not error.is_empty():
				if first_error.is_empty():first_error=error
				owner._skip(error)
				rejected[error]=int(rejected.get(error,0))+1
				continue
			var mat:=m as BaseMaterial3D
			var alb:=mat.albedo_color.srgb_to_linear() if mat else Color(.36,.36,.36)
			var mirror:bool=owner._is_mirror(n) or (not owner.global_scope and mat and mat.metallic>=.9 and mat.roughness<=.15)
			var emit:=Color.BLACK
			if mat and mat.emission_enabled and mat.emission_operator==BaseMaterial3D.EMISSION_OP_ADD:
				emit=mat.emission.srgb_to_linear()*mat.emission_energy_multiplier*(mat.emission_intensity if physical else 1.)
			var style:=((int(mat.diffuse_mode)&3)|((int(mat.specular_mode)&3)<<2)) if mat else 0
			if mat and mat.vertex_color_use_as_albedo:
				if proto.painted:style|=16
				if mat.vertex_color_is_srgb:style|=32
			var scale_uv:=mat.uv1_scale if mat else Vector3.ONE
			var off:=mat.uv1_offset if mat else Vector3.ZERO
			var layers:=int(n.layers)&0xfffff
			var shadow:=int(n.cast_shadow)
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
				var tint:=mm.get_instance_color(i) if mm and mm.use_colors and mat and mat.vertex_color_use_as_albedo else Color.WHITE
				# Ten vec4s per binding. Store inverse basis rows and the world origin separately to avoid cancellation at corners.
				rows.append_array(PackedFloat32Array([alb.r,alb.g,alb.b,int(mirror),layers,shadow,offsets[proto.key][1],tag,
					mat.metallic_specular if mat else .5,style,mat.roughness if mat else 1.,mat.metallic if mat else 0.,
					emit.r,emit.g,emit.b,idx,scale_uv.x,scale_uv.y,off.x,off.y]))
				var inv:=tx.affine_inverse()
				for r in 3:rows.append_array(PackedFloat32Array([inv.basis.x[r],inv.basis.y[r],inv.basis.z[r],tx.origin[r]]))
				rows.append_array(PackedFloat32Array([tint.r,tint.g,tint.b,int(not mat or mat.texture_repeat),layout[-1],signf(det),0,0]))
				expanded+=proto.count
			var used:=transforms.size()-start
			if used:
				accepted+=1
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
	for id in _cache.keys():
		if not live.has(id):_cache.erase(id)
	_previous=bindings
	if _previous_keys!=keys:
		_previous_keys=keys
		_previous_attrs=PackedFloat32Array()
		for p in prototypes:_previous_attrs.append_array(p.attributes)
		_geometry_version+=1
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
	var stats:={"version":2,"geometry":_geometry_version,"transform":_transform_version,"bindings":_binding_version,
		"atlas":_atlas_version,"prototypes":prototypes.size(),"instances":instances,"records":transforms.size(),
		"prototype_triangles":unique,"expanded_triangles":expanded,"skipped":skipped,"reasons":rejected}
	return {"stats":stats,"world":camera.get_world_3d().get_instance_id(),"camera":camera.get_instance_id(),
		"frame":Engine.get_process_frames(),"changed":changed,"keys":keys,"prototypes":prototypes,"layout":layout,
		"transforms":transforms,"previous":old_transforms,"rows":rows,"bounds":boxes,"attributes":_previous_attrs}
