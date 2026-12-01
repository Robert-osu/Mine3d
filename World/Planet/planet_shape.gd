extends RefCounted
class_name PlanetShape

# Единственная функция занятости базовой формы и разрушенных ячеек.
# Используется и Planet.is_solid(), и фоновым построителем чанков.
# Здесь нет SceneTree, Node, PhysicsServer или изменяемых ресурсов,
# поэтому функцию безопасно вызывать из WorkerThreadPool.

const SECTION_SIZE: int = 8

static func is_solid(
	x: int,
	y: int,
	z: int,
	planet_size: int,
	planet_radius: float,
	destroyed_sections: Dictionary
) -> bool:
	if (
		x < 0 or x >= planet_size
		or y < 0 or y >= planet_size
		or z < 0 or z >= planet_size
	):
		return false

	if not is_base_solid(x, y, z, planet_size, planet_radius):
		return false

	if destroyed_sections.is_empty():
		return true

	var section_key := Vector3i(x >> 3, y >> 3, z >> 3)
	if not destroyed_sections.has(section_key):
		return true

	var delta: PackedByteArray = destroyed_sections[section_key]
	if delta.is_empty():
		return true

	var local_index: int = (
		((z & 7) << 6)
		| ((y & 7) << 3)
		| (x & 7)
	)
	return delta[local_index] == 0


static func is_base_solid(
	x: int,
	y: int,
	z: int,
	planet_size: int,
	planet_radius: float
) -> bool:
	if (
		x < 0 or x >= planet_size
		or y < 0 or y >= planet_size
		or z < 0 or z >= planet_size
	):
		return false

	# Точная целочисленная проверка по центру вокселя.
	# Сохраняет прежнюю геометрию сферы без float-погрешностей
	# в трёх координатных произведениях.
	var dx: int = x * 2 + 1 - planet_size
	var dy: int = y * 2 + 1 - planet_size
	var dz: int = z * 2 + 1 - planet_size
	var radius_twice: int = roundi(planet_radius * 2.0)

	return (
		dx * dx + dy * dy + dz * dz
		<= radius_twice * radius_twice
	)
