extends CanvasLayer
var wave:CageWaterSurface3D
var cam:Camera3D
var status:Label
var time_to_status:=0.
func text_(ru:String,en:String)->String:return ru if TranslationServer.get_locale().begins_with("ru") else en
func _ready()->void:
	wave=get_parent().get_node("Cove water");cam=get_parent().get_node("Camera");var panel:=PanelContainer.new();panel.position=Vector2(16,16);add_child(panel)
	var sty:=StyleBoxFlat.new();sty.bg_color=Color("#192b2eec");sty.set_corner_radius_all(8);sty.content_margin_left=12;sty.content_margin_top=8;sty.content_margin_right=12;sty.content_margin_bottom=8;panel.add_theme_stylebox_override("panel",sty)
	var v:=VBoxContainer.new();panel.add_child(v);var title:=Label.new();title.text=text_("Фонарная пристань","Lantern Quay");title.add_theme_font_size_override("font_size",19);v.add_child(title)
	var row:=HBoxContainer.new();v.add_child(row);var choices:=OptionButton.new()
	for t in [text_("Спокойный залив","Calm cove"),text_("Гавань","Harbor ripple"),text_("Волнение","Choppy water")]:choices.add_item(t)
	row.add_child(choices);choices.item_selected.connect(wave.set_wave_preset)
	var shift:=CheckButton.new();shift.text=text_("Маяк за кадром","Beacon off screen");shift.toggled.connect(func(on:bool):cam.rotation.x=-.44 if on else -.18);row.add_child(shift)
	var source:=CheckButton.new();source.text=text_("Маяк","Beacon");source.button_pressed=true;source.toggled.connect(func(on:bool):get_parent().get_node("Harbor light").visible=on);row.add_child(source)
	var actions:=HBoxContainer.new();v.add_child(actions);var opt:=Button.new();opt.text=text_("Графика · F10","Graphics · F10");actions.add_child(opt);opt.pressed.connect(CageGraphicsSettings.open_menu)
	var back:=Button.new();back.text=text_("← Мастерская","← Workshop");actions.add_child(back);back.pressed.connect(func():get_tree().change_scene_to_file("res://chart_room.tscn"))
	status=Label.new();v.add_child(status)
func _process(dt:float)->void:
	time_to_status-=dt
	if time_to_status>0:return
	time_to_status=.35
	var s:Dictionary=CageGraphicsSettings.get_status().runtime
	var actual:=str(s.get("backend","raster"))
	if s.get("camera_color_composed",false):
		var size:Vector2i=s.get("trace_size",Vector2i.ZERO)
		actual="Vulkan RT · %d×%d"%[size.x,size.y]
		if str(s.get("backend","")).begins_with("software"):actual+=text_(" (программный тест)", " (software lab)")
	elif actual=="raster_probe_reflections":actual=text_("Растр + пробы (не RT)", "Raster + probes (not RT)")
	else:actual=text_("Растр","Raster")
	status.text=actual+" · %d FPS"%Engine.get_frames_per_second()
