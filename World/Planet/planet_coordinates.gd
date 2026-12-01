extends RefCounted

# Чистые преобразования координат блоков, чанков и секций.
# Не зависит от Planet и может использоваться без доступа к сцене.

static func index_to_chunk(
    cell: Vector3i,
    chunk_size: int
) -> Vector3i:
    return Vector3i(
        floori(float(cell.x) / chunk_size),
        floori(float(cell.y) / chunk_size),
        floori(float(cell.z) / chunk_size)
    )


static func get_section_key(
    cell: Vector3i,
    chunk_size: int,
    section_size: int
) -> Vector3i:
    var local_cell := Vector3i(
        posmod(cell.x, chunk_size),
        posmod(cell.y, chunk_size),
        posmod(cell.z, chunk_size)
    )

    return Vector3i(
        floori(float(local_cell.x) / section_size),
        floori(float(local_cell.y) / section_size),
        floori(float(local_cell.z) / section_size)
    )


static func get_section_origin(
    chunk_key: Vector3i,
    section_key: Vector3i,
    chunk_size: int,
    section_size: int
) -> Vector3i:
    return (
        chunk_key * chunk_size
        + section_key * section_size
    )
