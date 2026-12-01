extends RefCounted

const PLANET_SHAPE = preload("res://World/Planet/planet_shape.gd")

# Строит геометрию видимых секций чанка.
# Функция потокобезопасна: использует только переданные снимки и параметры,
# не обращается к Planet, SceneTree, физике или WorkerThreadPool.
static func build_visible_sections(
    key: Vector3i,
    delta_snapshot: Dictionary,
    planet_size: int,
    planet_radius: float,
    chunk_size: int,
    section_size: int,
    face_vertices: Array,
    face_normals: Array[Vector3]
) -> Dictionary:
    var snap_size: int = chunk_size + 2
    var snap_area: int = snap_size * snap_size
    var snap_volume: int = snap_area * snap_size

    # 1. Создаём компактную карту заполненности чанка.
    # Внешний слой нужен для проверки соседей на границах.
    var occupancy := PackedByteArray()
    occupancy.resize(snap_volume)

    var chunk_origin := key * chunk_size
    # Private radius thresholds and noise cache for this worker task.
    var shape_context := PLANET_SHAPE.create_context(planet_size, planet_radius)

    # Сэмплируем ту же функцию занятости, что и Planet.is_solid().
    # Worker получает неизменяемые параметры планеты и снимок разрушений.
    for z in range(-1, chunk_size + 1):
        var gz := chunk_origin.z + z

        for y in range(-1, chunk_size + 1):
            var gy := chunk_origin.y + y

            for x in range(-1, chunk_size + 1):
                var gx := chunk_origin.x + x

                if not PLANET_SHAPE.is_solid_cached(
                    gx,
                    gy,
                    gz,
                    delta_snapshot,
                    shape_context
                ):
                    continue

                var index := (
                    (z + 1) * snap_area
                    + (y + 1) * snap_size
                    + (x + 1)
                )

                occupancy[index] = 1

    # 2. Строим геометрию, используя только готовую карту.
    var section_build_data: Dictionary = {}

    # Смещения соседей в линейном массиве.
    var neighbor_offsets: Array[int] = [
        1,
        -1,
        snap_size,
        -snap_size,
        snap_area,
        -snap_area
    ]

    for z in range(chunk_size):
        for y in range(chunk_size):
            for x in range(chunk_size):
                var center_index := (
                    (z + 1) * snap_area
                    + (y + 1) * snap_size
                    + (x + 1)
                )

                if occupancy[center_index] == 0:
                    continue

                # Секция внутри чанка.
                var section_key := Vector3i(
                    x / section_size,
                    y / section_size,
                    z / section_size
                )

                # Не создаём запись для секции, если в ней нет ни одной
                # открытой грани. Иначе внутренние сплошные секции занимают
                # бюджет установки, хотя для них не нужен ни Mesh, ни Collision.
                var section_data: Dictionary = section_build_data.get(
                    section_key,
                    {
                        "vertices": PackedVector3Array(),
                        "normals": PackedVector3Array()
                    }
                )
                var vertices: PackedVector3Array = section_data["vertices"]
                var normals: PackedVector3Array = section_data["normals"]

                var block_origin := Vector3(
                    x % section_size,
                    y % section_size,
                    z % section_size
                )
                var has_visible_face := false

                # Добавляем только открытые грани.
                for face_index in range(6):
                    var neighbor_index := (
                        center_index + neighbor_offsets[face_index]
                    )

                    if occupancy[neighbor_index] != 0:
                        continue

                    has_visible_face = true
                    var face: Array = face_vertices[face_index]

                    var a: Vector3 = block_origin + face[0]
                    var b: Vector3 = block_origin + face[1]
                    var c: Vector3 = block_origin + face[2]
                    var d: Vector3 = block_origin + face[3]

                    vertices.append_array([
                        a, c, b,
                        a, d, c
                    ])

                    for i in range(6):
                        normals.append(face_normals[face_index])

                if has_visible_face:
                    section_data["vertices"] = vertices
                    section_data["normals"] = normals
                    section_build_data[section_key] = section_data

    return section_build_data
