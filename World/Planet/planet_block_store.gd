extends RefCounted
class_name PlanetBlockStore

const SECTION_SIZE: int = 8
const SECTION_VOLUME: int = SECTION_SIZE * SECTION_SIZE * SECTION_SIZE

# Ключ — глобальная координата секции.
# Значение — PackedByteArray из 512 элементов.
var section_deltas: Dictionary = {}


func clear() -> void:
    section_deltas.clear()


func get_global_section_key(cell: Vector3i) -> Vector3i:
    return Vector3i(
        floori(float(cell.x) / SECTION_SIZE),
        floori(float(cell.y) / SECTION_SIZE),
        floori(float(cell.z) / SECTION_SIZE)
    )


func get_local_section_index(cell: Vector3i) -> int:
    var local := Vector3i(
        posmod(cell.x, SECTION_SIZE),
        posmod(cell.y, SECTION_SIZE),
        posmod(cell.z, SECTION_SIZE)
    )

    return (
        local.z * SECTION_SIZE * SECTION_SIZE
        + local.y * SECTION_SIZE
        + local.x
    )


func is_destroyed(cell: Vector3i) -> bool:
    if section_deltas.is_empty():
        return false

    var section_id := get_global_section_key(cell)
    if not section_deltas.has(section_id):
        return false

    var delta: PackedByteArray = section_deltas[section_id]
    return delta[get_local_section_index(cell)] != 0


func is_destroyed_at(x: int, y: int, z: int) -> bool:
    if section_deltas.is_empty():
        return false

    # Быстрый вариант для координат, уже проверенных на неотрицательность.
    var section_key := Vector3i(x >> 3, y >> 3, z >> 3)
    if not section_deltas.has(section_key):
        return false

    var delta: PackedByteArray = section_deltas[section_key]
    if delta.is_empty():
        return false

    var local_index: int = (
        ((z & 7) << 6)
        | ((y & 7) << 3)
        | (x & 7)
    )
    return delta[local_index] != 0


func set_destroyed(cell: Vector3i) -> void:
    var section_id := get_global_section_key(cell)
    var delta: PackedByteArray
    if section_deltas.has(section_id):
        delta = section_deltas[section_id]
    else:
        delta = PackedByteArray()

    if delta.is_empty():
        delta.resize(SECTION_VOLUME)

    delta[get_local_section_index(cell)] = 1
    section_deltas[section_id] = delta


func restore_destroyed(cell: Vector3i) -> bool:
    if not is_destroyed(cell):
        return false

    var section_id := get_global_section_key(cell)
    var delta: PackedByteArray = section_deltas[section_id]
    delta[get_local_section_index(cell)] = 0

    for value in delta:
        if value != 0:
            section_deltas[section_id] = delta
            return true

    section_deltas.erase(section_id)
    return true


func get_snapshot() -> Dictionary:
    return section_deltas.duplicate(true)


func apply_section_delta(
    section_key: Vector3i,
    delta: PackedByteArray
) -> bool:
    if delta.size() != SECTION_VOLUME:
        return false

    section_deltas[section_key] = delta.duplicate()
    return true


func create_chunk_snapshot(
    chunk_key: Vector3i,
    sections_per_chunk: int
) -> Dictionary:
    var result: Dictionary = {}
    var base := chunk_key * sections_per_chunk

    # Четыре секции чанка плюс соседние секции
    # для проверки граничных блоков.
    for z in range(base.z - 1, base.z + sections_per_chunk + 1):
        for y in range(base.y - 1, base.y + sections_per_chunk + 1):
            for x in range(base.x - 1, base.x + sections_per_chunk + 1):
                var section_id := Vector3i(x, y, z)
                var delta: Variant = section_deltas.get(section_id)
                if delta != null:
                    result[section_id] = delta

    return result
