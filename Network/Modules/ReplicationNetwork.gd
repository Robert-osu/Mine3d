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
