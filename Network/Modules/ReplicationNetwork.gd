extends RefCounted
class_name ReplicationNetwork


# Builds a complete server snapshot and splits it into payloads that stay
# below the configured serialized byte limit.
static func build_snapshot_chunks(
	server_players: Dictionary,
	max_chunk_bytes: int
) -> Array[Dictionary]:

	var states: Dictionary = {}

	for id in server_players:
		var server_player: ServerPlayer = server_players[id]

		states[id] = {
			"position": server_player.position,
			"velocity": server_player.velocity,
			"heading": server_player.heading,
			"acknowledged_input": server_player.last_input_sequence,
			"previous_buttons": server_player.previous_buttons,
			"grounded": server_player.grounded
		}

	var chunks: Array[Dictionary] = []
	if states.is_empty():
		return chunks

	var current_chunk: Dictionary = {}

	for id in states:
		var candidate_chunk: Dictionary = current_chunk.duplicate()
		candidate_chunk[id] = states[id]

		if (
			not current_chunk.is_empty()
			and var_to_bytes(candidate_chunk).size() > max_chunk_bytes
		):
			chunks.append(current_chunk)
			current_chunk = {}
			current_chunk[id] = states[id]
		else:
			current_chunk = candidate_chunk

	if not current_chunk.is_empty():
		chunks.append(current_chunk)

	return chunks


# Adds one received chunk and returns an updated assembly state.
# A snapshot is complete only after every distinct chunk index has arrived.
static func add_snapshot_chunk(
	pending_chunks: Dictionary,
	states: Dictionary,
	server_tick: int,
	chunk_index: int,
	chunk_count: int
) -> Dictionary:

	# unreliable_ordered preserves packet order on this channel. Once a newer
	# tick starts arriving, incomplete older snapshots can no longer be completed.
	for pending_tick in pending_chunks.keys():
		if int(pending_tick) < server_tick:
			pending_chunks.erase(pending_tick)

	if not pending_chunks.has(server_tick):
		pending_chunks[server_tick] = {
			"chunk_count": chunk_count,
			"chunks": {},
			"received_count": 0
		}

	var assembly: Dictionary = pending_chunks[server_tick]
	if int(assembly["chunk_count"]) != chunk_count:
		pending_chunks.erase(server_tick)
		return {
			"pending_chunks": pending_chunks,
			"completed": false,
			"states": {}
		}

	var received_chunks: Dictionary = assembly["chunks"]
	if not received_chunks.has(chunk_index):
		received_chunks[chunk_index] = states
		assembly["received_count"] = int(assembly["received_count"]) + 1
		assembly["chunks"] = received_chunks
		pending_chunks[server_tick] = assembly

	if int(assembly["received_count"]) < chunk_count:
		return {
			"pending_chunks": pending_chunks,
			"completed": false,
			"states": {}
		}

	var complete_states: Dictionary = {}
	for chunk in received_chunks.values():
		for player_id in chunk:
			complete_states[player_id] = chunk[player_id]

	pending_chunks.erase(server_tick)

	return {
		"pending_chunks": pending_chunks,
		"completed": true,
		"states": complete_states
	}

# Rebuilds the predicted local state from the authoritative server state,
# replaying every input that has not yet been acknowledged.
static func reconcile_local_state(
	current_planet: Planet,
	pending_inputs: Array[Dictionary],
	server_position: Vector3,
	server_velocity: Vector3,
	server_heading: Vector3,
	acknowledged_input: int,
	acknowledged_buttons: int,
	server_grounded: bool,
	settings: GameSettings,
	movement_simulator_script: Script
) -> Dictionary:

	var remaining_inputs: Array[Dictionary] = []
	for frame in pending_inputs:
		if int(frame["sequence"]) > acknowledged_input:
			remaining_inputs.append(frame)

	var corrected_position := server_position
	var corrected_velocity := server_velocity
	var corrected_heading := server_heading
	var corrected_grounded := server_grounded
	var previous_buttons := acknowledged_buttons

	# Replay every unacknowledged frame; do not truncate a large backlog.
	for replay_index in range(remaining_inputs.size()):
		var frame: Dictionary = remaining_inputs[replay_index]
		var result: Dictionary = movement_simulator_script.simulate(
			current_planet,
			corrected_position,
			corrected_velocity,
			frame["move_input"],
			frame["look_direction"],
			int(frame["buttons"]),
			previous_buttons,
			float(frame["delta"]),
			settings
		)

		corrected_position = result["position"]
		corrected_velocity = result["velocity"]
		corrected_heading = result["heading"]
		corrected_grounded = result["grounded"]
		previous_buttons = int(frame["buttons"])

	return {
		"pending_inputs": remaining_inputs,
		"position": corrected_position,
		"velocity": corrected_velocity,
		"heading": corrected_heading,
		"grounded": corrected_grounded,
		"previous_buttons": previous_buttons
	}

