@tool
extends Window
## Isolated motion desk. Draft history never dirties the edited scene.
const T = preload("take_transaction.gd")
const B = preload("take_builder.gd")
const D = preload("document.gd")
const K = preload("kernel.gd")
const Motion = preload("motion.gd")
const Ink = Color("7de2d1")
var host
var root
var model
var source
var draft
var undo = []
var redo = []
var meshes
var viewport
var subject
var camera
var curve_points = []
var fields = {}
var menus = {}
var flow_tint
var hits_note
var effects
var details
var timeline
var frame = 0.0
var playing = false
var caption
var name_field
var clip_field
var transfer_name
var transfer_clip
var transfer_map
var bones = []
var take_id
var tracks
var play
var version
var bounds
var yaw = 0.52
var zoom = 1.0
var pitch = 0.32


func row(parent):
	return host.row(parent)


func label_to(parent, title, tint = Color("dce5ef")):
	var lbl = Label.new()
	lbl.text = title
	lbl.add_theme_color_override("font_color",tint)
	lbl.add_theme_font_size_override("font_size",14)
	parent.add_child(lbl)
	return lbl


func btn(parent, text, tip, callback, hot = false):
	return host.button(parent,text,tip,callback,hot)


func menu(parent, id, choices, width = 90, callback = null):
	var ctl = OptionButton.new()
	ctl.custom_minimum_size.x = width
	ctl.fit_to_longest_item = false
	ctl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(ctl)
	menus[id] = ctl
	populate(id,choices)
	if callback != null:
		ctl.item_selected.connect(callback)
	return ctl


func populate(id,choices):
	var ctl = menus[id]
	var prior = ctl.text
	ctl.clear()
	for item in choices:
		ctl.add_item(item)
	ctl.select(maxi(0,choices.find(prior)) if choices else -1)


func spin(parent,id,value,low = -10000, high = 10000, step = 0.01):
	var f = host.field(parent,value,low,high,step if step>=1 else minf(step,.0001),88,id)
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fields[id] = f
	f.value_changed.connect(func(_value): literal(id))
	literal(id)
	return f


## SpinBox quantises on assignment. Showing 4 decimals must not silently
## alter other channels when a single axis or a different control changes.
func number(id):
	var f = fields[id]
	return f.get_meta("original") if f.has_meta("shown") and f.get_meta("shown")==f.value else f.value


func literal(id):
	var f = fields[id]
	f.tooltip_text = id+"  ·  "+JSON.stringify(number(id),"",false,true)
	f.get_line_edit().tooltip_text = f.tooltip_text


func show_number(id,value):
	var f = fields[id]
	f.set_value_no_signal(value)
	f.set_meta("original",value)
	f.set_meta("shown",f.value)
	literal(id)


func triple(parent,id,title):
	label_to(parent,title,Ink)
	var bar = row(parent)
	for i in ["X","Y","Z"]:
		label_to(bar,i)
		spin(bar,id+i,0)


func read(id):
	return [number(id+"X"),number(id+"Y"),number(id+"Z")]


func put(id,xyz):
	for i in 3:
		show_number(id+["X","Y","Z"][i],xyz[i])


func opening(ui):
	host = ui
	root = EditorInterface.get_edited_scene_root()
	model = host.active
	var pair = D.read(root,model)
	if pair.has("error") or not D.consistent(pair.node,pair.doc):
		host.notify_user("Open a clean Forge model to animate.",true)
		queue_free()
		return
	version = history_version()
	source = str(pair.node.mesh.get_instance_id())
	meshes = B.split(pair.doc)
	bounds = pair.node.mesh.get_aabb()
	draft = B.defaults()
	var last = T.snapshots(root,model)
	for prev in last:
		if prev.visible:
			var r = prev.get_meta(B.META).duplicate(true)
			if not B.normalize(r,meshes):
				draft = r
			break
	B.normalize(draft,meshes)
	title = "FORGE    /    Motion    ·    " + model
	transient = true
	exclusive = true
	close_requested.connect(queue_free)
	var shell = PanelContainer.new()
	shell.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg = StyleBoxFlat.new()
	bg.bg_color = Color("222a34")
	shell.add_theme_stylebox_override("panel",bg)
	add_child(shell)
	var margin = MarginContainer.new()
	for edge in ["top","bottom","left","right"]:
		margin.add_theme_constant_override("margin_"+edge,12)
	shell.add_child(margin)
	var body = VBoxContainer.new()
	body.add_theme_constant_override("separation",8)
	margin.add_child(body)
	var bar = row(body)
	var heading = label_to(bar,"MOTION    /    " + model,Ink)
	heading.clip_text = true
	heading.custom_minimum_size.x = 195
	heading.tooltip_text = model
	btn(bar,"Undo","Undo a draft action.",func(): rewind(undo,redo))
	btn(bar,"Redo","Redo a draft action.",func(): rewind(redo,undo))
	host.spacer(bar)
	label_to(bar,"New take")
	take_id = LineEdit.new()
	take_id.text = host.next_id("Take",root.get_children().map(func(n): return str(n.name)))
	take_id.custom_minimum_size.x = 150
	bar.add_child(take_id)
	btn(bar,"Add to scene","Preserve original and previous takes, hide them, add editable animation. Ctrl+Z reverses.",commit,true)
	var main = row(body)
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var screen = SubViewportContainer.new()
	screen.stretch = true
	screen.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	screen.size_flags_vertical = Control.SIZE_EXPAND_FILL
	screen.gui_input.connect(orbit)
	screen.tooltip_text = "Drag to orbit · scroll to zoom"
	main.add_child(screen)
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_2X
	screen.add_child(viewport)
	camera = B.add(viewport,Camera3D.new(),"Preview")
	camera.fov = 40
	var environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("171f28")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("becce3")
	environment.ambient_light_energy = 0.55
	camera.environment = environment
	var key = B.add(viewport,DirectionalLight3D.new(),"Key")
	key.rotation_degrees = Vector3(-35,-40,0)
	key.light_energy = 1.4
	var edge = B.add(viewport,DirectionalLight3D.new(),"Rim")
	edge.rotation_degrees = Vector3(15,152,0)
	edge.light_color = Color("a4ddff")
	edge.light_energy = 0.85
	var right = VBoxContainer.new()
	right.custom_minimum_size.x = 408
	main.add_child(right)
	bar = row(right)
	label_to(bar,"Bone",Ink)
	menu(bar,"bone",[],125,func(_i): reflect())
	var tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(tabs)
	keys_tab(page(tabs,"Keys"))
	rig_tab(page(tabs,"Rig"))
	mix_tab(page(tabs,"Clips"))
	panel_tab(page(tabs,"Panel"))
	flow_tab(page(tabs,"FX"))
	tracks = Control.new()
	tracks.custom_minimum_size.y = 56
	tracks.draw.connect(draw_curve)
	tracks.gui_input.connect(seek_input)
	body.add_child(tracks)
	bar = row(body)
	play = btn(bar,"Play","Play the active clip + overlay at clip rate.",toggle,true)
	play.custom_minimum_size.x = 75
	btn(bar,"‹","Previous frame",func(): seek(round(frame)-1))
	btn(bar,"›","Next frame",func(): seek(round(frame)+1))
	timeline = HSlider.new()
	timeline.step = 1
	timeline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline.value_changed.connect(seek)
	bar.add_child(timeline)
	caption = label_to(bar,"")
	caption.custom_minimum_size.x = 124
	details = label_to(body,"")
	details.clip_text = true
	var extent = EditorInterface.get_base_control().get_viewport_rect().size
	popup_centered(Vector2i(minf(extent.x-64,1160),minf(extent.y-96,725)))
	rebuild()
	if host.part in bones:
		menus.bone.select(bones.find(host.part))
		reflect()
	notice("Drag to orbit. Set the current frame and XYZ, then Key. Try a motion preset in Clips.")


func page(tabs,id):
	var scroll = ScrollContainer.new()
	scroll.name = id
	tabs.add_child(scroll)
	var v = VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation",8)
	scroll.add_child(v)
	return v


func panel_tab(v):
	label_to(v,"Fracture   ·   shell or solid", Ink)
	var bar = row(v)
	menu(bar,"panel",meshes.keys(),120)
	menu(bar,"material",["wood","clay","glass","rubber"])
	menu(bar,"support",["bottom","top","sides"])
	bar = row(v)
	btn(bar,"Contact here","Record at this frame. Scrub or Play to see the response.",record_hit.bind("add"),true)
	btn(bar,"Apply","Keep recorded contacts and replace panel settings.",record_hit.bind("edit"))
	btn(bar,"Clear","Remove all panel events.",record_hit.bind("clear"))
	btn(bar,"Disable","Remove the panel response from this draft.",record_hit.bind("off"))
	bar = row(v)
	label_to(bar,"On contact")
	menu(bar,"contact_fx",["dust","spray","none"])
	bar=row(v)
	label_to(bar,"Cut")
	menu(bar,"cut",["shell","volume"])
	label_to(bar,"Contact")
	menu(bar,"collision",["floor","debris"])
	for pair in [["Cells",48,8,96,1,"Seed",137,0,2147483647,1],
		["Radius",0.24,0.02,2,0.01,"Tough",1,0.02,100,0.01],
		["Flex",0.025,0,1,0.001,"Dent",0.045,0,1,0.001],
		["Bounce",0.18,0,1,0.01,"Gravity",9.81,0.1,50,0.01]]:
		bar = row(v)
		for j in [0,5]:
			label_to(bar,pair[j])
			spin(bar,pair[j],pair[j+1],pair[j+2],pair[j+3],pair[j+4])
	bar = row(v)
	label_to(bar,"Floor Y")
	spin(bar,"Floor",0)
	btn(bar,"Base","Set the ground plane to the part’s lowest point.",panel_floor)
	menus.panel.item_selected.connect(func(_i):panel_floor())
	panel_floor()
	label_to(v,"Contact   ·   u, v from lower left   /   strength", Ink)
	bar = row(v)
	spin(bar,"U",0.35,0,1)
	spin(bar,"V",0.62,0,1)
	spin(bar,"Force",1.4,0.01,8)
	hits_note = label_to(v,"")
	hits_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	menus.material.item_selected.connect(func(_i):
		var soft = menus.material.text=="rubber"
		show_number("Flex",0.1 if soft else 0.025)
		show_number("Dent",0 if soft else 0.045))


func panel_floor():
	if meshes.has(menus.panel.text):
		show_number("Floor",meshes[menus.panel.text].get_aabb().position.y)


func record_hit(action):
	if action=="off":
		edit({}, "panel")
		return
	var cfg = {"part":menus.panel.text,"cut":menus.cut.text,"collision":menus.collision.text,"contact_fx":menus.contact_fx.text,"support":menus.support.text,"material":menus.material.text}
	for k in ["Cells","Seed","Tough","Radius","Bounce","Gravity","Dent","Flex"]:
		cfg[{"Cells":"count","Tough":"toughness","Bounce":"rebound"}.get(k,k.to_lower())]=number(k)
	cfg.floor_y=number("Floor")
	cfg.hits = [] if action=="clear" else draft.get("panel",{}).get("hits",[]).duplicate(true)
	if action=="add":
		cfg.hits.append({"frame":round(frame),"u":number("U"),"v":number("V"),"force":number("Force")})
	edit({"panel":cfg})


func flow_tab(v):
	var bar = row(v)
	menu(bar,"layer",["New layer"],118,func(_i): load_flow())
	menu(bar,"kind",B.Effects.Flow.TYPES)
	bar = row(v)
	label_to(bar,"Count")
	spin(bar,"Count",96,1,2048,1)
	label_to(bar,"Radius")
	spin(bar,"Spread",0.2,0,100)
	bar = row(v)
	menu(bar,"spawn",["Continuous","Burst"],130)
	btn(bar,"Apply layer","Create or update a seeded particle layer.",update_flow.bind(true),true)
	btn(bar,"Delete","Remove selected layer.",update_flow.bind(false))
	triple(v,"Origin","Emitter  ·  model XYZ")
	triple(v,"Wind","Wind  ·  XYZ per second")
	put("Wind",[0.18,0,0])
	bar = row(v)
	label_to(bar,"Swirl")
	spin(bar,"Swirl",0.1,-20,20)
	label_to(bar,"Start (s)")
	spin(bar,"StartSec",0,0,36000)
	label_to(v,"Appearance   ·   per-layer controls",Ink)
	for pair in [["Life",2,.05,120,.01,"Size",.25,.001,100,.001],
		["Speed",.45,0,100,.01,"Opacity",.25,0,1,.01]]:
		bar = row(v)
		for j in [0,5]:
			label_to(bar,pair[j])
			spin(bar,pair[j],pair[j+1],pair[j+2],pair[j+3],pair[j+4])
	bar = row(v)
	label_to(bar,"Floor Y")
	spin(bar,"FlowFloor",-100)
	label_to(bar,"Seed")
	spin(bar,"FlowSeed",137,0,2147483647,1)
	bar = row(v)
	label_to(bar,"Tint")
	flow_tint = text_box(bar,"RRGGBB","Hex colour; intensity is controlled by opacity.")
	btn(bar,"Style defaults","Reset the look without changing the wind or emitter.",flow_style)
	menus.kind.item_selected.connect(func(_i):flow_style())
	flow_style()
	label_to(v,"Select New layer to stack up to eight effects.")


func appearance(f):
	show_number("Life",f.life)
	show_number("Size",f.size)
	show_number("Speed",f.speed)
	show_number("Opacity",f.opacity)
	flow_tint.text = f.color


func flow_style():
	var r = {"flows":[{"kind":menus.kind.text}]}
	if not B.response(r,{}):
		appearance(r.flows[0])


func load_flow():
	var i = menus.layer.selected-1
	if i<0:
		return
	var f = draft.flows[i]
	menus.kind.select(B.Effects.Flow.TYPES.find(f.kind))
	menus.spawn.select(1 if f.burst else 0)
	appearance(f)
	show_number("FlowFloor",f.floor_y)
	show_number("FlowSeed",f.seed)
	show_number("Count",f.count)
	show_number("Spread",f.radius)
	show_number("Swirl",f.swirl)
	show_number("StartSec",f.start)
	put("Origin",f.origin)
	put("Wind",f.wind)


func update_flow(apply):
	var layers = draft.get("flows",[]).duplicate(true)
	var i = menus.layer.selected-1
	if apply:
		var f = {"kind":menus.kind.text,"count":int(number("Count")),"wind":read("Wind"),
			"origin":read("Origin"),"radius":number("Spread"),"swirl":number("Swirl"),
			"start":number("StartSec"),"burst":menus.spawn.selected==1,
			"life":number("Life"),"speed":number("Speed"),"size":number("Size"),
			"opacity":number("Opacity"),"color":flow_tint.text.strip_edges(),
			"floor_y":number("FlowFloor"),"seed":int(number("FlowSeed"))}
		if i >= 0:
			if layers[i].kind == f.kind:
				f.merge(layers[i])
			layers[i] = f
		else:
			layers.append(f)
			i = layers.size()-1
	elif i>=0:
		layers.remove_at(i)
		i = -1
	if edit({"flows":layers}):
		menus.layer.select(i+1)
		load_flow()


func reflect_effects():
	var p = draft.get("panel")
	if p:
		menus.panel.select(meshes.keys().find(p.part))
		menus.cut.select(["shell","volume"].find(p.get("cut","shell")))
		menus.collision.select(["floor","debris"].find(p.get("collision","floor")))
		menus.contact_fx.select(["dust","spray","none"].find(p.get("contact_fx","none")))
		menus.support.select(["bottom","top","sides"].find(p.support))
		menus.material.select(["wood","clay","glass","rubber"].find(p.material))
		show_number("Floor",p.floor_y)
		show_number("Cells",p.count)
		show_number("Seed",p.seed)
		show_number("Tough",p.toughness)
		show_number("Bounce",p.rebound)
		show_number("Gravity",p.gravity)
		show_number("Dent",p.dent)
		show_number("Flex",p.flex)
		show_number("Radius",p.radius)
	hits_note.text = ("Recorded frames: "+str(p.hits.map(func(h):return h.frame))) if p else "No response yet. Record and press Play."
	var list = ["New layer"]
	for f in draft.get("flows",[]):
		list.append("%d  ·  %s" % [list.size(),f.kind])
	populate("layer",list)
	load_flow()


func keys_tab(v):
	var bar = row(v)
	menu(bar,"channel",["rotate","translate","scale","target"],90,func(_i): reflect_key())
	menu(bar,"curve",["linear","cubic","step"])
	triple(v,"Key","Key values  ·  degrees / offsets / scale / IK goal")
	bar = row(v)
	btn(bar,"Key","Insert or replace at this frame. Interpolation applies to the whole track.",key_at.bind(true),true)
	btn(bar,"Remove","Delete the key under the playhead.",key_at.bind(false))
	btn(bar,"Previous","Jump to previous key.",jump.bind(-1))
	btn(bar,"Next","Jump to next key.",jump.bind(1))
	label_to(v,"Curve   ·   X coral    Y mint    Z sky",Ink)
	label_to(v,"Edit the active clip. Rotation uses local XYZ°;\ntranslation is relative to the rest pose.\nFor target keys add an IK goal on Rig first.")


func rig_tab(v):
	var bar = row(v)
	label_to(bar,"Parent")
	menu(bar,"parent",[])
	triple(v,"Pivot","Joint pivot  ·  model space")
	triple(v,"Min","Minimum FK / IK angle  ·  XYZ°")
	triple(v,"Max","Maximum FK / IK angle  ·  XYZ°")
	btn(v,"Set joint","Store pivot, parent and angular limits.",assign_joint,true)
	bar = row(v)
	name_field = LineEdit.new()
	name_field.placeholder_text = "Unique name"
	name_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(name_field)
	btn(bar,"Add bone","Create a named joint at the pivot above.",assign_joint.bind(true))
	label_to(v,"Skin  ·  bind a part to the selected bone",Ink)
	bar = row(v)
	menu(bar,"part",meshes.keys(),120,func(_i): reflect_bind())
	menu(bar,"second",[])
	bar = row(v)
	menu(bar,"weight",["Constant","x","y","z","Chain"],94)
	spin(bar,"Weight",0.5,0,1)
	spin(bar,"Reach",0.15,0.0001,1000,0.001)
	bar = row(v)
	label_to(bar,"Gradient")
	spin(bar,"Start",0)
	spin(bar,"End",1)
	btn(v,"Bind part","Chain uses Reach along the path from the current bone to its selected descendant. Or choose constant weight / XYZ gradient.",bind_part,true)
	triple(v,"Goal","IK target  ·  tip is the current child bone")
	bar = row(v)
	label_to(bar,"Links")
	spin(bar,"Links",2,1,16,1)
	label_to(bar,"IK weight")
	spin(bar,"Strength",1,0,1)
	bar = row(v)
	label_to(bar,"Iterations")
	spin(bar,"Iterations",10,1,32,1)
	menu(bar,"bend",["Free","Pole · 2 links"],120)
	triple(v,"Pole","Bend guide  ·  model-space point")
	bar = row(v)
	btn(bar,"Set goal","Solve from FK toward the goal at each frame.",set_goal.bind(true),true)
	btn(bar,"Remove IK","Use FK only. Delete target keys first.",set_goal.bind(false))


func mix_tab(v):
	var bar = row(v)
	label_to(bar,"Active")
	menu(bar,"clip",[],118,use_clip)
	bar = row(v)
	clip_field = LineEdit.new()
	clip_field.placeholder_text = "New clip name"
	clip_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(clip_field)
	btn(bar,"New clip","Key a new clip before switching to another.",func(): edit({"active":clip_field.text}))
	bar = row(v)
	label_to(bar,"Overlay")
	menu(bar,"overlay",[])
	spin(bar,"Mix",0.5,0,1)
	bar = row(v)
	label_to(bar,"Frames")
	spin(bar,"Length",48,1,36000,1)
	label_to(bar,"FPS")
	spin(bar,"FPS",24,1,120,1)
	menu(bar,"loop",["Loop","Once"],80)
	btn(v,"Apply timing and mix","Blends only matching keyed channels; unkeyed channels are preserved.",mix_settings,true)
	label_to(v,"Starter tracks  ·  selected bone",Ink)
	bar = row(v)
	btn(bar,"Sway","Replace rotation track on active bone with a looping arc.",preset.bind("rotate"))
	btn(bar,"Float","Replace translation track with a floating motion.",preset.bind("translate"))
	btn(bar,"Breathe","Replace scale track with a subtle swell.",preset.bind("scale"))


	label_to(v,"Transfer an authored clip  ·  same scene",Ink)
	bar = row(v)
	menu(bar,"source_take",T.source_options(root),118)
	transfer_clip = text_box(bar,"Active clip","Source clip. Leave blank for the active one.")
	transfer_name = text_box(v,"New clip name","Destination clip. Existing keys are preserved.")
	transfer_map = text_box(v,"Hip=Pelvis, Knee=Elbow","Optional source=target pairs for renamed joints. Parent chains must match.")
	btn(v,"Transfer clip","Adapt offsets, IK goals and timing. The new clip is editable and can be undone.",copy_motion,true)


func text_box(parent,placeholder,tip):
	var box = LineEdit.new()
	box.placeholder_text = placeholder
	box.tooltip_text = tip
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	return box


func copy_motion():
	var request = {"take":menus.source_take.text,"name":transfer_name.text.strip_edges(),"remap":{}}
	if transfer_clip.text.strip_edges():
		request.clip = transfer_clip.text.strip_edges()
	for entry in transfer_map.text.split(",",false):
		var pair = entry.split("=")
		if pair.size()!=2 or request.remap.has(pair[0].strip_edges()):
			notice("Use unique source=destination pairs, separated by commas.",true)
			return
		request.remap[pair[0].strip_edges()] = pair[1].strip_edges()
	var copied = T.transfer(root,request,draft)
	if copied.has("error"):
		notice(copied.hint,true)
		return
	edit(copied)


func use_clip(_i):
	edit({"active":menus.clip.text})


func mix_settings():
	edit({"fps":int(number("FPS")),"frames":int(number("Length")),"mix":number("Mix"),
		"overlay":"" if menus.overlay.selected == 0 else menus.overlay.text,"loop":menus.loop.selected == 0})


func assign_joint(add = false):
	var items = draft.bones.duplicate(true)
	var id = name_field.text if add else menus.bone.text
	var b = {"name":id,"pivot":read("Pivot"),"min_deg":read("Min"),"max_deg":read("Max")}
	if menus.parent.selected > 0:
		b.parent = menus.parent.text
	if add:
		items.append(b)
	else:
		items[menus.bone.selected] = b
	if edit({"bones":items}):
		menus.bone.select(bones.find(id))
		reflect()


func bind_part():
	var b = {"part":menus.part.text,"bone":menus.bone.text}
	if menus.second.selected > 0:
		b.second = menus.second.text
		if menus.weight.selected == 0:
			b.weight = number("Weight")
		elif menus.weight.selected == 4:
			b.envelope = number("Reach")
		else:
			b.merge({"axis":menus.weight.text,"start":number("Start"),"end":number("End")})
	var items = draft.bindings.filter(func(x): return x.part != b.part)
	items.append(b)
	edit({"bindings":items})


func set_goal(add):
	var items = draft.ik.filter(func(x): return x.tip != menus.bone.text)
	if add:
		var goal = {"tip":menus.bone.text,"target":read("Goal"),"weight":number("Strength"),
			"links":int(number("Links")),"iterations":int(number("Iterations"))}
		if menus.bend.selected==1:
			goal.pole = read("Pole")
		items.append(goal)
	edit({"ik":items})


func matches(key):
	return key.bone == menus.bone.text and key.clip == draft.active and key.channel == menus.channel.text


func key_at(add):
	var keys = draft.keys.duplicate(true).filter(func(k): return not (matches(k) and k.frame == round(frame)))
	if add:
		for key in keys:
			if matches(key):
				key.curve = menus.curve.text
		keys.append({"bone":menus.bone.text,"clip":draft.active,"curve":menus.curve.text,
			"channel":menus.channel.text,"xyz":read("Key"),"frame":int(round(frame))})
	edit({"keys":keys})


func preset(channel):
	if draft.frames < 4:
		notice("Use a clip of at least four frames.",true)
		return
	menus.channel.select(["rotate","translate","scale"].find(channel))
	var keys = draft.keys.filter(func(k): return not matches(k))
	for i in 5:
		var s = sin(i*PI*0.5)
		var value = {"rotate":[0,25*s,8*s],"translate":[0,bounds.size.length()*0.13*s,0],"scale":[1,1+s*0.09,1]}[channel]
		keys.append({"bone":menus.bone.text,"clip":draft.active,"curve":"cubic","channel":channel,
			"xyz":value,"frame":int(round(i*draft.frames/4.0))})
	if edit({"keys":keys}) and not playing:
		toggle()


func jump(direction):
	var next = draft.frames if direction > 0 else 0
	for k in draft.keys:
		if matches(k) and (k.frame-frame)*direction > 0 and (k.frame-next)*direction <= 0:
			next = k.frame
	seek(next)


func edit(changes,drop = ""):
	var next = draft.duplicate(true)
	if drop:
		next.erase(drop)
	next.merge(changes,true)
	var error = B.normalize(next,meshes)
	if error:
		notice(error,true)
		return false
	undo.append(draft)
	if undo.size() > 40:
		undo.pop_front()
	redo.clear()
	draft = next
	rebuild()
	notice("Draft only  ·  %s  ·  %d keys, %d joints, %d IK goals. Add to scene to keep it." % [draft.active,draft.keys.size(),bones.size(),draft.ik.size()])
	return true


func rewind(from, to):
	if not from:
		return
	to.append(draft)
	draft = from.pop_back()
	rebuild()
	notice("Draft restored.")


func rebuild():
	if is_instance_valid(subject):
		subject.free()
	subject = B.build(meshes,draft)
	viewport.add_child(subject)
	effects = B.Effects.new(subject,draft)
	reflect_effects()
	bones = draft.bones.map(func(b): return b.name)
	populate("bone",bones)
	populate("second",["Rigid"]+bones)
	var clips = Array(subject.get_node("AnimationPlayer").get_animation_list())
	populate("clip",clips)
	menus.clip.select(clips.find(draft.active))
	populate("overlay",["Off"]+clips)
	menus.overlay.select(clips.find(draft.overlay)+1)
	show_number("Mix",draft.mix)
	show_number("FPS",draft.fps)
	show_number("Length",draft.frames)
	menus.loop.select(0 if draft.loop else 1)
	timeline.max_value = draft.frames
	reflect()
	frame = minf(frame,float(draft.frames))
	update_pose()
	frame_camera()


func reflect():
	var spec = draft.bones[menus.bone.selected]
	populate("parent",["Root"]+bones.filter(func(b): return b != spec.name))
	var index = 0
	if spec.get("parent",""):
		index = (["Root"]+bones.filter(func(b): return b != spec.name)).find(spec.parent)
	menus.parent.select(index)
	put("Pivot",spec.pivot)
	put("Min",spec.get("min_deg",[-180,-180,-180]))
	put("Max",spec.get("max_deg",[180,180,180]))
	put("Goal",spec.pivot)
	show_number("Links",2)
	show_number("Strength",1)
	show_number("Iterations",10)
	menus.bend.select(0)
	put("Pole",[spec.pivot[0]+1,spec.pivot[1],spec.pivot[2]])
	for chain in draft.ik:
		if chain.tip == spec.name:
			put("Goal",chain.target)
			show_number("Links",chain.links)
			show_number("Strength",chain.weight)
			show_number("Iterations",chain.iterations)
			if chain.has("pole"):
				put("Pole",chain.pole)
				menus.bend.select(1)
	if meshes.has(spec.name):
		menus.part.select(meshes.keys().find(spec.name))
	reflect_bind()
	reflect_key()


func reflect_bind():
	menus.second.select(0)
	menus.weight.select(0)
	for b in draft.bindings:
		if b.part == menus.part.text:
			menus.second.select(bones.find(b.get("second",""))+1)
			show_number("Weight",b.get("weight",0.5))
			show_number("Start",b.get("start",0.0))
			show_number("End",b.get("end",1.0))
			show_number("Reach",b.get("envelope",.15))
			menus.weight.select(4 if b.has("envelope") else ["x","y","z"].find(b.get("axis",""))+1)


func value_at_time(time_frame):

	var channel = menus.channel.text
	var xyz = [1,1,1] if channel == "scale" else [0,0,0]
	if channel == "target":
		xyz = read("Goal")
	var anim = subject.get_node("AnimationPlayer").get_animation(draft.active)
	var rig = subject.get_node("Rig")
	var bone = menus.bone.text
	var t = time_frame/draft.fps
	var path = NodePath("Goals/"+bone if channel == "target" else "Rig:"+bone)
	var kind = {"target":1,"translate":1,"rotate":2,"scale":3}[channel]
	var i = anim.find_track(path,kind)
	if i >= 0:
		match channel:
			"rotate":
				xyz = K.xyz(anim.rotation_track_interpolate(i,t).get_euler()*(180/PI))
			"translate":
				xyz = K.xyz(anim.position_track_interpolate(i,t)-rig.get_bone_rest(rig.find_bone(bone)).origin)
			"scale":
				xyz = K.xyz(anim.scale_track_interpolate(i,t))
			"target":
				xyz = K.xyz(anim.position_track_interpolate(i,t))
		if time_frame == frame:
			menus.curve.select([1,2,0].find(anim.track_get_interpolation_type(i)))
	return xyz


func reflect_key():
	tracks.queue_redraw()
	var xyz = value_at_time(frame)
	curve_points.clear()
	for i in 129:
		curve_points.append(value_at_time(i*draft.frames/128.0))
	for key in draft.keys:
		if matches(key) and key.frame == round(frame):
			xyz = key.xyz
	put("Key",xyz)


func draw_curve():
	var width = tracks.size.x
	tracks.draw_rect(Rect2(0,0,width,56),Color("151d26"))
	var keys = draft.keys.filter(matches)
	keys.sort_custom(func(a,b): return a.frame < b.frame)
	var span = 0.0001
	for point in curve_points:
		for n in point:
			span = maxf(span,absf(n))
	for i in 3:
		var col = [Color("ec8977"),Ink,Color("77abef")][i]
		var line = PackedVector2Array()
		for j in curve_points.size():
			line.append(Vector2(width*j/128.0,28-curve_points[j][i]*22.0/span))
		if keys and line.size() > 1:
			tracks.draw_polyline(line,col,1.3,true)
		for k in keys:
			var p = Vector2(width*k.frame/draft.frames,28-k.xyz[i]*22.0/span)
			tracks.draw_circle(p,3,col)
	var x = width*frame/draft.frames
	tracks.draw_line(Vector2(x,0),Vector2(x,56),Color.WHITE,1.5)


func orbit(event):
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		yaw -= event.relative.x*0.008
		pitch = clampf(pitch+event.relative.y*0.008,-1.45,1.45)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
			zoom = clampf(zoom*(0.9 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1),0.05,16)
	frame_camera()


func frame_camera():
	var center = bounds.get_center()
	camera.position = center + Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*maxf(bounds.size.length(),0.05)*1.62*zoom
	camera.look_at(center)


func seek_input(event):
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		seek(round(event.position.x/tracks.size.x*draft.frames))


func seek(value):
	playing = false
	play.text = "Play"
	frame = clampf(value,0,draft.frames)
	update_pose()
	reflect_key()


func toggle():
	playing = not playing
	if playing and frame >= draft.frames:
		frame = 0.0
	play.text = "Pause" if playing else "Play"
	if not playing:
		seek(round(frame))


func _process(delta):
	if playing and visible:
		frame += delta*draft.fps
		if frame >= draft.frames:
			if not draft.loop:
				seek(draft.frames)
				return
			frame = fposmod(frame,draft.frames)
		update_pose()


func update_pose():
	Motion.pose(subject,draft,frame)
	effects.sample(frame)
	timeline.set_value_no_signal(round(frame))
	caption.text = "%d / %d  ·  %dfps" % [round(frame),draft.frames,draft.fps]
	tracks.queue_redraw()


func history_version():
	var m = EditorInterface.get_editor_undo_redo()
	var stack = m.get_history_undo_redo(m.get_object_history_id(root))
	return stack.get_version() if stack else -1


func commit():
	if not is_instance_valid(root) or EditorInterface.get_edited_scene_root() != root or history_version() != version:
		notice("Scene changed. Reopen Motion before adding a take.",true)
		return
	var tx = T.new()
	var result = tx.prepare(root,{"take":take_id.text,"recipe":draft,"model":model,"source_id":source,"dry_run":false})
	if result.has("error"):
		notice(result.hint,true)
		return
	tx.commit("Forge Motion: "+take_id.text,true,true)
	host.notify_user("Added "+take_id.text+". Previous sources hidden, not removed. Save scene or Ctrl+Z.")
	queue_free()


func notice(msg,warning = false):
	details.text = msg
	details.tooltip_text = msg
	details.add_theme_color_override("font_color",Color("ffa498") if warning else Ink)
