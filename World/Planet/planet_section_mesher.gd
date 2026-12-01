extends RefCounted

# Чистое построение геометрии по готовому CPU-снимку.
# Класс не обращается к сцене, Planet, Mutex или WorkerThreadPool.
static func build(
    snapshot: PackedByteArray,
    section_size: int,
    directions: Array[Vector3i],
    face_vertices: Array,
    face_normals: Array[Vector3]
) -> Dictionary:

    var vertices := PackedVector3Array()
    var normals := PackedVector3Array()
    var snapshot_size: int = section_size + 2

    # Индекс блока внутри снимка.
    # Координаты секции начинаются с 1,
    # поскольку нулевой слой — внешняя граница.
    for z in range(section_size):
        for y in range(section_size):
            for x in range(section_size):
                var sx: int = x + 1
                var sy: int = y + 1
                var sz: int = z + 1

                var index: int = (
                    sz * snapshot_size * snapshot_size
                    + sy * snapshot_size
                    + sx
                )

                if snapshot[index] == 0:
                    continue

                var block_origin := Vector3(x, y, z)

                for face_index in range(6):
                    var direction: Vector3i = directions[face_index]
                    var nx: int = sx + direction.x
                    var ny: int = sy + direction.y
                    var nz: int = sz + direction.z

                    var neighbor_index: int = (
                        nz * snapshot_size * snapshot_size
                        + ny * snapshot_size
                        + nx
                    )

                    # Сосед существует — грань не нужна.
                    if snapshot[neighbor_index] == 1:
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

    return {
        "vertices": vertices,
        "normals": normals
    }
