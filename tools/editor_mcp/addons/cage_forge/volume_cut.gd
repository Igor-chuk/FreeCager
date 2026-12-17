@tool
extends RefCounted
## Model-space solid bisection. No convex-hull replacement. Each source
## triangle carries its original finish, normal and UV. Each section is swept
## in its own orthonormal plane: paired crossings preserve notches and holes.
const Section=preload("shell_cut.gd")
const MAX_POLYGONS=36000
const MAX_CROSSINGS=1100
var epsilon
var rng=RandomNumberGenerator.new()


func _init(section,seed_value):
	epsilon=section.epsilon
	rng.seed=seed_value


## Different disconnected closed skins may share an XY footprint. Partition
## by welded vertices before cutting so the air between them is not a bond.
func groups(source):
	var piece_id={}
	var roots=[]
	var next=[]
	for i in source.size():
		var known=[]
		for v in source[i][1]:
			var k=(v[0]/epsilon).round()
			var j=piece_id.get(k,i)
			while j<i and roots[j]!=j:
				j=roots[j]
			known.append(j)
			piece_id[k]=i
		var root=known.min()
		roots.append(root)
		for j in known:
			roots[j]=root
		next.append([source[i][0],source[i][1],0])
	var islands={}
	for i in roots.size():
		var id=roots[i]
		while id!=roots[id]:
			id=roots[id]
		roots[i]=id
		if not islands.has(id):
			islands[id]=[]
		islands[id].append(next[i])
	return islands.values()


func bounds(pieces):
	var box=AABB(pieces[0][1][0][0],Vector3.ZERO)
	for piece in pieces:
		for v in piece[1]:
			box=box.expand(v[0])
	return box


func section_cap(low,high,lines,base,tangent,bitangent,axis,id):
	if lines.size()<3 or lines.size()>MAX_CROSSINGS:
		return false
	var stops=[]
	for line in lines:
		stops.append(line.x)
		stops.append(line.y)
	stops.sort()
	var count=0
	for i in range(1,stops.size()):
		var x0=stops[i-1]
		var x1=stops[i]
		if x1-x0<=epsilon:continue
		var middle=(x0+x1)*.5
		var crossings=[]
		for edge in lines:
			if edge.x<middle and edge.y>middle:
				crossings.append(edge)
		if crossings.size()%2:
			# Non-manifold or numerically ambiguous. Retry another plane
			# instead of quietly filling empty space in an open section.
			return false
		crossings.sort_custom(func(a,b):return Section.depth(a,middle)<Section.depth(b,middle))
		for pair in range(0,crossings.size(),2):
			var a=crossings[pair]
			var b=crossings[pair+1]
			if Section.depth(b,middle)-Section.depth(a,middle)<epsilon:continue
			var neg=[]
			var pos=[]
			for uv in [Vector2(x0,Section.depth(a,x0)),Vector2(x1,Section.depth(a,x1)),
					Vector2(x1,Section.depth(b,x1)),Vector2(x0,Section.depth(b,x0))]:
				var p=base+tangent*uv.x+bitangent*uv.y
				neg.append([p,uv,axis])
				pos.push_front([p,uv,-axis])
			low.append([-1,neg,id])
			high.append([-1,pos,-id])
			count+=1
	return count>0


func cut(pieces,base,axis,id):
	var tangent=axis.cross(Vector3.UP if absf(axis.y)<.8 else Vector3.RIGHT).normalized()
	var bitangent=axis.cross(tangent)
	var lines=[]
	var low=[]
	var high=[]
	for piece in pieces:
		var neg=[]
		var pos=[]
		var segment=[]
		var polygon=piece[1]
		var a=polygon[-1]
		var da=axis.dot(a[0]-base)
		for b in polygon:
			var db=axis.dot(b[0]-base)
			if (da<0.)!=(db<0.):
				var t=clampf(da/(da-db),0.,1.)
				var mid=[a[0].lerp(b[0],t),a[1].lerp(b[1],t),a[2].lerp(b[2],t).normalized()]
				neg.append(mid)
				pos.append(mid)
				segment.append(Vector2(tangent.dot(mid[0]-base),bitangent.dot(mid[0]-base)))
			if db<0.:
				neg.append(b)
			else:
				pos.append(b)
			a=b
			da=db
		if neg.size()>=3:low.append([piece[0],neg,piece[2]])
		if pos.size()>=3:high.append([piece[0],pos,piece[2]])
		if segment.size()==2:
			var first=segment[0]
			var last=segment[1]
			if absf(first.x-last.x)>epsilon:
				lines.append(Vector4(first.x,last.x,first.y,last.y) if first.x<last.x else Vector4(last.x,first.x,last.y,first.y))
	if not section_cap(low,high,lines,base,tangent,bitangent,axis,id):
		return []
	return [low,high]


func block(faces,focus):
	var ext=bounds(faces)
	var center=ext.get_center()
	var weight=ext.get_volume()/(.15+center.distance_squared_to(focus))
	return {"pieces":faces,"origin":center,"bounds":ext,"weight":weight}


func split(section,focus,requested,grain):
	var cells=[]
	var polygons=section.source.size()
	for faces in groups(section.source):
		cells.append(block(faces,focus))
	while cells.size()<requested and polygons<MAX_POLYGONS:
		var index=0
		for i in range(1,cells.size()):
			if cells[i].weight>cells[index].weight:index=i
		var region=cells[index]
		if region.weight<=0.:break
		var sizes=region.bounds.size
		var bias=(sizes*Vector3(1./grain,1.,1.)).max_axis_index()
		var result=[]
		for trial in 4:
			var axis=Vector3(rng.randf_range(-.47,.47),rng.randf_range(-.47,.47),rng.randf_range(-.47,.47))
			axis[bias]=1.
			axis=axis.normalized()
			var center=region.origin+axis*rng.randf_range(-.089,.089)*sizes[bias]
			result=cut(region.pieces,center,axis,cells.size())
			if result:break
		if result.is_empty():
			region.weight=0.
			continue
		polygons+=result[0].size()+result[1].size()-region.pieces.size()
		if polygons>MAX_POLYGONS:break
		cells[index]=block(result[0],focus)
		cells.append(block(result[1],focus))
	return cells


## Only opposing faces with a positive common area carry bonds. Section IDs
## survive further cuts; the projected polygons of each child stay convex.
func separated(a,b):
	for i in a.size():
		var side=a[i][1]-a[i-1][1]
		if side.length_squared()<=epsilon*epsilon:continue
		var normal=side.orthogonal().normalized()
		var amin=INF
		var amax=-INF
		var bmin=INF
		var bmax=-INF
		for v in a:
			var d=normal.dot(v[1])
			amin=minf(d,amin)
			amax=maxf(d,amax)
		for v in b:
			var d=normal.dot(v[1])
			bmin=minf(d,bmin)
			bmax=maxf(d,bmax)
		if minf(amax,bmax)-maxf(amin,bmin)<=epsilon:
			return true
	return false


func neighbours(cells):
	var history={}
	var links={}
	for i in cells.size():
		for face in cells[i].pieces:
			var id=face[2]
			if not id:continue
			var poly=face[1]
			var rect=Rect2(poly[0][1],Vector2.ZERO)
			for v in poly:
				rect=rect.expand(v[1])
			for other in history.get(-id,[]):
				var pair=Vector2i(i,other.index)
				if links.has(pair) or not rect.intersects(other.rect):continue
				if not separated(poly,other.poly) and not separated(other.poly,poly):
					links[pair]=true
			if not history.has(id):history[id]=[]
			history[id].append({"index":i,"poly":poly,"rect":rect})
	return links.keys()
