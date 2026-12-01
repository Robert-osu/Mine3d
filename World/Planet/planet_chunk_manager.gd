extends RefCounted
class_name PlanetChunkManager

# Управляет жизненным циклом чанков и областью их потоковой загрузки.
# Данные чанков и очередь фонового сканирования пока остаются в Planet:
# их используют генератор видимых блоков и система секций.
var planet

var streaming_source_cache: Dictionary = {}
var streaming_centers: Array[Vector3i] = []
var streaming_source_positions: Array[Vector3] = []
var streaming_required_chunks: Dictionary = {}
var chunk_priority_cache: Dictionary = {}
var last_center_chunk := Vector3i(-999999, -999999, -999999)


func _init(planet_node) -> void:
    planet = planet_node


func reset() -> void:
    streaming_source_cache.clear()
    streaming_centers.clear()
    streaming_source_positions.clear()
    streaming_required_chunks.clear()
    chunk_priority_cache.clear()
    last_center_chunk = Vector3i(-999999, -999999, -999999)


func update_streaming_sources(sources: Dictionary) -> void:
    # Сначала обновляем компактное описание области каждого источника.
    # ID обязателен: он позволяет обнаруживать добавление и удаление игроков.
    var next_source_cache: Dictionary = {}
    var next_centers: Array[Vector3i] = []
    var next_source_positions: Array[Vector3] = []

    for source_id in sources:
        var world_position: Variant = sources[source_id]
        if typeof(world_position) != TYPE_VECTOR3:
            push_warning("Ignoring invalid streaming source: %s" % str(source_id))
            continue

        var source_position: Vector3 = world_position
        var local_position: Vector3 = planet.to_local(source_position)
        var radial_direction: Vector3 = local_position - planet.get_planet_center()

        if radial_direction.length_squared() < 0.0001:
            continue

        radial_direction = radial_direction.normalized()

        var center_chunk := Vector3i(
            floori(local_position.x / planet.CHUNK_SIZE),
            floori(local_position.y / planet.CHUNK_SIZE),
            floori(local_position.z / planet.CHUNK_SIZE)
        )

        var above_chunks: Array[Vector3i] = []
        for i in range(1, planet.settings.air_chunks_above + 1):
            var above_chunk := center_chunk + Vector3i(
                roundi(radial_direction.x * i),
                roundi(radial_direction.y * i),
                roundi(radial_direction.z * i)
            )

            if is_valid_chunk(above_chunk):
                above_chunks.append(above_chunk)

        next_source_cache[source_id] = {
            "center": center_chunk,
            "above": above_chunks
        }
        next_centers.append(center_chunk)
        next_source_positions.append(local_position)

    # Перестраиваем области только при добавлении/удалении источника
    # или изменении его центрального/воздушных чанков.
    var sources_changed: bool = (
        next_source_cache.size() != streaming_source_cache.size()
    )

    if not sources_changed:
        for source_id in next_source_cache:
            if not streaming_source_cache.has(source_id):
                sources_changed = true
                break

            var next_data: Dictionary = next_source_cache[source_id]
            var previous_data: Dictionary = streaming_source_cache[source_id]

            if (
                next_data["center"] != previous_data["center"]
                or next_data["above"] != previous_data["above"]
            ):
                sources_changed = true
                break

    streaming_centers = next_centers
    streaming_source_positions = next_source_positions

    # Сохраняем поле для отладочной статистики.
    if streaming_centers.is_empty():
        last_center_chunk = Vector3i(-999999, -999999, -999999)
    else:
        last_center_chunk = streaming_centers[0]

    if sources_changed:
        streaming_source_cache = next_source_cache
        chunk_priority_cache.clear()
        streaming_required_chunks.clear()

        # Объединяем загрузочные области всех источников.
        for source_data_variant in streaming_source_cache.values():
            var source_data: Dictionary = source_data_variant
            var center_chunk: Vector3i = source_data["center"]

            for z in range(-planet.settings.load_radius, planet.settings.load_radius + 1):
                for y in range(-planet.settings.load_radius, planet.settings.load_radius + 1):
                    for x in range(-planet.settings.load_radius, planet.settings.load_radius + 1):
                        var key := center_chunk + Vector3i(x, y, z)

                        if not is_valid_chunk(key):
                            continue

                        if not chunk_intersects_planet(key):
                            continue

                        streaming_required_chunks[key] = true

            for above_chunk: Vector3i in source_data["above"]:
                streaming_required_chunks[above_chunk] = true

        # Создаём каждый необходимый чанк только один раз,
        # даже если области нескольких игроков пересекаются.
        for key_variant in streaming_required_chunks:
            var key: Vector3i = key_variant
            if not planet.chunks.has(key):
                create_chunk(key)

    if sources_changed:
        # Сохраняем уже загруженные чанки в unload_radius любого источника.
        # Это также удерживает чанк, который был загружен другой областью.
        var retained_chunks: Dictionary = streaming_required_chunks.duplicate()
        var loaded_keys: Array = planet.chunks.keys()

        for key_variant in loaded_keys:
            var key: Vector3i = key_variant

            for center_chunk in streaming_centers:
                if (
                    absi(key.x - center_chunk.x) <= planet.settings.unload_radius
                    and absi(key.y - center_chunk.y) <= planet.settings.unload_radius
                    and absi(key.z - center_chunk.z) <= planet.settings.unload_radius
                ):
                    retained_chunks[key] = true
                    break

        # Выгружаем только те чанки, которые больше не нужны ни одному источнику.
        for key_variant in loaded_keys:
            var key: Vector3i = key_variant
            if not retained_chunks.has(key):
                unload_chunk(key)


func is_valid_chunk(key: Vector3i) -> bool:
    var max_chunks: int = ceili(float(planet.SIZE) / planet.CHUNK_SIZE)
    return (
        key.x >= 0 and key.x < max_chunks
        and key.y >= 0 and key.y < max_chunks
        and key.z >= 0 and key.z < max_chunks
    )


func chunk_intersects_planet(key: Vector3i) -> bool:
    var bounds := _get_chunk_bounds(key)
    var closest: Vector3 = planet.get_planet_center().clamp(
        bounds["min"],
        bounds["max"]
    )
    var min_distance_squared: float = closest.distance_squared_to(
        planet.get_planet_center()
    )

    # Загружаем логические чанки внутри планеты, чтобы копание вглубь
    # работало. Полностью внутренние чанки будут сразу помечены generated
    # и не будут проходить дорогую визуальную генерацию.
    var max_radius: float = planet.get_max_shape_radius()
    return min_distance_squared <= max_radius * max_radius


func _get_chunk_bounds(key: Vector3i) -> Dictionary:
    var chunk_min := Vector3(
        key.x * planet.CHUNK_SIZE,
        key.y * planet.CHUNK_SIZE,
        key.z * planet.CHUNK_SIZE
    )
    return {
        "min": chunk_min,
        "max": chunk_min + Vector3.ONE * planet.CHUNK_SIZE
    }


func _chunk_max_distance_squared(bounds: Dictionary) -> float:
    var center: Vector3 = planet.get_planet_center()
    var chunk_min: Vector3 = bounds["min"]
    var chunk_max: Vector3 = bounds["max"]
    var farthest_offset := Vector3(
        maxf(absf(chunk_min.x - center.x), absf(chunk_max.x - center.x)),
        maxf(absf(chunk_min.y - center.y), absf(chunk_max.y - center.y)),
        maxf(absf(chunk_min.z - center.z), absf(chunk_max.z - center.z))
    )
    return farthest_offset.length_squared()


func chunk_is_fully_inside_solid_core(key: Vector3i) -> bool:
    var bounds := _get_chunk_bounds(key)
    var min_radius: float = planet.get_min_shape_radius()
    return _chunk_max_distance_squared(bounds) <= min_radius * min_radius


func chunk_is_fully_outside_planet(key: Vector3i) -> bool:
    var bounds := _get_chunk_bounds(key)
    var center: Vector3 = planet.get_planet_center()
    var closest: Vector3 = center.clamp(bounds["min"], bounds["max"])
    var max_radius: float = planet.get_max_shape_radius()
    return closest.distance_squared_to(center) > max_radius * max_radius


func create_chunk(key: Vector3i) -> void:
    var root := Node3D.new()
    root.name = "Chunk_%d_%d_%d" % [key.x, key.y, key.z]

    root.position = Vector3(
        key.x * planet.CHUNK_SIZE,
        key.y * planet.CHUNK_SIZE,
        key.z * planet.CHUNK_SIZE
    )

    planet.add_child(root)

    # Внутренний объём гарантированно сплошной, а внешний — гарантированно
    # пустой. Для них не нужен скан 34^3 и построение 32^3 геометрии.
    # Чанк всё равно остаётся в planet.chunks: при копании вглубь его
    # секции можно перестраивать обычным section mesher.
    var needs_surface_geometry: bool = (
        not chunk_is_fully_inside_solid_core(key)
        and not chunk_is_fully_outside_planet(key)
    )

    planet.chunks[key] = {
        "root": root,
        "sections": {},
        "request_id": -1,
        "generated": not needs_surface_geometry
    }

    if needs_surface_geometry:
        enqueue_chunk(key, false)


func unload_chunk(key: Vector3i) -> void:
    if not planet.chunks.has(key):
        return

    var chunk_data: Dictionary = planet.chunks[key]
    var root: Node3D = chunk_data["root"]
    root.queue_free()

    # Очистка очереди и инвалидация фоновых запросов принадлежат менеджеру секций.
    planet.section_manager.invalidate_chunk(key)

    planet.chunks.erase(key)
    planet.chunk_queue.erase(key)
    planet.active_chunk_requests.erase(key)
    chunk_priority_cache.erase(key)


func section_priority_distance(chunk_key: Vector3i, section_key: Vector3i) -> float:
    var section_origin: Vector3i = (
        chunk_key * planet.CHUNK_SIZE
        + section_key * planet.SECTION_SIZE
    )
    var section_center: Vector3 = Vector3(section_origin) + Vector3.ONE * (float(planet.SECTION_SIZE) * 0.5)

    var best_distance_squared: float = INF
    for source_position in streaming_source_positions:
        best_distance_squared = minf(
            best_distance_squared,
            section_center.distance_squared_to(source_position)
        )
    return best_distance_squared


func chunk_priority_distance(key: Vector3i) -> int:
    # Кэш устраняет повторный перебор источников при сортировке
    # и выборе каждого следующего чанка из очереди.
    if chunk_priority_cache.has(key):
        return int(chunk_priority_cache[key])

    var best_distance: int = 2147483647

    for center_chunk in streaming_centers:
        var dx: int = key.x - center_chunk.x
        var dy: int = key.y - center_chunk.y
        var dz: int = key.z - center_chunk.z
        var distance: int = dx * dx + dy * dy + dz * dz

        if distance < best_distance:
            best_distance = distance

    chunk_priority_cache[key] = best_distance
    return best_distance


func _sort_chunk_keys_near_player(a: Vector3i, b: Vector3i) -> bool:
    return chunk_priority_distance(a) < chunk_priority_distance(b)


func pop_nearest_queued_chunk() -> Vector3i:
    if planet.chunk_queue.is_empty():
        return Vector3i(-1, -1, -1)

    var best_index: int = 0
    var best_distance: int = chunk_priority_distance(planet.chunk_queue[0])

    for i in range(1, planet.chunk_queue.size()):
        var candidate_distance: int = chunk_priority_distance(planet.chunk_queue[i])
        if candidate_distance < best_distance:
            best_distance = candidate_distance
            best_index = i

    return planet.chunk_queue.pop_at(best_index)


func enqueue_chunk(key: Vector3i, high_priority: bool = false) -> void:
    if not planet.chunks.has(key):
        return
    planet.chunk_queue.erase(key)
    if high_priority:
        planet.chunk_queue.push_front(key)
    else:
        planet.chunk_queue.append(key)


func is_chunk_ready_at(world_position: Vector3) -> bool:
    var local_position: Vector3 = planet.to_local(world_position)

    var cell := Vector3i(
        floori(local_position.x / planet.BLOCK_SIZE),
        floori(local_position.y / planet.BLOCK_SIZE),
        floori(local_position.z / planet.BLOCK_SIZE)
    )

    var key: Vector3i = planet.index_to_chunk(cell)

    if not planet.chunks.has(key):
        return false

    var chunk_data: Dictionary = planet.chunks[key]
    return bool(chunk_data.get("generated", false))
