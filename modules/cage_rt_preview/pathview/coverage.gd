extends RefCounted
## Counts source nodes separately from placements and surface bindings.
## Visibility is scene eligibility, never a camera-frustum test for secondary rays.
var scan:Dictionary
var snapshot:Dictionary
var cpu:Dictionary
var _triangles:Dictionary={}
var _epoch:=-1

func begin(epoch:int)->void:
	if epoch!=_epoch:
		_triangles.clear()
		_epoch=epoch
	scan={"nodes":0,"mesh_nodes":0,"multimesh_nodes":0,"allocated":0,"prefix":0,
		"world":0,"visible":0,"layers":0,"eligible_instances":0,"hidden_tail":0,
		"node_rejections":{},"instance_rejections":{},"secondary":{},"analytic_water":0}
	cpu={"signature":0,"snapshot":0}

func _add(bucket:Dictionary,reason:String,n:int=1)->void:
	bucket[reason]=int(bucket.get(reason,0))+n

static func count(n:Node)->int:
	if n is MultiMeshInstance3D:
		var mm:MultiMesh=n.multimesh
		if not mm:return 0
		return mm.instance_count if mm.visible_instance_count<0 else mini(mm.instance_count,mm.visible_instance_count)
	return 1 if n is MeshInstance3D else 0

func reject(n:Node,reason:String)->void:
	_add(scan.node_rejections,reason)
	_add(scan.instance_rejections,reason,count(n))

func visit(n:Node,camera:Camera3D,root:Node,v2:bool)->void:
	var multi:=n is MultiMeshInstance3D
	var number:=count(n)
	var allocated:int=n.multimesh.instance_count if multi and n.multimesh else number
	scan.nodes+=1
	scan.mesh_nodes+=int(n is MeshInstance3D)
	scan.multimesh_nodes+=int(multi)
	scan.allocated+=allocated
	scan.prefix+=number
	scan.hidden_tail+=allocated-number
	if not n is GeometryInstance3D:
		reject(n,"unsupported_node");return
	var failed:Array[String]=[]
	if n.get_world_3d()!=camera.get_world_3d():failed.append("world")
	if failed.is_empty():scan.world+=1
	if not n.is_visible_in_tree():failed.append("hidden")
	if failed.is_empty():scan.visible+=1
	if (n.layers&camera.cull_mask)==0:failed.append("layers")
	if failed.is_empty():scan.layers+=1
	if root and n!=root and not root.is_ancestor_of(n):failed.append("scene")
	if multi:
		if not v2:failed.append("multimesh_v1")
		if not n.multimesh or not n.multimesh.mesh:failed.append("missing_mesh")
		elif n.multimesh.transform_format!=MultiMesh.TRANSFORM_3D:failed.append("format_2d")
		elif number==0:failed.append("empty_prefix")
	elif not n is MeshInstance3D:failed.append("unsupported_node")
	elif not n.mesh:failed.append("missing_mesh")
	if failed.is_empty():scan.eligible_instances+=number
	else:
		reject(n,failed[0])
		for i in range(1,failed.size()):_add(scan.secondary,failed[i])

func reset_snapshot()->void:
	snapshot={"surfaces":0,"accepted_surfaces":0,"accepted_instances":0,"triangles":0,
		"accepted_triangles":0,"invalid_triangles":0,"unknown_surfaces":0,"surface_rejections":{},
		"instance_rejections":{},"secondary":{}}

func surface(mesh:Mesh,s:int,copies:int=1)->void:
	snapshot.surfaces+=1
	var key:=[mesh.get_instance_id(),s]
	if not _triangles.has(key):
		var num:=-1
		if mesh is ArrayMesh:
			if mesh.surface_get_primitive_type(s)==Mesh.PRIMITIVE_TRIANGLES:
				num=int(maxi(mesh.surface_get_array_index_len(s),mesh.surface_get_array_len(s) if mesh.surface_get_array_index_len(s)==0 else 0)/3.0)
			else:num=0
		elif mesh is PrimitiveMesh:
			var a:=mesh.surface_get_arrays(s)
			if a.size()==Mesh.ARRAY_MAX:num=int((a[Mesh.ARRAY_INDEX].size() if a[Mesh.ARRAY_INDEX]!=null else a[Mesh.ARRAY_VERTEX].size())/3.0)
		if _triangles.size()>=4096:_triangles.clear()
		_triangles[key]=num
	var num:int=_triangles[key]
	if num<0:snapshot.unknown_surfaces+=1
	else:snapshot.triangles+=num*copies

func skip(reason:String,n:int=1)->void:
	_add(snapshot.surface_rejections,reason,n)

func accepted(triangles:int,copies:int=1)->void:
	snapshot.accepted_surfaces+=1
	snapshot.accepted_triangles+=triangles*copies

func report()->Dictionary:
	return {"scan":scan.duplicate(true),"snapshot":snapshot.duplicate(true),"main_us":cpu.duplicate()}
