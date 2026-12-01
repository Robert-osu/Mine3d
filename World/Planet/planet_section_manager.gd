extends RefCounted

# Управляет очередью фоновой перестройки секций и результатами WorkerThreadPool.
# Создание Mesh/Collision и изменение SceneTree остаются в Planet на главном потоке.
const SECTION_SNAPSHOT_SIZE: int = 10
const SECTION_MESHER = preload("res://World/Planet/planet_section_mesher.gd")

var planet

var section_queue: Array[Vector3i] = []
var queued_sections: Dictionary = {}
var active_section_requests: Dictionary = {}
var section_versions: Dictionary = {}
var section_worker_task_ids: Dictionary = {}
var completed_section_data: Dictionary = {}
var section_mutex: Mutex
var next_section_request_id: int = 0

# Установка результатов ограничена отдельным бюджетом главного потока.
const MAX_SECTION_INSTALLS_PER_FRAME: int = 2
var mesh_install_time_ms: float = 0.0
var collision_install_time_ms: float = 0.0
var installed_sections_last_frame: int = 0

func _init(planet_node) -> void:
    planet = planet_node
    section_mutex = Mutex.new()

func _build_section_mesh_job(
    section_id: Vector3i,
    chunk_key: Vector3i,
    section_key: Vector3i,
    request_id: int,
    version: int,
    snapshot: PackedByteArray
) -> void:

    var geometry: Dictionary = SECTION_MESHER.build(
        snapshot,
        planet.SECTION_SIZE,
        planet.DIRECTIONS,
        planet.FACE_VERTICES,
        planet.FACE_NORMALS
    )

    # Передаём результат главному потоку.
    section_mutex.lock()

    completed_section_data[request_id] = {
        "section_id": section_id,
        "chunk_key": chunk_key,
        "section_key": section_key,
        "request_id": request_id,
        "version": version,
        "vertices": geometry["vertices"],
        "normals": geometry["normals"]
    }

    section_mutex.unlock()

func make_section_id(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> Vector3i:
    return chunk_key * planet.SECTIONS_PER_CHUNK + section_key

func queue_section_rebuild(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> void:

    if not planet.chunks.has(chunk_key):
        return

    var section_id := make_section_id(
        chunk_key,
        section_key
    )

    # Каждое изменение увеличивает версию.
    var version: int = int(
        section_versions.get(section_id, 0)
    ) + 1

    section_versions[section_id] = version

    # Если секция уже стоит в очереди, не добавляем повторно.
    if queued_sections.has(section_id):
        return

    queued_sections[section_id] = true
    section_queue.append(section_id)

# Синхронно обновляет только одну готовую секцию после локального удара.
# Геометрия строится тем же mesher'ом, что и в фоновых задачах.
func rebuild_section_immediately(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> bool:
    if not planet.chunks.has(chunk_key):
        return false

    var chunk_data: Dictionary = planet.chunks[chunk_key]
    if not bool(chunk_data.get("generated", false)):
        return false

    var section_id := make_section_id(chunk_key, section_key)

    # Инвалидируем результат старой фоновой задачи и убираем дубликат из очереди.
    section_versions[section_id] = (
        int(section_versions.get(section_id, 0)) + 1
    )
    if queued_sections.has(section_id):
        queued_sections.erase(section_id)
        section_queue.erase(section_id)

    var snapshot := create_section_snapshot(chunk_key, section_key)
    var geometry: Dictionary = SECTION_MESHER.build(
        snapshot,
        planet.SECTION_SIZE,
        planet.DIRECTIONS,
        planet.FACE_VERTICES,
        planet.FACE_NORMALS
    )

    planet._clear_temporary_section_faces(chunk_key, section_key)
    planet._finish_section_geometry(
        chunk_key,
        section_key,
        geometry["vertices"],
        geometry["normals"]
    )
    return true

func _sort_section_ids_near_player(a: Vector3i, b: Vector3i) -> bool:
    var chunk_a := Vector3i(
        floori(float(a.x) / planet.SECTIONS_PER_CHUNK),
        floori(float(a.y) / planet.SECTIONS_PER_CHUNK),
        floori(float(a.z) / planet.SECTIONS_PER_CHUNK)
    )
    var chunk_b := Vector3i(
        floori(float(b.x) / planet.SECTIONS_PER_CHUNK),
        floori(float(b.y) / planet.SECTIONS_PER_CHUNK),
        floori(float(b.z) / planet.SECTIONS_PER_CHUNK)
    )
    var distance_a: int = planet.chunk_manager.chunk_priority_distance(chunk_a)
    var distance_b: int = planet.chunk_manager.chunk_priority_distance(chunk_b)
    if distance_a != distance_b:
        return distance_a < distance_b

    # При равном расстоянии приоритет получает секция, центр которой ближе
    # к центру ближайшего игрока, а не просто первая в словаре.
    var local_a := Vector3(
        posmod(a.x, planet.SECTIONS_PER_CHUNK),
        posmod(a.y, planet.SECTIONS_PER_CHUNK),
        posmod(a.z, planet.SECTIONS_PER_CHUNK)
    )
    var local_b := Vector3(
        posmod(b.x, planet.SECTIONS_PER_CHUNK),
        posmod(b.y, planet.SECTIONS_PER_CHUNK),
        posmod(b.z, planet.SECTIONS_PER_CHUNK)
    )
    var center := Vector3.ONE * (planet.SECTIONS_PER_CHUNK * 0.5)
    return local_a.distance_squared_to(center) < local_b.distance_squared_to(center)


func start_section_jobs() -> void:
    var started: int = 0

    # Сначала запускаем секции ближе к игроку. Пересортировка ограничена
    # только очередью ожидающих секций; уже запущенные Worker задачи не трогаем.
    section_queue.sort_custom(_sort_section_ids_near_player)

    # Проверяем не больше тех секций, которые были в очереди
    # в начале вызова. Это защищает от бесконечного перебора.
    var sections_to_check: int = section_queue.size()

    while (
        started < planet.settings.max_section_jobs_per_frame
        and active_section_requests.size() < planet.settings.max_parallel_section_jobs
        and not section_queue.is_empty()
        and sections_to_check > 0
    ):
        sections_to_check -= 1

        var section_id: Vector3i = section_queue.pop_front()
        queued_sections.erase(section_id)

        var chunk_key := Vector3i(
            floori(float(section_id.x) / planet.SECTIONS_PER_CHUNK),
            floori(float(section_id.y) / planet.SECTIONS_PER_CHUNK),
            floori(float(section_id.z) / planet.SECTIONS_PER_CHUNK)
        )

        var section_key := Vector3i(
            posmod(section_id.x, planet.SECTIONS_PER_CHUNK),
            posmod(section_id.y, planet.SECTIONS_PER_CHUNK),
            posmod(section_id.z, planet.SECTIONS_PER_CHUNK)
        )

        if not planet.chunks.has(chunk_key):
            continue

        # Если секция уже перестраивается, оставляем её в очереди,
        # но проверяем следующие секции.
        if active_section_requests.has(section_id):
            if not queued_sections.has(section_id):
                queued_sections[section_id] = true
                section_queue.append(section_id)
            continue

        var chunk_data: Dictionary = planet.chunks[chunk_key]

        # Неготовую секцию откладываем в конец очереди.
        if not bool(chunk_data.get("generated", false)):
            queued_sections[section_id] = true
            section_queue.append(section_id)
            continue

        var version: int = int(
            section_versions.get(section_id, 0)
        )

        var snapshot := create_section_snapshot(
            chunk_key,
            section_key
        )

        next_section_request_id += 1
        var request_id: int = next_section_request_id

        active_section_requests[section_id] = request_id

        var task_id: int = WorkerThreadPool.add_task(
            _build_section_mesh_job.bind(
                section_id,
                chunk_key,
                section_key,
                request_id,
                version,
                snapshot
            ),
            false,
            "Build voxel section"
        )

        section_worker_task_ids[task_id] = {
            "section_id": section_id,
            "chunk_key": chunk_key,
            "section_key": section_key,
            "request_id": request_id,
            "version": version
        }

        started += 1

func collect_finished_section_tasks() -> void:
    var finished_ids: Array[int] = []

    for task_id_variant in section_worker_task_ids.keys():
        var task_id: int = int(task_id_variant)

        if WorkerThreadPool.is_task_completed(task_id):
            WorkerThreadPool.wait_for_task_completion(task_id)
            finished_ids.append(task_id)

    for task_id in finished_ids:
        var task_data: Dictionary = section_worker_task_ids[task_id]
        section_worker_task_ids.erase(task_id)

        var section_id: Vector3i = task_data["section_id"]
        var chunk_key: Vector3i = task_data["chunk_key"]
        var section_key: Vector3i = task_data["section_key"]
        var request_id: int = int(task_data["request_id"])
        var task_version: int = int(task_data["version"])

        # Worker обязан опубликовать результат перед завершением.
        section_mutex.lock()
        var has_result: bool = completed_section_data.has(request_id)
        section_mutex.unlock()

        if has_result:
            continue

        # Освобождаем только тот запрос, который завершился.
        if active_section_requests.get(section_id, -1) != request_id:
            continue

        active_section_requests.erase(section_id)

        # После выгрузки версия секции увеличивается.
        # Не возвращаем в очередь устаревшую работу.
        if not planet.chunks.has(chunk_key):
            continue

        var current_version: int = int(
            section_versions.get(section_id, -1)
        )
        if current_version != task_version:
            continue

        var chunk_data: Dictionary = planet.chunks[chunk_key]
        if not bool(chunk_data.get("generated", false)):
            continue

        push_warning(
            "Section worker finished without a result. Re-queueing section: %s"
            % str(section_id)
        )

        # Не увеличиваем версию: это повтор той же самой работы,
        # а не новое изменение блоков.
        if not queued_sections.has(section_id):
            queued_sections[section_id] = true
            section_queue.append(section_id)

func apply_completed_section_data() -> void:
    installed_sections_last_frame = 0
    var install_budget: int = MAX_SECTION_INSTALLS_PER_FRAME

    while install_budget > 0:
        section_mutex.lock()
        if completed_section_data.is_empty():
            section_mutex.unlock()
            break

        # Не извлекаем весь словарь: оставшиеся результаты сохраняются
        # на следующий кадр и не создают длинный единичный hitch.
        var best_request_id: int = -1
        var best_priority: int = 2147483647
        for request_variant in completed_section_data:
            var candidate: Dictionary = completed_section_data[request_variant]
            var candidate_chunk: Vector3i = candidate["chunk_key"]
            var priority: int = planet.chunk_manager.chunk_priority_distance(candidate_chunk)
            if priority < best_priority:
                best_priority = priority
                best_request_id = int(request_variant)

        var result: Dictionary = completed_section_data[best_request_id]
        completed_section_data.erase(best_request_id)
        section_mutex.unlock()

        var section_id: Vector3i = result["section_id"]
        var request_id: int = int(result["request_id"])

        if active_section_requests.get(section_id, -1) != request_id:
            continue

        active_section_requests.erase(section_id)

        var current_version: int = int(section_versions.get(section_id, -1))
        if int(result["version"]) != current_version:
            continue

        var chunk_key: Vector3i = result["chunk_key"]
        var section_key: Vector3i = result["section_key"]

        if not planet.chunks.has(chunk_key):
            continue

        var chunk_data: Dictionary = planet.chunks[chunk_key]
        if not bool(chunk_data.get("generated", false)):
            continue

        var install_started_usec: int = Time.get_ticks_usec()
        planet._clear_temporary_section_faces(chunk_key, section_key)
        planet._finish_section_geometry(
            chunk_key,
            section_key,
            result["vertices"],
            result["normals"]
        )
        mesh_install_time_ms += float(Time.get_ticks_usec() - install_started_usec) / 1000.0

        installed_sections_last_frame += 1
        install_budget -= 1


func create_section_snapshot(
    chunk_key: Vector3i,
    section_key: Vector3i
) -> PackedByteArray:

    var snapshot := PackedByteArray()
    snapshot.resize(
        SECTION_SNAPSHOT_SIZE
        * SECTION_SNAPSHOT_SIZE
        * SECTION_SNAPSHOT_SIZE
    )

    var origin: Vector3i = planet.get_section_origin(chunk_key, section_key)
    for z in range(-1, planet.SECTION_SIZE + 1):
        var gz: int = origin.z + z

        for y in range(-1, planet.SECTION_SIZE + 1):
            var gy: int = origin.y + y

            for x in range(-1, planet.SECTION_SIZE + 1):
                var gx: int = origin.x + x

                if not planet.is_solid(gx, gy, gz):
                    continue

                var row_index: int = (
                    (z + 1) * SECTION_SNAPSHOT_SIZE * SECTION_SNAPSHOT_SIZE
                    + (y + 1) * SECTION_SNAPSHOT_SIZE
                )
                snapshot[row_index + x + 1] = 1

    return snapshot

func invalidate_chunk(chunk_key: Vector3i) -> void:
    # Удаляем ожидающие секции и инвалидируем результаты уже запущенных задач.
    for z in range(planet.SECTIONS_PER_CHUNK):
        for y in range(planet.SECTIONS_PER_CHUNK):
            for x in range(planet.SECTIONS_PER_CHUNK):
                var section_key := Vector3i(x, y, z)
                var section_id: Vector3i = make_section_id(
                    chunk_key,
                    section_key
                )

                section_queue.erase(section_id)
                queued_sections.erase(section_id)

                section_versions[section_id] = (
                    int(section_versions.get(section_id, 0)) + 1
                )

func wait_for_tasks() -> void:
    for task_id_variant in section_worker_task_ids.keys():
        var task_id: int = int(task_id_variant)
        WorkerThreadPool.wait_for_task_completion(task_id)

    section_worker_task_ids.clear()

func get_waiting_result_count() -> int:
    section_mutex.lock()
    var count: int = completed_section_data.size()
    section_mutex.unlock()
    return count

func get_debug_stats() -> Dictionary:
    return {
        "queue": section_queue.size(),
        "queued": queued_sections.size(),
        "worker_tasks": section_worker_task_ids.size(),
        "active_requests": active_section_requests.size(),
        "waiting_results": get_waiting_result_count(),
        "mesh_install_ms_total": mesh_install_time_ms,
        "collision_install_ms_total": collision_install_time_ms,
        "installed_last_frame": installed_sections_last_frame
    }
