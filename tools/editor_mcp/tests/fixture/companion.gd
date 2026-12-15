extends Node

func _ready():
	if OS.get_environment("FREECAGER_TEST_PACK_AUDIT") == "1":
		print("PACK_AUDIT ", JSON.stringify({
			"companion": ProjectSettings.has_setting("autoload/Companion"),
			"probe_autoload": ProjectSettings.has_setting("autoload/FreeCagerDebugProbe"),
			"probe_file": ResourceLoader.exists("res://addons/freecager_mcp/probe.gd"),
			"probe_source": FileAccess.file_exists("res://addons/freecager_mcp/probe.gd"),
			"probe_remap": FileAccess.file_exists("res://addons/freecager_mcp/probe.gd.remap"),
			"probe_bytecode": FileAccess.file_exists("res://addons/freecager_mcp/probe.gdc")
		}))
