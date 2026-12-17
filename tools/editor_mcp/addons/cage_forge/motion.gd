@tool
extends RefCounted
## Pure time sampling shared by Motion's isolated viewport, gameplay and Movie Maker.
## Interpolation uses native tracks, not a second approximation of their curves.

static func v(a):
	return Vector3(a[0], a[1], a[2])


static func clip(recipe, name, skeleton):
	var animation = Animation.new()
	animation.length = float(recipe.frames) / recipe.fps
	animation.step = 1.0 / recipe.fps
	animation.loop_mode = Animation.LOOP_LINEAR if recipe.loop else Animation.LOOP_NONE
	var tracks = {}
	for key in recipe.keys:
		if key.clip != name:
			continue
		var token = key.bone + ":" + key.channel
		var bone = skeleton.find_bone(key.bone)
		var path = "Rig:" + key.bone
		var type = Animation.TYPE_POSITION_3D
		var value = v(key.xyz)
		match key.channel:
			"translate":
				value += skeleton.get_bone_rest(bone).origin
			"rotate":
				type = Animation.TYPE_ROTATION_3D
				value = Quaternion.from_euler(value * (PI / 180.0))
			"scale":
				type = Animation.TYPE_SCALE_3D
			"target":
				path = "Goals/" + key.bone
		if not tracks.has(token):
			var index = animation.add_track(type)
			tracks[token] = index
			animation.track_set_path(index, NodePath(path))
			animation.track_set_interpolation_type(index, ["step", "linear", "cubic"].find(key.curve))
			animation.track_set_interpolation_loop_wrap(index, false)
		animation.track_insert_key(tracks[token], float(key.frame) / recipe.fps, value)
	return animation


static func sample(root, animation, t, weight, skeleton):
	for track in animation.get_track_count():
		if not animation.track_is_enabled(track):
			continue
		var path = animation.track_get_path(track)
		if path.get_name_count() == 2 and path.get_name(0) == &"Goals":
			var goal = root.get_node_or_null(path)
			if goal and animation.track_get_type(track) == Animation.TYPE_POSITION_3D:
				goal.position = goal.position.lerp(animation.position_track_interpolate(track, t), weight)
			continue
		if path.get_name_count() != 1 or path.get_name(0) != &"Rig" or path.get_subname_count() != 1:
			continue
		var bone = skeleton.find_bone(path.get_subname(0))
		if bone == -1:
			continue
		match animation.track_get_type(track):
			Animation.TYPE_POSITION_3D:
				var pos = animation.position_track_interpolate(track, t)
				skeleton.set_bone_pose_position(bone, skeleton.get_bone_pose_position(bone).lerp(pos, weight))
			Animation.TYPE_ROTATION_3D:
				var rot = animation.rotation_track_interpolate(track, t)
				skeleton.set_bone_pose_rotation(bone, skeleton.get_bone_pose_rotation(bone).slerp(rot, weight))
			Animation.TYPE_SCALE_3D:
				var scl = animation.scale_track_interpolate(track, t).max(Vector3.ONE * 0.0001)
				skeleton.set_bone_pose_scale(bone, skeleton.get_bone_pose_scale(bone).lerp(scl, weight))


static func constrain(rig, index, config):
	if not config.has("min_deg"):
		return
	var e = rig.get_bone_pose_rotation(index).get_euler() * (180.0 / PI)
	rig.set_bone_pose_rotation(index, Quaternion.from_euler(e.clamp(v(config.min_deg), v(config.max_deg)) * (PI / 180.0)))


## Skeleton3D does not update its global pose cache outside the SceneTree.
## The inspector owns a detached, script-free take: compose native local
## poses directly so IK and readback use the same parent-relative transforms.
static func model_pose(rig, index):
	if rig.is_inside_tree():
		return rig.get_bone_global_pose(index)
	var pose = rig.get_bone_pose(index)
	var parent = rig.get_bone_parent(index)
	while parent >= 0:
		pose = rig.get_bone_pose(parent) * pose
		parent = rig.get_bone_parent(parent)
	return pose


## Analytic two-link seed. Work in the upper joint's parent space so
## a rotated, translated or uniformly scaled character bends identically.
## Preserve the unconstrained FK pose for partial weights. CCD below
## refines the result after joint limits and non-uniform authored scales.
static func seed_bend(rig, tip, target, pole, specs, saved):
	var middle = rig.get_bone_parent(tip)
	var start = rig.get_bone_parent(middle)
	if start < 0:
		return
	var parent = rig.get_bone_parent(start)
	var inv = model_pose(rig,parent).affine_inverse() if parent >= 0 else Transform3D.IDENTITY
	var base = rig.get_bone_pose_position(start)
	var elbow = inv * model_pose(rig,middle).origin - base
	var end = inv * model_pose(rig,tip).origin - base
	var a = elbow.length()
	var b = (end-elbow).length()
	if minf(a,b) <= .00001:
		return
	var desired = inv * target - base
	var distance = clampf(desired.length(),maxf(.00001,absf(a-b)),a+b)
	var axis = desired.normalized() if desired.length_squared() > 1e-12 else end.normalized()
	if axis.is_zero_approx():
		axis = Vector3.DOWN
	var side = (inv * pole - base).slide(axis)
	if side.length_squared() < 1e-10:
		side = elbow.slide(axis)
	if side.length_squared() < 1e-10:
		side = axis.cross(Vector3.UP if absf(axis.y)<.9 else Vector3.RIGHT)
	var along = (a*a-b*b+distance*distance)/(2.0*distance)
	var bend = axis*along+side.normalized()*sqrt(maxf(0,a*a-along*along))
	saved[start] = rig.get_bone_pose_rotation(start)
	saved[middle] = rig.get_bone_pose_rotation(middle)
	var delta = Quaternion(elbow.normalized(),bend.normalized())
	rig.set_bone_pose_rotation(start,(delta*saved[start]).normalized())
	constrain(rig,start,specs[start])
	var local_goal = model_pose(rig,start).affine_inverse() * target - rig.get_bone_pose_position(middle)
	var line = rig.get_bone_pose(middle).basis * rig.get_bone_pose_position(tip)
	if minf(line.length_squared(),local_goal.length_squared()) > 1e-12:
		delta = Quaternion(line.normalized(),local_goal.normalized())
		rig.set_bone_pose_rotation(middle,(delta*saved[middle]).normalized())
		constrain(rig,middle,specs[middle])


static func reach(rig, tip, target, settings, specs):
	# CCD. Always restart from the frame's FK pose, including when seeking backward.
	var saved = {}
	if settings.has("pole"):
		seed_bend(rig,tip,target,v(settings.pole),specs,saved)
	for iteration in int(settings.iterations):
		var joint = rig.get_bone_parent(tip)
		for _link in int(settings.links):
			if joint == -1:
				break
			if not saved.has(joint):
				saved[joint] = rig.get_bone_pose_rotation(joint)
			var parent = rig.get_bone_parent(joint)
			var xform = model_pose(rig, parent) if parent >= 0 else Transform3D.IDENTITY
			var inv = xform.affine_inverse()
			var origin = rig.get_bone_pose_position(joint)
			var line = inv * model_pose(rig, tip).origin - origin
			var aim = inv * target - origin
			if line.length_squared() > 0.0000001 and aim.length_squared() > 0.0000001:
				var delta = Quaternion(line.normalized(), aim.normalized())
				rig.set_bone_pose_rotation(joint, (delta * rig.get_bone_pose_rotation(joint)).normalized())
				constrain(rig, joint, specs[joint])
			joint = parent
		if model_pose(rig, tip).origin.distance_squared_to(target) < 0.000001:
			break
	for joint in saved:
		rig.set_bone_pose_rotation(joint, saved[joint].slerp(rig.get_bone_pose_rotation(joint), settings.weight))
		constrain(rig, joint, specs[joint])


static func pose(root, recipe, frame, primary = "", overlay = "", mix = -1.0, goals = {}):
	var rig = root.get_node("Rig")
	var player = root.get_node("AnimationPlayer")
	var sec = clampf(frame, 0, recipe.frames) / recipe.fps
	rig.reset_bone_poses()
	for chain in recipe.ik:
		root.get_node("Goals/" + chain.tip).position = v(chain.target)
	var a = recipe.active if primary == "" else primary
	var b = recipe.overlay if overlay == "" else overlay
	if player.has_animation(a):
		sample(root, player.get_animation(a), sec, 1.0, rig)
	if b and player.has_animation(b):
		sample(root, player.get_animation(b), sec, recipe.mix if mix < 0 else mix, rig)
	for i in recipe.bones.size():
		constrain(rig, i, recipe.bones[i])
	for chain in recipe.ik:
		var goal = root.get_node("Goals/" + chain.tip)
		goal.position = goals.get(chain.tip, goal.position)
		reach(rig, rig.find_bone(chain.tip), goal.position, chain, recipe.bones)
