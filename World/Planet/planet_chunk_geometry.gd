extends RefCounted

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

    var has_deltas := not delta_snapshot.is_empty()

    var half_size := float(planet_size) * 0.5
    var radius_squared := planet_radius * planet_radius

    var chunk_origin := key * chunk_size

    # Заполняем карту один раз.
    for z in range(-1, chunk_size + 1):
        var gz := chunk_origin.z + z
        var dz := float(gz) + 0.5 - half_size
        var dz_squared := dz * dz

        for y in range(-1, chunk_size + 1):
            var gy := chunk_origin.y + y
            var dy := float(gy) + 0.5 - half_size
            var dyz_squared := dy * dy + dz_squared

            for x in range(-1, chunk_size + 1):
                var gx := chunk_origin.x + x

                if (
                    gx < 0 or gx >= planet_size
                    or gy < 0 or gy >= planet_size
                    or gz < 0 or gz >= planet_size
                ):
                    continue

                var dx := float(gx) + 0.5 - half_size

                if dx * dx + dyz_squared > radius_squared:
                    continue

                # Проверяем разрушение блока.
                if has_deltas:
                    var section_id := Vector3i(
                        gx >> 3,
                        gy >> 3,
                        gz >> 3
                    )

                    if delta_snapshot.has(section_id):
                        var delta: PackedByteArray = delta_snapshot[section_id]

                        var local_index: int = (
                            ((gz & 7) << 6)
                            | ((gy & 7) << 3)
                            | (gx & 7)
                        )

                        if delta[local_index] != 0:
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

                var section_data: Dictionary

                if section_build_data.has(section_key):
                    section_data = section_build_data[section_key]
                else:
                    section_data = {
                        "vertices": PackedVector3Array(),
                        "normals": PackedVector3Array()
                    }
                    section_build_data[section_key] = section_data

                var vertices: PackedVector3Array = section_data["vertices"]
                var normals: PackedVector3Array = section_data["normals"]

                var block_origin := Vector3(
                    x % section_size,
                    y % section_size,
                    z % section_size
                )

                # Добавляем только открытые грани.
                for face_index in range(6):
                    var neighbor_index := (
                        center_index + neighbor_offsets[face_index]
                    )

                    if occupancy[neighbor_index] != 0:
                        continue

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

                section_data["vertices"] = vertices
                section_data["normals"] = normals

    return section_build_data
