extends RefCounted
class_name PlanetGeometryCache

const FORMAT_VERSION: int = 1
const PLANET_SHAPE = preload("res://World/Planet/planet_shape.gd")

var cache_hits: int = 0
var cache_misses: int = 0
var cache_writes: int = 0
var cache_read_errors: int = 0


func _get_cache_directory(planet_size: int, planet_radius: float) -> String:
    var world_key := "format_%d_shape_%d_seed_%d_size_%d_radius_%0.3f" % [
        FORMAT_VERSION,
        PLANET_SHAPE.ALGORITHM_VERSION,
        PLANET_SHAPE.SHAPE_SEED,
        planet_size,
        planet_radius
    ]
    return "user://mine3d_cache/" + world_key


func _get_chunk_path(
    chunk_key: Vector3i,
    planet_size: int,
    planet_radius: float
) -> String:
    return "%s/chunk_%d_%d_%d.bin" % [
        _get_cache_directory(planet_size, planet_radius),
        chunk_key.x,
        chunk_key.y,
        chunk_key.z
    ]


func make_signature(delta_snapshot: Dictionary) -> String:
    # Стабильный порядок секций нужен для воспроизводимого SHA-256.
    var section_keys: Array[Vector3i] = []
    for key_variant in delta_snapshot.keys():
        if key_variant is Vector3i:
            section_keys.append(key_variant)

    section_keys.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
        if a.z != b.z:
            return a.z < b.z
        if a.y != b.y:
            return a.y < b.y
        return a.x < b.x
    )

    var context := HashingContext.new()
    context.start(HashingContext.HASH_SHA256)

    for section_key in section_keys:
        var delta: Variant = delta_snapshot.get(section_key)
        if not (delta is PackedByteArray):
            continue

        var key_bytes := PackedByteArray()
        key_bytes.resize(12)
        key_bytes.encode_s32(0, section_key.x)
        key_bytes.encode_s32(4, section_key.y)
        key_bytes.encode_s32(8, section_key.z)
        context.update(key_bytes)
        context.update(delta)

    return context.finish().hex_encode()


func load_chunk(
    chunk_key: Vector3i,
    signature: String,
    planet_size: int,
    planet_radius: float
) -> Dictionary:
    var path := _get_chunk_path(chunk_key, planet_size, planet_radius)
    if not FileAccess.file_exists(path):
        cache_misses += 1
        return {}

    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        cache_read_errors += 1
        cache_misses += 1
        return {}

    var payload: Variant = file.get_var()
    file.close()

    if not (payload is Dictionary):
        cache_read_errors += 1
        cache_misses += 1
        return {}

    if (
        int(payload.get("format_version", -1)) != FORMAT_VERSION
        or str(payload.get("signature", "")) != signature
        or not (payload.get("sections", null) is Dictionary)
    ):
        cache_misses += 1
        return {}

    var sections: Dictionary = payload["sections"]
    for section_key_variant in sections:
        if not (section_key_variant is Vector3i):
            cache_read_errors += 1
            cache_misses += 1
            return {}

        var section_data: Variant = sections[section_key_variant]
        if not (section_data is Dictionary):
            cache_read_errors += 1
            cache_misses += 1
            return {}

        if (
            not (section_data.get("vertices", null) is PackedVector3Array)
            or not (section_data.get("normals", null) is PackedVector3Array)
        ):
            cache_read_errors += 1
            cache_misses += 1
            return {}

    cache_hits += 1
    return sections


func store_chunk(
    chunk_key: Vector3i,
    signature: String,
    sections: Dictionary,
    planet_size: int,
    planet_radius: float
) -> bool:
    # Empty chunks have no mesh payload worth caching.
    if sections.is_empty():
        return false

    var directory := _get_cache_directory(planet_size, planet_radius)
    var absolute_directory := ProjectSettings.globalize_path(directory)

    var make_directory_error := DirAccess.make_dir_recursive_absolute(
        absolute_directory
    )
    if make_directory_error != OK:
        return false

    var path := _get_chunk_path(chunk_key, planet_size, planet_radius)
    var file := FileAccess.open(path, FileAccess.WRITE)
    if file == null:
        return false

    file.store_var({
        "format_version": FORMAT_VERSION,
        "signature": signature,
        "sections": sections
    })
    file.flush()
    var write_error := file.get_error()
    file.close()

    if write_error != OK:
        return false

    cache_writes += 1
    return true


func get_debug_stats() -> Dictionary:
    return {
        "hits": cache_hits,
        "misses": cache_misses,
        "writes": cache_writes,
        "read_errors": cache_read_errors
    }
