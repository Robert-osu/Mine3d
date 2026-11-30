
extends Node

const SETTINGS = preload(
    "res://Settings/GameSettings.tres"
)


func log(message: Variant) -> void:
	if SETTINGS.enable_logs:
		print(message)
