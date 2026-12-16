extends SceneTree
# Extract evaluated, named polygon shells to inspect fitted assembly seams,
# without merging part identities into material surfaces like GLB.
const K = preload("res://addons/cage_forge/kernel.gd")


func _init():
	var args = OS.get_cmdline_user_args()
	var root_ = load(args[0]).instantiate()
	var n = root_.find_child("*", true, false)
	var doc = n.mesh.get_meta(K.KEY)
	assert(K.valid(doc))
	var shells = []
	for s in K.evaluate(doc).shells:
		shells.append({"part": s.part, "v": s.shell.v.map(K.xyz), "f": s.shell.f})
	var file = FileAccess.open(args[1], FileAccess.WRITE)
	file.store_string(JSON.stringify(shells))
	file.close()
	root_.free()
	quit()
