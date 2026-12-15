extends Node

# Dormant in all exported builds; only the editor's debug play session participates.
func _ready():
	set_process(false)
