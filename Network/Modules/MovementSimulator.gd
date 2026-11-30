extends RefCounted
class_name MovementSimulator

# Общая детерминированная симуляция движения.
# Используется сервером, локальным предсказанием и reconciliation.

const MAX_FALL_SPEED: float = 30.0


static func simulate(
	current_planet: Planet,
	current_position: Vector3,
	current_velocity: Vector3,
	move_input: Vector2,
	look_direction: Vector3,
	buttons: int,
	previous_buttons: int,
	delta: float,
	movement_settings: Variant
) -> Dictionary:

	var center := current_planet.to_global(
		current_planet.get_planet_center()
	)

	var up := (current_position - center).normalized()

	# Направление взгляда проецируем на поверхность планеты.
	var forward := look_direction.slide(up).normalized()

	if forward.length_squared() < 0.001:
		forward = get_tangent_fallback(up)

	var right := forward.cross(up).normalized()

	# Рассчитываем направление движения.
	var move_direction := (
		right * move_input.x
		+ forward * -move_input.y
	).limit_length(1.0)

	# Разделяем горизонтальную и вертикальную скорость.
	var horizontal_velocity := current_velocity.slide(up)
	var vertical_speed := current_velocity.dot(up)

	# Ускорение и торможение.
	if move_direction.length_squared() > 0.001:
		horizontal_velocity = horizontal_velocity.move_toward(
			move_direction * movement_settings.move_speed,
			movement_settings.acceleration * delta
		)
	else:
		horizontal_velocity = horizontal_velocity.move_toward(
			Vector3.ZERO,
			movement_settings.acceleration * delta
		)

	# Общий кэш действует только в рамках этой симуляции одного тика.
	# Проверки опоры и столкновений повторно используют уже прочитанные клетки.
	var solid_cache: Dictionary = {}

	# Проверяем опору по всем контактам капсулы.
	# Самый глубокий контакт может оказаться боковой гранью блока,
	# даже если другая часть капсулы уже опирается на поверхность.
	var grounded := VoxelCollision.has_capsule_support(
		current_planet,
		current_position - up * 0.08,
		up,
		solid_cache
	)

	# Проверяем нажатие прыжка.
	var jump_pressed := (
		(buttons & NetworkProtocol.Buttons.JUMP) != 0
		and (previous_buttons & NetworkProtocol.Buttons.JUMP) == 0
	)

	if jump_pressed and grounded:
		vertical_speed = movement_settings.jump_force
		grounded = false
	elif grounded and vertical_speed < 0.0:
		vertical_speed = 0.0
	else:
		vertical_speed = maxf(
			vertical_speed - movement_settings.gravity * delta,
			-MAX_FALL_SPEED
		)

	var new_velocity := (
		horizontal_velocity
		+ up * vertical_speed
	)

	# Выполняем перемещение с проверкой воксельных столкновений.
	var new_position := VoxelCollision.move_capsule(
		current_planet,
		current_position,
		new_velocity * delta,
		solid_cache
	)

	# Проверяем столкновение после перемещения.
	var collision := VoxelCollision.get_capsule_collision(
		current_planet,
		new_position,
		up,
		solid_cache
	)

	# Если капсула уже выталкивается из стены,
	# проверяем пространство непосредственно перед ней.
	if (
		not collision.collided
		and horizontal_velocity.length_squared() > 0.0001
	):
		var probe_position := (
			new_position
			+ horizontal_velocity.normalized() * 0.02
		)

		var probe_up := (probe_position - center).normalized()

		collision = VoxelCollision.get_capsule_collision(
			current_planet,
			probe_position,
			probe_up,
			solid_cache
		)

	# Убираем скорость, направленную внутрь препятствия.
	if collision.collided:
		var velocity_into_wall := new_velocity.dot(collision.normal)

		if velocity_into_wall < 0.0:
			new_velocity = new_velocity.slide(collision.normal)

	# Повторно проверяем опору уже в конечной позиции.
	# Это фиксирует приземление в текущем тике и не даёт гравитации
	# каждый следующий тик вдавливать капсулу в край блока.
	var new_up := (new_position - center).normalized()
	grounded = VoxelCollision.has_capsule_support(
		current_planet,
		new_position - new_up * 0.08,
		new_up,
		solid_cache
	)

	if grounded:
		var velocity_into_ground := new_velocity.dot(new_up)
		if velocity_into_ground < 0.0:
			new_velocity -= new_up * velocity_into_ground

	var new_heading := forward.slide(new_up).normalized()

	return {
		"position": new_position,
		"velocity": new_velocity,
		"heading": new_heading,
		"grounded": grounded
	}


static func get_tangent_fallback(up: Vector3) -> Vector3:
	var surface_up := up.normalized()
	var fallback_axis := Vector3.RIGHT
	var alignment := absf(surface_up.dot(fallback_axis))

	if absf(surface_up.dot(Vector3.UP)) < alignment:
		fallback_axis = Vector3.UP
		alignment = absf(surface_up.dot(fallback_axis))

	if absf(surface_up.dot(Vector3.FORWARD)) < alignment:
		fallback_axis = Vector3.FORWARD

	return fallback_axis.slide(surface_up).normalized()
