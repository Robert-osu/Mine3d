
extends Node
class_name RobotProgrammer

# ============================================================
# ROBOT PROGRAMMER
# Каркас программатора для управления роботами.
# Программа — упорядоченный список команд, которые исполнитель
# выполняет последовательно. Исполнение пока не подключено:
# TODO: связать с Network/BotManager и MovementSimulator.
# ============================================================

signal program_started
signal program_finished
signal program_stopped
signal command_executed(index: int, command: Dictionary)

enum CommandType {
	MOVE_FORWARD,
	MOVE_BACKWARD,
	TURN_LEFT,
	TURN_RIGHT,
	JUMP,
	MINE,
	WAIT,
}

const DEFAULT_MOVE_DISTANCE: float = 1.0
const DEFAULT_TURN_ANGLE: float = 90.0
const DEFAULT_WAIT_TIME: float = 1.0

var program: Array[Dictionary] = []
var is_running: bool = false
var current_command_index: int = -1


func _ready() -> void:
	pass


func add_command(command_type: int, parameters: Dictionary = {}) -> void:
	program.append({
		"type": command_type,
		"parameters": parameters.duplicate(),
	})


func add_move_forward(distance: float = DEFAULT_MOVE_DISTANCE) -> void:
	add_command(CommandType.MOVE_FORWARD, {"distance": distance})


func add_move_backward(distance: float = DEFAULT_MOVE_DISTANCE) -> void:
	add_command(CommandType.MOVE_BACKWARD, {"distance": distance})


func add_turn_left(angle: float = DEFAULT_TURN_ANGLE) -> void:
	add_command(CommandType.TURN_LEFT, {"angle": angle})


func add_turn_right(angle: float = DEFAULT_TURN_ANGLE) -> void:
	add_command(CommandType.TURN_RIGHT, {"angle": angle})


func add_jump() -> void:
	add_command(CommandType.JUMP)


func add_mine() -> void:
	add_command(CommandType.MINE)


func add_wait(duration: float = DEFAULT_WAIT_TIME) -> void:
	add_command(CommandType.WAIT, {"duration": duration})


func clear_program() -> void:
	if is_running:
		stop()
	program.clear()
	current_command_index = -1


func start() -> void:
	if is_running or program.is_empty():
		return

	is_running = true
	current_command_index = 0
	program_started.emit()
	# TODO: запустить исполнение команд через игровой цикл/сеть.
	# Пока это только каркас: программа считается завершённой сразу.
	_finish()


func stop() -> void:
	if not is_running:
		return

	is_running = false
	current_command_index = -1
	program_stopped.emit()


func _finish() -> void:
	is_running = false
	current_command_index = -1
	program_finished.emit()
