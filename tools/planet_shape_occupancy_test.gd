extends SceneTree

const PLANET_SHAPE = preload("res://World/Planet/planet_shape.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 73421

	for planet_size in [32, 160, 32000]:
		var scale: int = planet_size >> 5
		var radius: float = 14.0 * scale
		var deltas: Dictionary = _make_test_deltas(planet_size)

		var sample_count: int = 0
		if planet_size == 32:
			for z in range(planet_size):
				for y in range(planet_size):
					for x in range(planet_size):
						if not _compare_cell(x, y, z, planet_size, radius, deltas):
							quit(1)
							return
						sample_count += 1
		else:
			sample_count = 100000
			for _i in range(sample_count):
				var x := rng.randi_range(0, planet_size - 1)
				var y := rng.randi_range(0, planet_size - 1)
				var z := rng.randi_range(0, planet_size - 1)
				if not _compare_cell(x, y, z, planet_size, radius, deltas):
					quit(1)
					return

		print(
			"PASS canonical occupancy | size=%d | samples=%d"
			% [planet_size, sample_count]
		)

	print("PASS all canonical planet occupancy tests")
	quit(0)


func _compare_cell(
	x: int,
	y: int,
	z: int,
	planet_size: int,
	planet_radius: float,
	deltas: Dictionary
) -> bool:
	var expected := _legacy_sphere_occupancy(
		x, y, z, planet_size, planet_radius, deltas
	)
	var actual := PLANET_SHAPE.is_solid(
		x, y, z, planet_size, planet_radius, deltas
	)

	if expected == actual:
		return true

	push_error(
		"Occupancy mismatch at (%d, %d, %d), size=%d | expected=%s actual=%s"
		% [x, y, z, planet_size, str(expected), str(actual)]
	)
	return false


func _legacy_sphere_occupancy(
	x: int,
	y: int,
	z: int,
	planet_size: int,
	planet_radius: float,
	deltas: Dictionary
) -> bool:
	var dx: int = x * 2 + 1 - planet_size
	var dy: int = y * 2 + 1 - planet_size
	var dz: int = z * 2 + 1 - planet_size
	var radius_twice: int = roundi(planet_radius * 2.0)

	if dx * dx + dy * dy + dz * dz > radius_twice * radius_twice:
		return false

	var section_key := Vector3i(x >> 3, y >> 3, z >> 3)
	if not deltas.has(section_key):
		return true

	var delta: PackedByteArray = deltas[section_key]
	var local_index: int = (
		((z & 7) << 6)
		| ((y & 7) << 3)
		| (x & 7)
	)
	return delta[local_index] == 0


func _make_test_deltas(planet_size: int) -> Dictionary:
	var deltas: Dictionary = {}
	var center := Vector3i(
		planet_size >> 1,
		planet_size >> 1,
		planet_size >> 1
	)
	var cells: Array[Vector3i] = [
		center,
		center + Vector3i(1, 0, 0),
		center + Vector3i(-1, 0, 0),
		center + Vector3i(0, 1, 0),
		center + Vector3i(0, 0, 1)
	]

	for cell in cells:
		var section_key := Vector3i(
			cell.x >> 3,
			cell.y >> 3,
			cell.z >> 3
		)
		if not deltas.has(section_key):
			var delta := PackedByteArray()
			delta.resize(512)
			deltas[section_key] = delta

		var section_delta: PackedByteArray = deltas[section_key]
		var local_index: int = (
			((cell.z & 7) << 6)
			| ((cell.y & 7) << 3)
			| (cell.x & 7)
		)
		section_delta[local_index] = 1
		deltas[section_key] = section_delta

	return deltas
