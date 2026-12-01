extends StaticBody3D
class_name Planet

var settings:
    get:
        return GameConfig.SETTINGS

# Масштаб и цвет конкретного экземпляра мира.
# -1 означает, что используются локальные настройки по умолчанию.
var world_scale: int = -1
var world_terrain_color: Color

var SIZE: int:
    get:
        return CHUNK_SIZE * (
            world_scale if world_scale > 0 else settings.planet_scale
        )

var RADIUS: float:
    get:
        return 14.0 * (
            world_scale if world_scale > 0 else settings.planet_scale
        )

const CHUNK_SIZE: int = 32
const BLOCK_SIZE: float = 1.0

const SECTION_SIZE: int = 8
const SECTIONS_PER_CHUNK: int = CHUNK_SIZE / SECTION_SIZE

const DIRECTIONS: Array[Vector3i] = [
    Vector3i(1, 0, 0),
    Vector3i(-1, 0, 0),
    Vector3i(0, 1, 0),
    Vector3i(0, -1, 0),
    Vector3i(0, 0, 1),
    Vector3i(0, 0, -1)
]

const FACE_VERTICES: Array = [
    [Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(1, 0, 1)],
    [Vector3(0, 0, 1), Vector3(0, 1, 1), Vector3(0, 1, 0), Vector3(0, 0, 0)],
    [Vector3(0, 1, 1), Vector3(1, 1, 1), Vector3(1, 1, 0), Vector3(0, 1, 0)],
    [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)],
    [Vector3(1, 0, 1), Vector3(1, 1, 1), Vector3(0, 1, 1), Vector3(0, 0, 1)],
    [Vector3(0, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 0, 0)]
]

const FACE_NORMALS: Array[Vector3] = [
    Vector3.RIGHT,
    Vector3.LEFT,
    Vector3.UP,
    Vector3.DOWN,
    Vector3.BACK,
    Vector3.FORWARD
]

# chunks[key] = { root, blocks, request_id, pending_cells, build_cursor }
# blocks[cell] = StaticBody3D for a currently visible block.
var chunks: Dictionary = {}

# Глобальное хранилище изменений.
# Ключ — глобальная координата секции.
# Значение — PackedByteArray из 512 элементов.
const PlanetBlockStoreScript = preload("res://World/Planet/planet_block_store.gd")
var block_store = PlanetBlockStoreScript.new()

var terrain_material: StandardMaterial3D

# ID источника -> { center: Vector3i, above: Array[Vector3i] }.

# Кэш расстояний сбрасывается только при изменении центров источников.

var chunk_queue: Array[Vector3i] = []
var active_chunk_requests: Dictionary = {}
var completed_chunk_data: Dictionary = {}
var completed_mutex := Mutex.new()
var worker_task_ids: Dictionary = {}
var next_request_id: int = 0


# -----------------------------------------------------------------------------
# SECTION AND GEOMETRY HELPERS
# -----------------------------------------------------------------------------

const SECTION_GEOMETRY = preload("res://World/Planet/planet_section_geometry.gd")
const CHUNK_GEOMETRY = preload("res://World/Planet/planet_chunk_geometry.gd")
const COORDINATES = preload("res://World/Planet/planet_coordinates.gd")
const PLANET_SHAPE = preload("res://World/Planet/planet_shape.gd")
const GEOMETRY_CACHE_SCRIPT = preload("res://World/Planet/planet_geometry_cache.gd")

var chunk_manager
var section_manager
var geometry_cache


# Временные грани, появившиеся после разрушения блоков.
# chunk_key -> section_key -> данные временной геометрии.


func _add_temporary_face(
    chunk_key: Vector3i,
    section_key: Vector3i,
    cell: Vector3i,
    face_index: int
) -> void:
    if not chunks.has(chunk_key):
        return

    var chunk_data: Dictionary = chunks[chunk_key]
    var chunk_root: Node3D = chunk_data["root"]

    SECTION_GEOMETRY.add_temporary_face(
        chunk_data,
        chunk_root,
        chunk_key,
        section_key,
        cell,
        CHUNK_SIZE,
        SECTION_SIZE,
        face_index,
        FACE_VERTICES,
        FACE_NORMALS,
        terrain_material
    )


func _clear_temporary_section_faces(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> void:
    if not chunks.has(chunk_key):
        return

    var chunk_data: Dictionary = chunks[chunk_key]

    SECTION_GEOMETRY.clear_temporary_section_faces(
        chunk_data,
        section_key
    )


func _enter_tree() -> void:
    # Менеджеры создаются до первого _process и доступны даже если
    # Planet добавили в дерево во время сетевой инициализации.
    _ensure_managers()


func _ensure_managers() -> void:
    if not is_instance_valid(chunk_manager):
        chunk_manager = PlanetChunkManager.new(self)

    if not is_instance_valid(section_manager):
        section_manager = PlanetSectionManager.new(self)

    if not is_instance_valid(geometry_cache):
        geometry_cache = GEOMETRY_CACHE_SCRIPT.new()


func _ready() -> void:
    _ensure_managers()
    add_to_group("planet")

    world_terrain_color = settings.terrain_color

    terrain_material = StandardMaterial3D.new()
    terrain_material.albedo_color = world_terrain_color
    terrain_material.roughness = 1.0
    terrain_material.cull_mode = BaseMaterial3D.CULL_DISABLED



func _process(_delta: float) -> void:
    _ensure_managers()

    collect_finished_worker_tasks()
    section_manager.collect_finished_section_tasks()

    start_chunk_jobs()
    section_manager.start_section_jobs()

    apply_completed_chunk_data()
    section_manager.apply_completed_section_data()

    _process_pending_initial_sections()


func make_section_id(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> Vector3i:
    return section_manager.make_section_id(chunk_key, section_key)

func queue_section_rebuild(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> void:
    section_manager.queue_section_rebuild(chunk_key, section_key)

func create_section_snapshot(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> PackedByteArray:
    return section_manager.create_section_snapshot(chunk_key, section_key)

func _exit_tree() -> void:
    # Не позволяем фоновым задачам обращаться к объекту после его удаления.
    for task_id_variant in worker_task_ids.keys():
        var task_id: int = int(task_id_variant)
        WorkerThreadPool.wait_for_task_completion(task_id)
    worker_task_ids.clear()

    if is_instance_valid(section_manager):
        section_manager.wait_for_tasks()

func collect_finished_worker_tasks() -> void:
    var finished_ids: Array[int] = []

    for task_id_variant in worker_task_ids.keys():
        var task_id: int = int(task_id_variant)
        if WorkerThreadPool.is_task_completed(task_id):
            WorkerThreadPool.wait_for_task_completion(task_id)
            finished_ids.append(task_id)

    for task_id in finished_ids:
        var task_data: Dictionary = worker_task_ids[task_id]
        worker_task_ids.erase(task_id)

        var key: Vector3i = task_data["key"]
        var request_id: int = int(task_data["request_id"])

        # Завершённая задача должна была опубликовать результат.
        # Проверяем это под тем же Mutex, который использует worker.
        completed_mutex.lock()
        var has_result: bool = completed_chunk_data.has(request_id)
        completed_mutex.unlock()

        if has_result:
            continue

        # Не затрагиваем более новый запрос или уже выгруженный чанк.
        if active_chunk_requests.get(key, -1) != request_id:
            continue

        active_chunk_requests.erase(key)

        if not chunks.has(key):
            continue

        var chunk_data: Dictionary = chunks[key]
        if int(chunk_data.get("request_id", -1)) != request_id:
            continue

        push_warning(
            "Chunk worker finished without a result. Re-queueing chunk: %s"
            % str(key)
        )
        chunk_manager.enqueue_chunk(key)


# -----------------------------------------------------------------------------
# BACKGROUND CHUNK SCAN
# В фоне вычисляется только список видимых блоков. SceneTree и физика не трогаются.
# -----------------------------------------------------------------------------

func start_chunk_jobs() -> void:
    var started: int = 0

    while (
        started < settings.max_chunks_per_frame
        # Считаем реальные задачи, включая работу по уже выгруженным чанкам.
        and worker_task_ids.size() < settings.max_parallel_chunks
        and not chunk_queue.is_empty()
    ):
        # Сначала генерируем чанк, ближайший к игроку.
        var key: Vector3i = chunk_manager.pop_nearest_queued_chunk()

        if not chunks.has(key):
            continue
        if active_chunk_requests.has(key):
            continue

        next_request_id += 1
        var request_id: int = next_request_id
        var chunk_data: Dictionary = chunks[key]
        chunk_data["request_id"] = request_id

        # Один и тот же снимок используется для проверки кэша и генерации.
        var delta_snapshot := create_chunk_delta_snapshot(key)
        var cache_signature: String = geometry_cache.make_signature(delta_snapshot)
        var cached_sections: Dictionary = geometry_cache.load_chunk(
            key,
            cache_signature,
            SIZE,
            RADIUS
        )

        if not cached_sections.is_empty():
            chunk_data["pending_section_data"] = cached_sections
            chunk_data["pending_section_keys"] = cached_sections.keys()
            chunk_data["section_build_cursor"] = 0
            chunk_data["cache_signature"] = cache_signature
            started += 1
            continue

        active_chunk_requests[key] = request_id

        var task_id: int = WorkerThreadPool.add_task(
            _build_visible_cells.bind(
                key,
                delta_snapshot,
                request_id,
                SIZE,
                RADIUS,
                cache_signature
            ),
            false,
            "Build voxel chunk geometry"
        )
        worker_task_ids[task_id] = {
            "key": key,
            "request_id": request_id
        }
        started += 1


func _build_visible_cells(
    key: Vector3i,
    delta_snapshot: Dictionary,
    request_id: int,
    planet_size: int,
    planet_radius: float,
    cache_signature: String
) -> void:
    # В worker передаются только снимок данных и неизменяемые параметры.
    # Модуль геометрии не обращается к Planet или SceneTree.
    var section_build_data: Dictionary = CHUNK_GEOMETRY.build_visible_sections(
        key,
        delta_snapshot,
        planet_size,
        planet_radius,
        CHUNK_SIZE,
        SECTION_SIZE,
        FACE_VERTICES,
        FACE_NORMALS
    )

    # Публикуем готовые данные главному потоку.
    completed_mutex.lock()

    completed_chunk_data[request_id] = {
        "key": key,
        "request_id": request_id,
        "cache_signature": cache_signature,
        "section_build_data": section_build_data
    }

    completed_mutex.unlock()


func apply_completed_chunk_data() -> void:
    completed_mutex.lock()

    if completed_chunk_data.is_empty():
        completed_mutex.unlock()
        return

    var result_ids: Array = completed_chunk_data.keys()
    var result_id: int = int(result_ids[0])
    var result: Dictionary = completed_chunk_data[result_id]

    completed_chunk_data.erase(result_id)

    completed_mutex.unlock()

    var key: Vector3i = result["key"]
    var request_id: int = int(result["request_id"])

    if active_chunk_requests.get(key, -1) == request_id:
        active_chunk_requests.erase(key)

    if not chunks.has(key):
        return

    var chunk_data: Dictionary = chunks[key]

    if int(chunk_data["request_id"]) != request_id:
        return

    var section_build_data: Dictionary = result["section_build_data"]
    var cache_signature: String = str(result["cache_signature"])

    # Если данные мира изменились, пока worker строил чанк, не применяем устаревший меш.
    var current_signature: String = geometry_cache.make_signature(
        create_chunk_delta_snapshot(key)
    )
    if current_signature != cache_signature:
        chunk_manager.enqueue_chunk(key, true)
        return

    # Сохраняем чистый результат worker до установки Mesh/Collision в SceneTree.
    geometry_cache.store_chunk(
        key,
        cache_signature,
        section_build_data,
        SIZE,
        RADIUS
    )

    chunk_data["pending_section_data"] = section_build_data
    chunk_data["pending_section_keys"] = section_build_data.keys()
    chunk_data["section_build_cursor"] = 0

func _process_pending_initial_sections() -> void:
    var budget: int = settings.sections_per_frame

    # Сортируем только чанки, у которых действительно ожидает геометрия.
    var chunk_keys: Array[Vector3i] = []
    for key_variant in chunks.keys():
        var key: Vector3i = key_variant
        var chunk_data: Dictionary = chunks[key]
        if chunk_data.has("pending_section_keys"):
            chunk_keys.append(key)

    if chunk_keys.is_empty():
        return

    chunk_keys.sort_custom(chunk_manager._sort_chunk_keys_near_player)

    for key in chunk_keys:
        if budget <= 0:
            break

        if not chunks.has(key):
            continue

        var chunk_data: Dictionary = chunks[key]

        var section_keys: Array = chunk_data["pending_section_keys"]
        var section_build_data: Dictionary = chunk_data["pending_section_data"]

        # Сначала устанавливаем секции, ближайшие к точным позициям источников.
        if int(chunk_data.get("section_build_cursor", 0)) == 0:
            section_keys.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
                return (
                    chunk_manager.section_priority_distance(key, a)
                    < chunk_manager.section_priority_distance(key, b)
                )
            )

        var cursor: int = int(chunk_data["section_build_cursor"])

        while cursor < section_keys.size() and budget > 0:
            var section_key: Vector3i = section_keys[cursor]

            var section_data: Dictionary = section_build_data[section_key]

            var install_started_usec: int = Time.get_ticks_usec()
            _finish_section_geometry(
                key,
                section_key,
                section_data["vertices"],
                section_data["normals"]
            )
            section_manager.geometry_install_time_ms += float(Time.get_ticks_usec() - install_started_usec) / 1000.0

            cursor += 1
            budget -= 1

        chunk_data["section_build_cursor"] = cursor

        if cursor >= section_keys.size():
            chunk_data.erase("pending_section_keys")
            chunk_data.erase("pending_section_data")
            chunk_data.erase("section_build_cursor")

            chunk_data["generated"] = true

func get_section_key(cell: Vector3i) -> Vector3i:
    return COORDINATES.get_section_key(
        cell,
        CHUNK_SIZE,
        SECTION_SIZE
    )


func get_section_origin(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> Vector3i:
    return COORDINATES.get_section_origin(
        chunk_key,
        section_key,
        CHUNK_SIZE,
        SECTION_SIZE
    )


func get_section_owner(cell: Vector3i) -> Vector3i:
    return index_to_chunk(cell)

# -----------------------------------------------------------------------------
# BLOCK VISUALS AND COLLISION
# -----------------------------------------------------------------------------

func is_block_visible(cell: Vector3i) -> bool:
    if not is_solid(cell.x, cell.y, cell.z):
        return false

    for direction: Vector3i in DIRECTIONS:
        if not is_solid(
            cell.x + direction.x,
            cell.y + direction.y,
            cell.z + direction.z
        ):
            return true

    return false


# -----------------------------------------------------------------------------
# CHUNK MESH AND COLLISION
# -----------------------------------------------------------------------------


func _finish_section_geometry(
    chunk_key: Vector3i,
    section_key: Vector3i,
    vertices: PackedVector3Array,
    normals: PackedVector3Array
) -> void:
    if not chunks.has(chunk_key):
        return

    var chunk_data: Dictionary = chunks[chunk_key]
    var chunk_root: Node3D = chunk_data["root"]

    # Любая успешно применённая геометрия заменяет временные грани секции.
    # Это также покрывает первоначальную генерацию чанка и пустые секции.
    _clear_temporary_section_faces(chunk_key, section_key)

    # Пустая секция не нуждается в меше.
    if vertices.is_empty():
        _clear_section_geometry(chunk_key, section_key)
        return

    # Создание узлов вынесено в отдельный класс.
    # Вызов остаётся в главном потоке.
    var new_section: Dictionary = SECTION_GEOMETRY.create(
        chunk_root,
        section_key,
        SECTION_SIZE,
        vertices,
        normals,
        terrain_material
    )

    # Сохраняем старую секцию до установки новой.
    var sections: Dictionary = chunk_data["sections"]
    var old_section: Dictionary = sections.get(section_key, {})

    # Устанавливаем новую геометрию.
    sections[section_key] = new_section
    chunk_data["sections"] = sections

    # Только теперь удаляем старую геометрию.
    if not old_section.is_empty():
        var old_root: Node3D = old_section.get("root")

        if is_instance_valid(old_root):
            old_root.queue_free()



# -----------------------------------------------------------------------------
# BLOCK STORAGE AND MINING
# -----------------------------------------------------------------------------

func get_planet_center() -> Vector3:
    return Vector3(SIZE, SIZE, SIZE) * 0.5


func get_min_shape_radius() -> float:
    return RADIUS * (1.0 - PLANET_SHAPE.MAX_DISPLACEMENT_RATIO)


func get_max_shape_radius() -> float:
    return PLANET_SHAPE.maximum_surface_radius(RADIUS)


func get_surface_radius(direction: Vector3) -> float:
    return PLANET_SHAPE.surface_radius(direction, RADIUS)


func is_solid(x: int, y: int, z: int) -> bool:
    return PLANET_SHAPE.is_solid(
        x,
        y,
        z,
        SIZE,
        RADIUS,
        block_store.section_deltas
    )



func destroy_block(
    cell: Vector3i,
    immediate_visual: bool = false
) -> bool:
    if not is_solid(cell.x, cell.y, cell.z):
        return false

    set_block_destroyed(cell)

    var chunk_key := index_to_chunk(cell)
    var section_key := get_section_key(cell)

    # При локальном предсказании сразу обновляем только одну секцию 8×8×8.
    # Серверная добыча и обычные обновления остаются асинхронными.
    var rebuilt_immediately := false
    if immediate_visual:
        rebuilt_immediately = section_manager.rebuild_section_immediately(
            chunk_key,
            section_key
        )

    if not rebuilt_immediately:
        rebuild_section_geometry(chunk_key, section_key)

    # Открываем грани соседних секций временной геометрией.
    for direction_index in range(6):
        var direction: Vector3i = DIRECTIONS[direction_index]
        var neighbor := cell + direction

        if not is_solid(
            neighbor.x,
            neighbor.y,
            neighbor.z
        ):
            continue

        var neighbor_chunk := index_to_chunk(neighbor)
        var neighbor_section := get_section_key(neighbor)

        # Грань соседа, направленная к разрушенному блоку.
        var face_index: int = direction_index ^ 1

        # Внутри синхронно обновлённой секции открытая грань уже есть.
        # Временный меш нужен только для соседних секций, пока они перестраиваются.
        var same_section := (
            neighbor_chunk == chunk_key
            and neighbor_section == section_key
        )

        if not same_section or not rebuilt_immediately:
            _add_temporary_face(
                neighbor_chunk,
                neighbor_section,
                neighbor,
                face_index
            )

        # Если сосед находится в другой секции,
        # ставим её на фоновую перестройку.
        if not same_section:
            rebuild_section_geometry(
                neighbor_chunk,
                neighbor_section
            )

    return true


func index_to_chunk(cell: Vector3i) -> Vector3i:
    return COORDINATES.index_to_chunk(
        cell,
        CHUNK_SIZE
    )


func get_cell(world_position: Vector3) -> Vector3i:
    var local_position: Vector3 = to_local(world_position)
    return Vector3i(
        floori(local_position.x / BLOCK_SIZE),
        floori(local_position.y / BLOCK_SIZE),
        floori(local_position.z / BLOCK_SIZE)
    )


func get_mined_cell(
    ray_origin: Vector3,
    ray_direction: Vector3,
    max_distance: float = 100.0
) -> Vector3i:

    var origin: Vector3 = to_local(ray_origin)

    var direction: Vector3 = (
        to_local(ray_origin + ray_direction.normalized()) - origin
    ).normalized()

    var cell := Vector3i(
        floori(origin.x),
        floori(origin.y),
        floori(origin.z)
    )

    var step := Vector3i(
        1 if direction.x > 0.0 else (-1 if direction.x < 0.0 else 0),
        1 if direction.y > 0.0 else (-1 if direction.y < 0.0 else 0),
        1 if direction.z > 0.0 else (-1 if direction.z < 0.0 else 0)
    )

    var t_delta := Vector3(
        INF if direction.x == 0.0 else abs(1.0 / direction.x),
        INF if direction.y == 0.0 else abs(1.0 / direction.y),
        INF if direction.z == 0.0 else abs(1.0 / direction.z)
    )

    var t_max := Vector3(
        INF if direction.x == 0.0 else (cell.x + (1 if step.x > 0 else 0) - origin.x) / direction.x,
        INF if direction.y == 0.0 else (cell.y + (1 if step.y > 0 else 0) - origin.y) / direction.y,
        INF if direction.z == 0.0 else (cell.z + (1 if step.z > 0 else 0) - origin.z) / direction.z
    )

    var distance := 0.0

    while distance <= max_distance:
        if is_solid(cell.x, cell.y, cell.z):
            return cell

        if t_max.x < t_max.y and t_max.x < t_max.z:
            distance = t_max.x
            t_max.x += t_delta.x
            cell.x += step.x

        elif t_max.y < t_max.z:
            distance = t_max.y
            t_max.y += t_delta.y
            cell.y += step.y

        else:
            distance = t_max.z
            t_max.z += t_delta.z
            cell.z += step.z

    return Vector3i(-1, -1, -1)


func mine(
    ray_origin: Vector3,
    ray_direction: Vector3,
    max_distance: float = 100.0
) -> bool:

    var cell := get_mined_cell(
        ray_origin,
        ray_direction,
        max_distance
    )

    if cell == Vector3i(-1, -1, -1):
        return false

    return destroy_block(cell)


func has_collision_at(world_position: Vector3) -> bool:
    var cell: Vector3i = get_cell(world_position)
    var chunk_key: Vector3i = index_to_chunk(cell)

    if not chunks.has(chunk_key):
        return false

    var chunk_data: Dictionary = chunks[chunk_key]

    if not bool(chunk_data.get("generated", false)):
        return false

    return is_block_visible(cell)


# -----------------------------------------------------------------------------
# CHUNK STREAMING
# -----------------------------------------------------------------------------



func update_streaming(world_position: Vector3) -> void:
    # Совместимость со старым вызовом для одного локального игрока.
    chunk_manager.update_streaming_sources({"local": world_position})


func update_streaming_sources(sources: Dictionary) -> void:
    chunk_manager.update_streaming_sources(sources)


func is_chunk_ready_at(world_position: Vector3) -> bool:
    return chunk_manager.is_chunk_ready_at(world_position)


func _clear_section_geometry(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> void:
    if not chunks.has(chunk_key):
        return

    var chunk_data: Dictionary = chunks[chunk_key]
    var sections: Dictionary = chunk_data["sections"]

    if not sections.has(section_key):
        return

    var section_data: Dictionary = sections[section_key]

    var root: Node3D = section_data["root"]

    if is_instance_valid(root):
        var body: StaticBody3D = section_data["physics_body"]

        if is_instance_valid(body):
            body.collision_layer = 0
            body.collision_mask = 0

        root.queue_free()

    sections.erase(section_key)


func rebuild_section_geometry(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> void:
    queue_section_rebuild(chunk_key, section_key)


    


func get_global_section_key(cell: Vector3i) -> Vector3i:
    return block_store.get_global_section_key(cell)


func get_local_section_index(cell: Vector3i) -> int:
    return block_store.get_local_section_index(cell)


func get_section_deltas_snapshot() -> Dictionary:
    return block_store.get_snapshot()


func apply_section_delta(
    section_key: Vector3i,
    delta: PackedByteArray
) -> bool:
    return block_store.apply_section_delta(section_key, delta)


func is_block_destroyed(cell: Vector3i) -> bool:
    return block_store.is_destroyed(cell)


func set_block_destroyed(cell: Vector3i) -> void:
    block_store.set_destroyed(cell)


func restore_block(
    cell: Vector3i,
    immediate_visual: bool = false
) -> bool:
    # Используется для отмены клиентского предсказания,
    # если сервер отклонил добычу или выбрал другую ячейку.
    if not block_store.restore_destroyed(cell):
        return false

    # Перестраиваем секцию блока и секции соседей:
    # это также удалит временные открытые грани, созданные при prediction.
    var affected_cells: Array[Vector3i] = [cell]
    for direction in DIRECTIONS:
        affected_cells.append(cell + direction)

    var queued_sections_to_rebuild: Dictionary = {}

    for affected_cell in affected_cells:
        if not is_solid(
            affected_cell.x,
            affected_cell.y,
            affected_cell.z
        ):
            continue

        var chunk_key := index_to_chunk(affected_cell)
        var section_key := get_section_key(affected_cell)
        var section_id_to_rebuild := make_section_id(
            chunk_key,
            section_key
        )

        if queued_sections_to_rebuild.has(section_id_to_rebuild):
            continue

        queued_sections_to_rebuild[section_id_to_rebuild] = true

        if (
            immediate_visual
            and section_id_to_rebuild == make_section_id(
                index_to_chunk(cell),
                get_section_key(cell)
            )
        ):
            if not section_manager.rebuild_section_immediately(
                chunk_key,
                section_key
            ):
                rebuild_section_geometry(chunk_key, section_key)
        else:
            rebuild_section_geometry(chunk_key, section_key)

    return true


func create_chunk_delta_snapshot(
    chunk_key: Vector3i
) -> Dictionary:
    return block_store.create_chunk_snapshot(
        chunk_key,
        SECTIONS_PER_CHUNK
    )


# ============================================================
# DEBUG STATISTICS
# ============================================================

func get_debug_stats() -> Dictionary:
    _ensure_managers()

    var generated_chunks := 0
    var generating_chunks := 0
    var pending_initial_sections := 0
    var temporary_sections := 0

    # Статистика загруженных чанков.
    for chunk_key in chunks:
        var chunk_data: Dictionary = chunks[chunk_key]

        if bool(chunk_data.get("generated", false)):
            generated_chunks += 1
        else:
            generating_chunks += 1

        # Секции, которые ещё предстоит создать
        # при первоначальной генерации чанка.
        var pending_keys: Array = chunk_data.get(
            "pending_section_keys", []
        )
        var build_cursor: int = int(
            chunk_data.get("section_build_cursor", 0)
        )

        pending_initial_sections += maxi(
            0,
            pending_keys.size() - build_cursor
        )

        # Секции с временной геометрией после копания.
        var temp_faces: Dictionary = chunk_data.get(
            "temporary_faces", {}
        )
        temporary_sections += temp_faces.size()

    # Получаем количество результатов, ожидающих обработки.
    # Словари защищены Mutex, поэтому читаем их под блокировкой.
    completed_mutex.lock()
    var waiting_chunk_results := completed_chunk_data.size()
    completed_mutex.unlock()

    var section_stats: Dictionary = section_manager.get_debug_stats()

    # Производительность.
    var fps := Engine.get_frames_per_second()

    var process_ms := (
        Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
    )

    var physics_ms := (
        Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
    )

    var physics_objects := Performance.get_monitor(
        Performance.PHYSICS_3D_ACTIVE_OBJECTS
    )

    var collision_pairs := Performance.get_monitor(
        Performance.PHYSICS_3D_COLLISION_PAIRS
    )

    # Формируем текстовые блоки для интерфейса.
    var performance_text := """
FPS: %d
Process: %.2f ms
Physics: %.2f ms
Physics objects: %d
Collision pairs: %d
""" % [
        fps,
        process_ms,
        physics_ms,
        physics_objects,
        collision_pairs
    ]

    var cache_stats: Dictionary = geometry_cache.get_debug_stats()

    var chunk_text := """
Loaded chunks: %d
Generated chunks: %d
Generating chunks: %d

Chunk queue: %d
Chunk worker tasks: %d
Active chunk requests: %d
Waiting chunk results: %d

Initial sections pending: %d
Center chunk: %s

Geometry cache: %d hits / %d misses / %d writes / %d read errors
""" % [
        chunks.size(),
        generated_chunks,
        generating_chunks,

        chunk_queue.size(),
        worker_task_ids.size(),
        active_chunk_requests.size(),
        waiting_chunk_results,

        pending_initial_sections,
        str(chunk_manager.last_center_chunk),

        cache_stats["hits"],
        cache_stats["misses"],
        cache_stats["writes"],
        cache_stats["read_errors"]
    ]

    var section_text := """
Section queue: %d
Queued sections: %d

Section worker tasks: %d
Active section requests: %d
Waiting section results: %d
Built in workers / awaiting display: %d
Installed this frame: %d

Geometry install total (mesh + collision): %.2f ms

Temporary sections: %d
""" % [
        section_stats["queue"],
        section_stats["queued"],

        section_stats["worker_tasks"],
        section_stats["active_requests"],
        section_stats["waiting_results"],
        section_stats["waiting_results"],
        section_stats["installed_last_frame"],

        section_stats["geometry_install_ms_total"],

        temporary_sections
    ]

    return {
        "performance": performance_text,
        "chunks": chunk_text,
        "sections": section_text
    }

func configure_world(
    server_scale: int,
    server_terrain_color: Color
) -> bool:
    if server_scale < 1 or server_scale > 1000:
        push_error("Invalid planet scale: %d" % server_scale)
        return false

    if not chunks.is_empty():
        push_error("Cannot configure planet after chunk loading!")
        return false

    # Новый серверный снимок полностью заменяет старые изменения мира.
    # configure_world вызывается до генерации чанков на клиенте.
    block_store.clear()

    # Настраиваем только этот экземпляр планеты.
    # Общий GameSettings ресурс не изменяется.
    world_scale = server_scale
    world_terrain_color = server_terrain_color

    if is_instance_valid(terrain_material):
        terrain_material.albedo_color = world_terrain_color

    chunk_manager.reset()

    return true

