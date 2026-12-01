
extends Node
class_name RobotProgrammer

# ============================================================
# ROBOT PROGRAMMER
# Программатор роботов: программа — упорядоченный список команд,
# которые выполняются последовательно над целью (роботом).
# Совместим с нодовым редактором из Tools/NodeEditor.
# ============================================================

signal program_started
signal program_finished
signal program_stopped
signal command_executed(index: int, command: Dictionary)
signal command_failed(index: int, command: Dictionary, reason: String)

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

# Карта имён нод редактора на типы команд.
const NODE_TO_COMMAND: Dictionary = {
	"MoveForward": CommandType.MOVE_FORWARD,
	"MoveBackward": CommandType.MOVE_BACKWARD,
	"TurnLeft": CommandType.TURN_LEFT,
	"TurnRight": CommandType.TURN_RIGHT,
	"Jump": CommandType.JUMP,
	"Mine": CommandType.MINE,
	"Wait": CommandType.WAIT,
}

const COMMAND_TO_NODE: Dictionary = {
	CommandType.MOVE_FORWARD: "MoveForward",
	CommandType.MOVE_BACKWARD: "MoveBackward",
	CommandType.TURN_LEFT: "TurnLeft",
	CommandType.TURN_RIGHT: "TurnRight",
	CommandType.JUMP: "Jump",
	CommandType.MINE: "Mine",
	CommandType.WAIT: "Wait",
}


var program: Array[Dictionary] = []
var is_running: bool = false
var current_command_index: int = -1

# Цель выполнения (Node3D / CharacterBody3D / BotAgent / ServerPlayer).
@export var target: Node = null

# Время начала текущей команды (для Wait и анимаций).
var current_command_start_time: float = 0.0

# Скорость поворота/перемещения в секундах (исполняется физикой цели,
# программатор только заводит намерение и ждёт завершения).
var turn_speed_deg_per_sec: float = 180.0


func _ready() -> void:
	pass


func _physics_process(delta: float) -> void:
	if not is_running or current_command_index < 0:
		return

	if current_command_index >= program.size():
		_finish()
		return

	var command := program[current_command_index]
	var command_type := command.type

	match command_type:
		CommandType.WAIT:
			_exec_wait(delta)
		CommandType.JUMP:
			_exec_jump(command)
			_advance()
		CommandType.MINE:
			_exec_mine(command)
			_advance()
		CommandType.MOVE_FORWARD:
			_exec_move(command, delta, forward: true)
		CommandType.MOVE_BACKWARD:
			_exec_move(command, delta, forward: false)
		CommandType.TURN_LEFT:
			_exec_turn(command, delta, left: true)
		CommandType.TURN_RIGHT:
			_exec_turn(command, delta, left: false)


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
	if is_running or program.is_empty() or target == null:
		if program.is_empty():
			push_warning("RobotProgrammer: cannot start, program is empty.")
		if target == null:
			push_warning("RobotProgrammer: cannot start, no target assigned.")
		return

	is_running = true
	current_command_index = 0
	current_command_start_time = Time.get_ticks_msec() / 1000.0
	program_started.emit()


func stop() -> void:
	if not is_running:
		return

	is_running = false
	current_command_index = -1
	current_command_start_time = 0.0
	program_stopped.emit()


func _finish() -> void:
	is_running = false
	current_command_index = -1
	current_command_start_time = 0.0
	program_finished.emit()


func _advance() -> void:
	current_command_index += 1
	current_command_start_time = Time.get_ticks_msec() / 1000.0


func _command_duration(command: Dictionary) -> float:
	var parameters := command.parameters
	var command_type := command.type

	match command_type:
		CommandType.MOVE_FORWARD, CommandType.MOVE_BACKWARD:
			var distance := parameters.get("distance", DEFAULT_MOVE_DISTANCE)
			return maxf(absf(distance) / maxf(target.get("move_speed", 2.0), 0.001), 0.1)
		CommandType.TURN_LEFT, CommandType.TURN_RIGHT:
			var angle := parameters.get("angle", DEFAULT_TURN_ANGLE)
			return maxf(absf(angle) / turn_speed_deg_per_sec, 0.1)
		CommandType.WAIT:
			return maxf(parameters.get("duration", DEFAULT_WAIT_TIME), 0.0)
		CommandType.JUMP, CommandType.MINE:
			return 0.3
		_:
			return 0.3


func _exec_wait(delta: float) -> void:
	var elapsed := Time.get_ticks_msec() / 1000.0 - current_command_start_time
	var duration := _command_duration(program[current_command_index])
	if elapsed >= duration:
		_advance()


func _exec_move(command: Dictionary, delta: float, forward: bool) -> void:
	var parameters := command.parameters
	var distance := parameters.get("distance", DEFAULT_MOVE_DISTANCE)
	var speed := target.get("move_speed", 2.0)
	var duration := maxf(absf(distance) / speed, 0.001)
	var elapsed := Time.get_ticks_msec() / 1000.0 - current_command_start_time

	if elapsed < duration:
		var direction := 1.0 if forward else -1.0
		var move_this_frame := speed * direction * delta
		_apply_move(target, move_this_frame)
	else:
		# Додвигаем остаток и переходим к следующей команде.
		var remaining := speed * (duration - elapsed) * direction
		_apply_move(target, remaining)
		_advance()


func _exec_turn(command: Dictionary, delta: float, left: bool) -> void:
	var parameters := command.parameters
	var angle_deg := parameters.get("angle", DEFAULT_TURN_ANGLE)
	var duration := maxf(absf(angle_deg) / turn_speed_deg_per_sec, 0.001)
	var elapsed := Time.get_ticks_msec() / 1000.0 - current_command_start_time
	var sign := -1.0 if left else 1.0

	if elapsed < duration:
		var turn_this_frame := deg2rad(sign * turn_speed_deg_per_sec * delta)
		_apply_turn(target, turn_this_frame)
	else:
		var remaining_rad := deg2rad(sign * (angle_deg - turn_speed_deg_per_sec * elapsed))
		_apply_turn(target, remaining_rad)
		_advance()


func _exec_jump(command: Dictionary) -> void:
	var buttons := 0
	if target.has_method("set_buttons"):
		target.set_buttons(buttons | 1)  # NetworkProtocol.Buttons.JUMP placeholder
	_advance()


func _exec_mine(command: Dictionary) -> void:
	if target.has_method("mine"):
		target.mine()
	elif target.has_method("request_mine"):
		target.request_mine()
	_advance()


func _apply_move(node: Node, offset: float) -> void:
	if node is Node3D:
		node.translate(Vector3.FORWARD * offset)


func _apply_turn(node: Node, radians: float) -> void:
	if node is Node3D:
		node.rotate_object_local(Vector3.UP, radians)


# ---------------------------------------------------------------------------
# Импорт / экспорт программы из/в нодовый редактор (Tools/NodeEditor)
# ---------------------------------------------------------------------------

# Загружает программу из списка нод редактора.
# Каждый элемент nodes — {"node_type": String, "position_offset": Vector2, "properties": Dictionary}.
func load_from_graph(nodes: Array[Dictionary]) -> void:
	clear_program()
	for node_data in nodes:
		var node_type := node_data.node_type
		var command_type := NODE_TO_COMMAND.get(node_type, -1)
		if command_type < 0:
			continue
		var parameters := {}
		for key, value in node_data.properties:
			parameters[key] = value
		add_command(command_type, parameters)


# Экспортирует программу в формат нод редактора (линейно, без связей).
func export_to_graph() -> Array[Dictionary]:
	var nodes := []
	var x_offset := 0.0
	for command in program:
		var node_type := COMMAND_TO_NODE.get(command.type, "")
		if node_type == "":
			continue
		nodes.append({
			"node_type": node_type,
			"position_offset": Vector2(x_offset, 0.0),
			"properties": command.parameters.duplicate(true),
		})
		x_offset += 220.0
	return nodes


# Сохраняет программу в файл ресурса (JSON-подобный словарь).
func save_to_file(path: String) -> Error:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.ERR_CANT_OPEN
	var data := {
		"program": program,
	}
	file.store_var(data)
	file.close()
	return OK


# Загружает программу из файла ресурса.
func load_from_file(path: String) -> Error:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return FileAccess.ERR_CANT_OPEN
	var data := file.get_var()
	file.close()
	program = data.get("program", [])
	if is_running:
		current_command_index = 0
		current_command_start_time = Time.get_ticks_msec() / 1000.0
	return OK
