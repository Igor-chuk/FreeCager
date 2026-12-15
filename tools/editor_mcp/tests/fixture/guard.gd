extends Control

@export var berths: Array[Marker2D] = []
@export var layout_paths: Dictionary = {"outer": {"inner": [NodePath("Harbor/Beacon")]}}
@export var deck_paths: Array[NodePath] = [NodePath("Harbor/East")]
