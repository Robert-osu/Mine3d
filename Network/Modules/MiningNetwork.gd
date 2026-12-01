extends RefCounted
class_name MiningNetwork


const INVALID_MINED_CELL := Vector3i(-1, -1, -1)


# Tracks local hit predictions without changing the client world.
var pending_predictions: Dictionary = {}


func predict_requests(
	current_planet: Planet,
	player_position: Vector3,
	move_input: Vector2,
	grounded: bool,
	look_direction: Vector3,
	mining_distance: float,
	sequence: int,
	request_count: int
) -> void:

	for request_index in range(request_count):
		var predicted_cell := INVALID_MINED_CELL

		if move_input.length_squared() <= 0.05 and grounded:
			var center := current_planet.to_global(
				current_planet.get_planet_center()
			)
			var up := (player_position - center).normalized()
			var ray_origin := player_position + up * 0.8
			var predicted_look := look_direction.normalized()

			predicted_cell = current_planet.get_mined_cell(
				ray_origin,
				predicted_look,
				mining_distance
			)

		# Локально убираем блок сразу; сервер остаётся единственным
		# источником подтверждённого состояния мира.
		if (
			predicted_cell != INVALID_MINED_CELL
			and not current_planet.destroy_block(predicted_cell, true)
		):
			predicted_cell = INVALID_MINED_CELL

		pending_predictions[Vector2i(sequence, request_index)] = {
			"cell": predicted_cell,
			"confirmed": false
		}


# The server alone validates and applies a mining request.
# The caller remains responsible for sending the RPC response.
func server_mine_block(
	server_player: ServerPlayer,
	current_planet: Planet,
	mining_distance: float,
	world_network: WorldNetwork
) -> Vector3i:

	var center := current_planet.to_global(
		current_planet.get_planet_center()
	)

	var up := (
		server_player.position - center
	).normalized()

	# Mining is disabled while moving across the surface or airborne.
	if server_player.move_input.length_squared() > 0.05:
		return INVALID_MINED_CELL

	if not server_player.grounded:
		return INVALID_MINED_CELL

	var ray_origin := server_player.position + up * 0.8
	var ray_direction := server_player.look_direction.normalized()

	var cell := current_planet.get_mined_cell(
		ray_origin,
		ray_direction,
		mining_distance
	)

	if cell == INVALID_MINED_CELL:
		return INVALID_MINED_CELL

	if not current_planet.destroy_block(cell):
		return INVALID_MINED_CELL

	# Changes made after a joining client's world snapshot are queued
	# separately so they are applied after the snapshot transfer.
	if is_instance_valid(world_network):
		world_network.queue_mined_cell(cell)

	return cell


func apply_block_destroyed(
	current_planet: Planet,
	cell: Vector3i
) -> void:

	# Даже если блок уже удалён локальным prediction, broadcast сервера
	# должен отметить это удаление как подтверждённое.
	_mark_cell_confirmed(cell)

	if not current_planet.is_block_destroyed(cell):
		current_planet.destroy_block(cell)


func _mark_cell_confirmed(cell: Vector3i) -> void:
	for prediction_key in pending_predictions.keys():
		var prediction: Dictionary = pending_predictions[prediction_key]
		if prediction.get("cell", INVALID_MINED_CELL) == cell:
			prediction["confirmed"] = true
			pending_predictions[prediction_key] = prediction


func _has_confirmed_prediction_for_cell(cell: Vector3i) -> bool:
	for prediction in pending_predictions.values():
		if (
			prediction.get("cell", INVALID_MINED_CELL) == cell
			and bool(prediction.get("confirmed", false))
		):
			return true
	return false


func apply_mining_result(
	current_planet: Planet,
	sequence: int,
	request_index: int,
	server_cell: Vector3i
) -> void:

	var prediction_key := Vector2i(sequence, request_index)
	var prediction: Dictionary = pending_predictions.get(
		prediction_key,
		{"cell": INVALID_MINED_CELL, "confirmed": false}
	)

	# Серверный результат тоже является подтверждением, даже если
	# общий broadcast ещё не был обработан.
	if server_cell != INVALID_MINED_CELL:
		_mark_cell_confirmed(server_cell)

	pending_predictions.erase(prediction_key)

	var predicted_cell: Vector3i = prediction["cell"]
	var predicted_confirmed: bool = bool(
		prediction.get("confirmed", false)
	)

	# Не откатываем блок, если сервер уже подтвердил его разрушение
	# другим запросом, пока этот prediction ожидал ответа.
	if (
		predicted_cell != INVALID_MINED_CELL
		and predicted_cell != server_cell
		and not predicted_confirmed
		and not _has_confirmed_prediction_for_cell(predicted_cell)
		and current_planet.is_block_destroyed(predicted_cell)
	):
		current_planet.restore_block(predicted_cell, true)

	# Сервер подтверждает окончательную ячейку добычи.
	if (
		server_cell != INVALID_MINED_CELL
		and not current_planet.is_block_destroyed(server_cell)
	):
		current_planet.destroy_block(server_cell, true)


func reject_sequence(
	sequence: int,
	current_planet: Planet = null
) -> void:
	var cells_to_restore: Dictionary = {}
	var confirmed_cells: Dictionary = {}

	for prediction_key in pending_predictions.keys():
		if prediction_key.x != sequence:
			continue

		var prediction: Dictionary = pending_predictions[prediction_key]
		var cell: Vector3i = prediction.get("cell", INVALID_MINED_CELL)
		if cell != INVALID_MINED_CELL:
			if bool(prediction.get("confirmed", false)):
				confirmed_cells[cell] = true
			else:
				cells_to_restore[cell] = true

		pending_predictions.erase(prediction_key)

	# Страховочный откат на случай, если input был отклонён до
	# получения отдельных mining_result для всех ударов.
	if is_instance_valid(current_planet):
		for cell in cells_to_restore:
			if (
				confirmed_cells.has(cell)
				or _has_confirmed_prediction_for_cell(cell)
			):
				continue
			if current_planet.is_block_destroyed(cell):
				current_planet.restore_block(cell)


func clear_predictions(current_planet: Planet = null) -> void:
	# При закрытии соединения откатываем только неподтверждённые удаления.
	var confirmed_cells: Dictionary = {}
	var cells_to_restore: Dictionary = {}

	for prediction in pending_predictions.values():
		var cell: Vector3i = prediction.get("cell", INVALID_MINED_CELL)
		if cell == INVALID_MINED_CELL:
			continue
		if bool(prediction.get("confirmed", false)):
			confirmed_cells[cell] = true
		else:
			cells_to_restore[cell] = true

	if is_instance_valid(current_planet):
		for cell in cells_to_restore:
			if confirmed_cells.has(cell):
				continue
			if current_planet.is_block_destroyed(cell):
				current_planet.restore_block(cell)

	pending_predictions.clear()
