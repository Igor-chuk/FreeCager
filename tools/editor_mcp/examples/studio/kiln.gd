extends "bench.gd"
## Small pottery study: a curved solid with a neck and an inset lip. This is
## an editable Forge lathe, not pre-split assets or a cached destruction clip.

static func ceramic():
	return [{"op":"lathe","part":"Panel","rotate":[0,0,90],"at":[.52,1.14,0],"sides":24,
		"radial":[[-1.04,.612],[-.98,.653],[-.93,.583],[-.81,.558],[-.65,.645],
			[-.43,.782],[-.2,.829],[.14,.841],[.38,.781],[.57,.641],[.67,.452],
			[.78,.372],[.94,.376],[.977,.462],[1.04,.466],[1.069,.402],[1.049,.32],[.839,.312]],
		"finish":"teal","bands":["bronze","bronze","teal","teal","teal","bronze","teal",
			"bronze","teal","teal","teal","graphite","teal","bronze","bronze","teal","graphite"]},
		{"op":"shade","part":"Panel","angle":51.,"weighted":true}]


func subject():
	return ceramic()


func configure(panel):
	panel.cut="volume"
	panel.collision="debris"
	panel.count=31
	panel.radius=.35
	panel.floor_y=.095
	panel.dent=.013
	panel.flex=.052
	panel.toughness=.91
	panel.seed=631
	panel.hits=[{"u":.68,"v":.55,"frame":24,"force":1.95},
		{"u":.339,"v":.34,"frame":67,"force":3.15}]


func advance(t,camera,offset,after):
	super(t,camera,offset,after)
	camera.position=Vector3(1.81+sin(t*.72)*1.13,2.52,4.87)+offset
	camera.look_at(Vector3(-.06,.985,-.16)+offset)
