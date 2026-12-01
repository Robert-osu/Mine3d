extends SceneTree

const CACHE_SCRIPT = preload("res://World/Planet/planet_geometry_cache.gd")


func _initialize() -> void:
    call_deferred("_run")


func _run() -> void:
    var cache = CACHE_SCRIPT.new()
    var chunk_key := Vector3i(99991, 99992, 99993)
    var section_key := Vector3i(1, 2, 3)
    var vertices := PackedVector3Array([
        Vector3(0, 0, 0),
        Vector3(1, 0, 0),
        Vector3(0, 1, 0)
    ])
    var normals := PackedVector3Array([
        Vector3.UP,
        Vector3.UP,
        Vector3.UP
    ])
    var geometry := {
        section_key: {
            "vertices": vertices,
            "normals": normals
        }
    }

    var delta := PackedByteArray()
    delta.resize(512)
    delta[17] = 1
    var snapshot := {Vector3i(4, 5, 6): delta}
    var signature: String = cache.make_signature(snapshot)

    var stored: bool = cache.store_chunk(
        chunk_key,
        signature,
        geometry,
        160,
        70.0
    )
    if not stored:
        push_error("Geometry cache test: failed to write cache file.")
        quit(1)
        return

    var loaded: Dictionary = cache.load_chunk(
        chunk_key,
        signature,
        160,
        70.0
    )
    if not loaded.has(section_key):
        push_error("Geometry cache test: section was not restored.")
        quit(1)
        return

    var loaded_geometry: Dictionary = loaded[section_key]
    if (
        loaded_geometry["vertices"] != vertices
        or loaded_geometry["normals"] != normals
    ):
        push_error("Geometry cache test: restored geometry differs.")
        quit(1)
        return

    var changed_delta := delta.duplicate()
    changed_delta[18] = 1
    var changed_signature: String = cache.make_signature({
        Vector3i(4, 5, 6): changed_delta
    })
    var stale_result: Dictionary = cache.load_chunk(
        chunk_key,
        changed_signature,
        160,
        70.0
    )
    if not stale_result.is_empty():
        push_error("Geometry cache test: stale cache was accepted.")
        quit(1)
        return

    var cache_path: String = cache._get_chunk_path(
        chunk_key,
        160,
        70.0
    )
    var absolute_path := ProjectSettings.globalize_path(cache_path)
    if FileAccess.file_exists(cache_path):
        DirAccess.remove_absolute(absolute_path)

    print("Geometry cache round-trip and invalidation tests passed.")
    print("Cache stats: ", cache.get_debug_stats())
    quit(0)
