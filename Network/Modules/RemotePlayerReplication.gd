extends RefCounted
class_name RemotePlayerReplication

# Клиентская история состояний и визуальная интерполяция удалённых игроков.
# Сетевой протокол и сборка частей снимков остаются в Network/ReplicationNetwork.

const MAX_REMOTE_EXTRAPOLATION: float = 0.12
const SERVER_TICK_DELTA: float = 1.0 / 60.0

const MOVEMENT_SIMULATOR_SCRIPT = preload("res://Network/Modules/MovementSimulator.gd")

var network: Variant
var remote_players: Dictionary = {}
var remote_snapshots: Dictionary = {}


func setup(network_node: Node) -> void:
	network = network_node


func add_snapshot(
	player_id: int,
	state: Dictionary,
	server_tick: int
) -> void:
	if (
		player_id == network.multiplayer.get_unique_id()
		or not network._is_peer_connected(player_id)
	):
		return

	var history: Array = remote_snapshots.get(player_id, [])
	if not history.is_empty():
		var latest_tick: int = int(history[-1]["server_tick"])
		if server_tick <= latest_tick:
			return

	history.append({
		"server_tick": server_tick,
		"received_at": Time.get_ticks_msec() / 1000.0,
		"position": state["position"],
		"velocity": state["velocity"],
		"heading": state["heading"]
	})

	var history_limit: int = maxi(network.settings.max_remote_snapshots, 2)
	while history.size() > history_limit:
		history.pop_front()

	remote_snapshots[player_id] = history
	ensure_remote_player(player_id)


func _transport_tangent_heading(
	heading: Vector3,
	from_up: Vector3,
	to_up: Vector3
) -> Vector3:
	var source_up := from_up.normalized()
	var target_up := to_up.normalized()
	var tangent_heading := heading.slide(source_up).normalized()

	if tangent_heading.length_squared() < 0.0001:
		tangent_heading = MOVEMENT_SIMULATOR_SCRIPT.get_tangent_fallback(source_up)

	var transport_rotation := Quaternion(source_up, target_up)
	var transported := (transport_rotation * tangent_heading).slide(target_up).normalized()

	if transported.length_squared() < 0.0001:
		transported = MOVEMENT_SIMULATOR_SCRIPT.get_tangent_fallback(target_up)

	return transported


func _interpolate_spherical_position(
	first_position: Vector3,
	second_position: Vector3,
	center: Vector3,
	weight: float
) -> Vector3:
	var first_offset := first_position - center
	var second_offset := second_position - center
	var first_radius := first_offset.length()
	var second_radius := second_offset.length()

	if first_radius < 0.0001 or second_radius < 0.0001:
		return first_position.lerp(second_position, weight)

	var first_up := first_offset / first_radius
	var second_up := second_offset / second_radius
	var interpolated_up := first_up.slerp(second_up, weight).normalized()
	var interpolated_radius := lerpf(first_radius, second_radius, weight)

	return center + interpolated_up * interpolated_radius


func _interpolate_tangent_heading(
	first_heading: Vector3,
	first_up: Vector3,
	second_heading: Vector3,
	second_up: Vector3,
	target_up: Vector3,
	weight: float
) -> Vector3:
	var first_transported := _transport_tangent_heading(
		first_heading,
		first_up,
		target_up
	)
	var second_transported := _transport_tangent_heading(
		second_heading,
		second_up,
		target_up
	)

	var angle := first_transported.signed_angle_to(
		second_transported,
		target_up
	)
	return first_transported.rotated(
		target_up,
		angle * weight
	).slide(target_up).normalized()


func ensure_remote_player(peer_id: int) -> void:
	if (
		peer_id == network.multiplayer.get_unique_id()
		or not network._is_peer_connected(peer_id)
	):
		return

	if remote_players.has(peer_id):
		if is_instance_valid(remote_players[peer_id]):
			return
		remote_players.erase(peer_id)

	if not is_instance_valid(network.player_template):
		return

	var current_planet: Planet = network._get_planet()
	if current_planet == null:
		return

	var remote_player := network.player_template.duplicate() as CharacterBody3D
	if remote_player == null:
		push_error("Failed to duplicate Player!")
		return

	remote_player.name = "RemotePlayer_%d" % peer_id
	remote_player.set("is_remote", true)
	remote_player.set("planet", current_planet)
	network.get_tree().current_scene.add_child(remote_player)
	remote_players[peer_id] = remote_player


func remove_remote_player(player_id: int) -> void:
	if remote_players.has(player_id):
		var remote_player: Node = remote_players[player_id]
		if is_instance_valid(remote_player):
			remote_player.queue_free()
		remote_players.erase(player_id)

	remote_snapshots.erase(player_id)


func remove_players_missing_from(player_list: Dictionary) -> void:
	for player_id in remote_players.keys():
		if not network._player_list_has_id(player_list, int(player_id)):
			remove_remote_player(int(player_id))

	for player_id in remote_snapshots.keys():
		if not network._player_list_has_id(player_list, int(player_id)):
			remote_snapshots.erase(player_id)


func clear() -> void:
	for player_id in remote_players.keys():
		var remote_player: Node = remote_players[player_id]
		if is_instance_valid(remote_player):
			remote_player.queue_free()

	remote_players.clear()
	remote_snapshots.clear()


func update_players() -> void:
	var now := Time.get_ticks_msec() / 1000.0
	var interpolation_delay_ticks: float = (
		network.settings.interpolation_delay / SERVER_TICK_DELTA
	)

	var center_planet: Planet = network._get_planet()
	if center_planet == null:
		return

	var center := center_planet.to_global(
		center_planet.get_planet_center()
	)

	for player_id in remote_snapshots:
		if not remote_players.has(player_id):
			continue

		var remote_player: CharacterBody3D = remote_players[player_id]
		if not is_instance_valid(remote_player):
			continue

		# Дальность влияет только на отображение, но не на историю снимков.
		if is_instance_valid(network.local_player):
			var visibility_distance: float = float(network.settings.remote_player_visibility_distance)
			remote_player.visible = (
				remote_player.global_position.distance_squared_to(
					network.local_player.global_position
				) <= visibility_distance * visibility_distance
			)

		var history: Array = remote_snapshots[player_id]
		if history.is_empty():
			continue

		var latest: Dictionary = history[-1]
		var latest_tick: int = int(latest["server_tick"])
		var latest_received_at: float = float(latest["received_at"])
		var estimated_server_tick := (
			float(latest_tick)
			+ maxf(now - latest_received_at, 0.0) / SERVER_TICK_DELTA
		)
		var render_tick: float = estimated_server_tick - interpolation_delay_ticks

		# Оставляем снимок до render_tick и следующий за ним.
		while history.size() > 2:
			if float(history[1]["server_tick"]) <= render_tick:
				history.pop_front()
			else:
				break

		var first: Dictionary = history[0]
		var first_tick: float = float(first["server_tick"])
		var second: Dictionary = first
		if history.size() > 1:
			second = history[1]
		var second_tick: float = float(second["server_tick"])

		var position: Vector3
		var heading: Vector3
		var up: Vector3

		if render_tick > second_tick:
			var extrapolation_time := minf(
				(render_tick - second_tick) * SERVER_TICK_DELTA,
				MAX_REMOTE_EXTRAPOLATION
			)
			var latest_position: Vector3 = latest["position"]
			var latest_velocity: Vector3 = latest["velocity"]
			position = latest_position + latest_velocity * extrapolation_time
			up = (position - center).normalized()

			var latest_up := (latest_position - center).normalized()
			heading = _transport_tangent_heading(
				latest["heading"],
				latest_up,
				up
			)
		else:
			var weight := 0.0
			if second_tick > first_tick:
				weight = clampf(
					(render_tick - first_tick) / (second_tick - first_tick),
					0.0,
					1.0
				)

			position = _interpolate_spherical_position(
				first["position"],
				second["position"],
				center,
				weight
			)
			up = (position - center).normalized()

			var first_position: Vector3 = first["position"]
			var second_position: Vector3 = second["position"]
			var first_up: Vector3 = (first_position - center).normalized()
			var second_up: Vector3 = (second_position - center).normalized()
			heading = _interpolate_tangent_heading(
				first["heading"],
				first_up,
				second["heading"],
				second_up,
				up,
				weight
			)

		remote_player.global_position = position
		remote_player.up_direction = up
		remote_player.set("heading", heading)
		remote_player.call("update_orientation", up)
