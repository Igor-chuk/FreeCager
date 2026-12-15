extends CanvasLayer
var state:Label
var buttons:Array[Button]=[]
var timer:=0.
func text_(ru:String,en:String)->String:return ru if TranslationServer.get_locale().begins_with("ru") else en
func choose(idx:int)->void:
	CageGraphicsSettings.set_reflections_policy(CageGraphicsSettings.OFF if idx==0 else CageGraphicsSettings.ON)
	CageGraphicsSettings.set_path_policy(CageGraphicsSettings.ON if idx==2 else CageGraphicsSettings.OFF)
	var scene:=get_tree().current_scene
	if is_instance_valid(scene):
		if idx==3:scene.set_meta("_cage_scene_trace",3)
		elif scene.has_meta("_cage_scene_trace"):scene.remove_meta("_cage_scene_trace")
	for i in buttons.size():buttons[i].set_pressed_no_signal(i==idx)
func _ready()->void:
	var box:=PanelContainer.new();var sty:=StyleBoxFlat.new();sty.bg_color=Color("#182a2bed");sty.set_corner_radius_all(8);sty.content_margin_left=15;sty.content_margin_right=15;sty.content_margin_top=9;sty.content_margin_bottom=10;sty.border_width_top=2;sty.border_color=Color("#cba467");box.add_theme_stylebox_override("panel",sty);box.position=Vector2(16,16);add_child(box)
	var v:=VBoxContainer.new();box.add_child(v)
	var title:=Label.new();title.add_theme_font_size_override("font_size",19);title.text=text_("Комната картографа","The Cartographer's Room");v.add_child(title)
	var row:=HBoxContainer.new();v.add_child(row)
	for label in [text_("1  Растр","1  Raster"),text_("2  Зеркала","2  Mirrors"),text_("3  Трассировка путей","3  Path tracing"),text_("4  Лучи","4  Ray tracing")]:
		var b:=Button.new();b.text=label;b.toggle_mode=true;b.pressed.connect(choose.bind(buttons.size()));row.add_child(b);buttons.append(b)
	var player:=Button.new();player.text=text_("Графика игрока · F10","Player graphics · F10");player.pressed.connect(CageGraphicsSettings.open_menu);v.add_child(player)
	var shore:=Button.new();shore.text=text_("На причал →","Visit waterfront →");shore.pressed.connect(func():get_tree().change_scene_to_file("res://waterfront.tscn"));v.add_child(shore)
	state=Label.new();state.add_theme_font_size_override("font_size",13);state.add_theme_color_override("font_color",Color("#cfdbd7"));v.add_child(state)
	for i in buttons.size():buttons[i].set_pressed_no_signal(false)
func _process(dt:float)->void:
	timer-=dt
	if timer>0:return
	timer=.20
	var p=CageGraphicsSettings.get_path_policy();var r=CageGraphicsSettings.get_reflections_policy();var chosen:=2 if p!=0 else (3 if r!=0 and get_tree().current_scene.get_meta("_cage_scene_trace",0)==3 else (1 if r!=0 else 0));for i in buttons.size():buttons[i].set_pressed_no_signal(i==chosen)
	var driver:=get_tree().get_first_node_in_group("_cage_live_rendering");var info:Dictionary=driver.get_status() if driver else {}
	var actual:=text_("Обычный рендер","Standard raster")
	if info.get("camera_color_composed",false):
		var size:Vector2i=info.get("trace_size",Vector2i.ZERO)
		var route:=str(info.get("backend",""))
		var mode:=text_("Пути","Path tracing") if int(info.get("scope",0))==1 else ("RT" if int(info.get("scope",0))==3 else text_("Зеркала","Mirrors"))
		var backend:=text_("GPU Compute","GPU compute") if route.contains("compute") else "Vulkan RT"
		actual=mode+" · "+backend+(" (software)" if route.begins_with("software") else "")+" · %d×%d"%[size.x,size.y]
	elif info.get("backend","")=="raster_probe_reflections":actual=text_("Растровые пробы · аппаратный RT недоступен","Raster probes · hardware RT unavailable")
	elif driver:actual=text_("Растр · ","Raster · ")+str(info.get("reason",""))
	state.text=actual+"   ·   %d FPS"%Engine.get_frames_per_second()
func _unhandled_key_input(e:InputEvent)->void:
	if e is InputEventKey and e.pressed and not e.echo and e.keycode in [KEY_1,KEY_2,KEY_3,KEY_4]:choose(e.keycode-KEY_1)
