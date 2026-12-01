extends RefCounted

# Server-authoritative player movement and mining execution.
# Network remains responsible for transport and RPC declarations.

const MOVEMENT_SIMULATOR_SCRIPT = preload("res://Network/Modules/MovementSimulator.gd")
const INVALID_MINED_CELL: Vector3i = Vector3i(-1, -1, -1)
const INPUT_TIMEOUT_TICKS: int = 30

var network: Variant


func setup(network_node: Node) -> void:
	network = network_node


func simulate_players(current_planet: Planet, delta: float) -> void:
	for player_id in network.server_players:
		var server_player: ServerPlayer = network.server_players[player_id]
		_simulate_player(server_player, current_planet, delta)


func _simulate_player(
	server_player: ServerPlayer,
	current_planet: Planet,
	delta: float
) -> void:

	# За один физический тик применяем не более одного нового input.
	# События добычи обрабатываются вместе с тем input, к которому относятся.
	var input_frame: Dictionary = {}
	if not server_player.input_queue.is_empty():
		input_frame = server_player.take_next_input()

	# При отсутствии новых пакетов не продолжаем бесконечно применять старое движение.
	if (
		input_frame.is_empty()
		and not server_player.is_bot
		and network.server_physics_tick - server_player.last_input_server_tick
			> INPUT_TIMEOUT_TICKS
	):
		# Клиент пропал или перестал присылать вводы.
		# Не продолжаем бесконечно ронять его персонажа под действием гравитации.
		server_player.move_input = Vector2.ZERO
		server_player.buttons = 0
		server_player.previous_buttons = 0
		server_player.velocity = Vector3.ZERO
		server_player.input_queue.clear()
		return

	# Время симуляции задаёт серверный physics tick, а не клиентский пакет.
	var result := MOVEMENT_SIMULATOR_SCRIPT.simulate(
		current_planet,
		server_player.position,
		server_player.velocity,
		server_player.move_input,
		server_player.look_direction,
		server_player.buttons,
		server_player.previous_buttons,
		delta,
		network.settings
	)

	server_player.position = result["position"]
	server_player.velocity = result["velocity"]
	server_player.heading = result["heading"]
	server_player.grounded = result["grounded"]

	server_player.finish_tick()

	if server_player.is_bot:
		return

	# Добываем после применения состояния из input, содержащего удар.
	var mine_requests: int = int(input_frame.get("mine_requests", 0))
	var sequence: int = int(input_frame.get("sequence", -1))

	for request_index in range(mine_requests):
		var mined_cell: Vector3i = network.mining_network.server_mine_block(
			server_player,
			current_planet,
			network.settings.mining_distance,
			network.world_network
		)
		if mined_cell != INVALID_MINED_CELL:
			network.receive_block_destroyed.rpc(mined_cell)

		network.mining_result.rpc_id(
			server_player.peer_id,
			sequence,
			request_index,
			mined_cell
		)


