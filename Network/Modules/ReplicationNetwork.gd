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
