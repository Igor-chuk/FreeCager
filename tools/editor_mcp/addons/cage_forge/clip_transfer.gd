@tool
extends RefCounted
## Local-space clips between authored Forge rigs with aligned rest axes.
## Motion stores rest pivots in model space. Retain all destination skin,
## limits, pole positions and goals. Do not copy meshes, scripts or physics.
const K = preload("kernel.gd")


static func index_by(rows, field):
	var result = {}
	for row in rows:
		result[row[field]] = row
	return result


static func length_to_parent(bones, name, depth):
	var total = 0.0
	for i in depth:
		var parent = bones[name].get("parent","")
		if not parent:
			break
		total += K.vec(bones[name].pivot).distance_to(K.vec(bones[parent].pivot))
		name = parent
	return total


static func converted(src,dst,key,source_bones,target_bones,source_ik,target_ik,pair,scale):
	var a = key.bone
	var b = pair[a]
	var copy = key.duplicate(true)
	copy.bone = b
	copy.frame = roundi(float(key.frame) * dst.frames / src.frames)
	var count = 1
	if key.channel=="target":
		if not target_ik.has(b) or source_ik[a].links!=target_ik[b].links:
			return K.fail("Destination needs matching IK links for "+b+".")
		count = source_ik[a].links
	if key.channel in ["target","translate"]:
		var x = length_to_parent(source_bones,a,count)
		var y = length_to_parent(target_bones,b,count)
		var ratio = y/x if minf(x,y)>1e-6 else scale
		var point = K.vec(key.xyz)
		if key.channel=="target":
			point = K.vec(target_bones[b].pivot)+(point-K.vec(source_bones[a].pivot))*ratio
		else:
			point *= ratio
		copy.xyz = K.xyz(point)
	return copy


## Normalize both recipes before calling. Returns fresh keys only.
static func bake(src,dst,clip,label,remap):
	if not K.identifier(clip) or not K.identifier(label):
		return K.fail("Choose a clip and a new destination name.")
	if not remap is Dictionary or remap.size()>256:
		return K.fail("Provide at most 256 source-to-destination bone names.")
	if dst.keys.any(func(k): return k.clip==label) or label==dst.active:
		return K.fail("Name a new clip; existing tracks are never replaced.")
	var channel = src.keys.filter(func(k):return k.clip==clip)
	if not channel or dst.keys.size()+channel.size()>4096:
		return K.fail("Source needs keys and destination must fit 4096 keys.")
	var names = index_by(src.bones,"name")
	var targets = index_by(dst.bones,"name")
	var source_ik = index_by(src.ik,"tip")
	var target_ik = index_by(dst.ik,"tip")
	var pair = {}
	var used = {}
	var total_a = 0.0
	var total_b = 0.0
	for a in remap:
		if not names.has(a) or not targets.has(remap[a]):
			return K.fail("Unknown source or destination joint in remap.")
	for key in channel:
		var a = key.bone
		while a and not pair.has(a):
			var b = remap.get(a,a)
			if not targets.has(b) or used.has(b):
				return K.fail("Provide a distinct destination for "+a+".")
			var parent = names[a].get("parent","")
			if remap.get(parent,parent)!=targets[b].get("parent",""):
				return K.fail("Match the parent chain of "+a+" before transfer.")
			pair[a] = b
			used[b] = true
			total_a += length_to_parent(names,a,1)
			total_b += length_to_parent(targets,b,1)
			a = parent
	var scale = total_b/total_a if minf(total_a,total_b)>1e-6 else 1.0
	var keys = []
	var occupied = {}
	for key in channel:
		var copy = converted(src,dst,key,names,targets,source_ik,target_ik,pair,scale)
		if copy.has("error"):
			return copy
		var track = "%s/%s/%d" % [copy.bone,copy.channel,copy.frame]
		if occupied.has(track):
			return K.fail("Lengthen the destination: two keys round to frame %d." % copy.frame)
		occupied[track] = true
		copy.clip = label
		keys.append(copy)
	return {"active":label,"keys":dst.keys+keys}
