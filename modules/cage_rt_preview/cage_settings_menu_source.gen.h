#pragma once
static constexpr char CAGE_PLAYER_MENU[] = R"cage(extends CanvasLayer
var panel:PanelContainer
var rt:OptionButton
var pt:OptionButton
var quality:OptionButton
var state:Label
var status:Label
var old_mouse:int
var _refresh:=0.
func tr2(ru:String,en:String)->String:return ru if TranslationServer.get_locale().begins_with("ru") else en
func open()->void:
	if visible and panel and panel.visible:return
	visible=true;panel.visible=true;old_mouse=Input.mouse_mode;Input.mouse_mode=Input.MOUSE_MODE_VISIBLE
	rt.select(CageGraphicsSettings.get_reflections_policy());pt.select(CageGraphicsSettings.get_path_policy());quality.select(0 if CageGraphicsSettings.uses_project_quality() else CageGraphicsSettings.get_quality()+1);rt.grab_focus();state.text=""
func close()->void:
	visible=false;panel.visible=false;Input.mouse_mode=old_mouse
func _input(e:InputEvent)->void:
	if e is InputEventKey and e.pressed and not e.echo and e.keycode==KEY_ESCAPE and visible:close();get_viewport().set_input_as_handled()
func _ready()->void:
	layer=120;visible=false
	var center:=CenterContainer.new();center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT);add_child(center)
	panel=PanelContainer.new();panel.visible=false;center.add_child(panel)
	var sty:=StyleBoxFlat.new();sty.bg_color=Color("#162328f5");sty.set_corner_radius_all(8);sty.content_margin_left=15.;sty.content_margin_right=15.;sty.content_margin_top=12.;sty.content_margin_bottom=12.;sty.border_width_top=3;sty.border_color=Color("#63bcb0");panel.add_theme_stylebox_override("panel",sty)
	var v:=VBoxContainer.new();panel.add_child(v)
	var title:=Label.new();title.text=tr2("Графика игры","Game graphics");title.add_theme_font_size_override("font_size",19);v.add_child(title)
	rt=_choice(v,tr2("Отражения зеркал и воды","Mirror and water reflections"),[tr2("Выкл.","Off"),tr2("Авто","Auto"),tr2("Вкл.","On")])
	pt=_choice(v,tr2("Трассировка путей сцены","Scene path tracing"),[tr2("Выкл.","Off"),tr2("Авто","Auto"),tr2("Вкл.","On")])
	quality=_choice(v,tr2("Качество трассировки","Tracing quality"),[tr2("Как в проекте","Project default"),tr2("Скорость · 50%","Performance · 50%"),tr2("Баланс · 67%","Balanced · 67%"),tr2("Высокое · 100%*","High · 100%*"),tr2("Кино · 100%*","Cinematic · 100%*")])
	rt.item_selected.connect(CageGraphicsSettings.set_reflections_policy);pt.item_selected.connect(CageGraphicsSettings.set_path_policy);quality.item_selected.connect(func(i:int):CageGraphicsSettings.set_quality(i-1))
	quality.tooltip_text=tr2("*До ≈2 млн лучей на кадр. Кино дольше накапливает свет. Фактическое разрешение ниже.", "*Up to ≈2 million rays per frame. Cinematic accumulates light longer. See actual resolution below.")
	status=Label.new();status.add_theme_font_size_override("font_size",14);v.add_child(status)
	state=Label.new();state.add_theme_font_size_override("font_size",14);v.add_child(state)
	var row:=HBoxContainer.new();v.add_child(row);var save:=Button.new();save.text=tr2("Сохранить","Save");row.add_child(save);save.pressed.connect(func():state.text=tr2("Сохранено","Saved") if CageGraphicsSettings.save_user_settings() else tr2("Не удалось сохранить","Save failed"))
	var exit:=Button.new();exit.text=tr2("Вернуться в игру","Back to game");exit.pressed.connect(close);row.add_child(exit)
func _choice(v:VBoxContainer,title:String,options:Array)->OptionButton:
	var lab:=Label.new();lab.text=title;v.add_child(lab);var b:=OptionButton.new()
	for t in options:b.add_item(t)
	v.add_child(b);return b
func _process(_dt:float)->void:
	if not visible:return
	_refresh-=_dt
	if _refresh>0.:return
	_refresh=.25
	var v:Dictionary=CageGraphicsSettings.get_status();var b:Dictionary=v.runtime
	var actual:=str(b.get("backend","raster"));var explanation:String=""
	if actual.ends_with("_path_view"):
		explanation=tr2("лучи Vulkan","Vulkan rays")
		if actual.begins_with("software"):explanation+=tr2(" (программный тест)"," (software lab)")
		var out:Vector2i=b.get("output_size",b.trace_size)
		explanation+=" · %d×%d → %d×%d"%[b.trace_size.x,b.trace_size.y,out.x,out.y]
		var render:Vector2i=b.get("compose_size",out)
		if render!=out:explanation+=tr2(" (3D %d×%d)"," (3D %d×%d)")%[render.x,render.y]
	elif actual=="raster_probe_reflections":explanation=tr2("растр + пробы (не RT)","raster + probes (not RT)")
	else:explanation=tr2("обычный рендер","standard raster")
	var why:String=b.get("reason","")
	if why=="physical_gpu_not_reported":explanation+=tr2(" · нет физического RT-GPU"," · physical RT GPU unavailable")
	elif why=="auto_frame_budget":explanation+=tr2(" · бюджет кадра"," · frame budget")
	elif why=="no_vulkan_rt_pipeline" or why=="forward_plus_vulkan_required":explanation+=tr2(" · нужен Forward+ с Vulkan RT"," · needs Forward+ with Vulkan RT")
	elif why=="auto_raster_budget_or_device":explanation+=tr2(" · авто: устройство/бюджет"," · auto: device/budget")
	status.text=tr2("Сейчас: ","Now: ")+explanation
)cage";
