
extends Control

@export var planet: Planet

@onready var performance_label: Label = $VBoxContainer/PerformanceLabel
@onready var chunks_label: Label = $VBoxContainer/ChunksLabel
@onready var sections_label: Label = $VBoxContainer/SectionsLabel

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _process(_delta: float) -> void:
	if not is_instance_valid(planet):
		return

	var stats := planet.get_debug_stats()

	performance_label.text = str(stats.get("performance", "Performance: unavailable"))
	chunks_label.text = str(stats.get("chunks", "Chunks: unavailable"))
	sections_label.text = str(stats.get("sections", "Sections: unavailable"))
