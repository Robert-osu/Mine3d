extends Node3D

const EXTENSION_PATH := "res://addons/zylann.voxel/voxel.gdextension"
const SECTION_SDF_TEST := preload("res://section_sdf_test.gd")

const GRID_SIZE := 24
const GRID_CENTER := Vector3(12.0, 12.0, 12.0)
const BASE_RADIUS := 7.2
const SDF_SEARCH_RADIUS := 3
const SDF_CLAMP := 3.5

const CHANNEL_SDF := 1
const DEPTH_32_BIT := 2

var _extension: Resource
var _mesher: Object
var _mesh_instance: MeshInstance3D
var _mined_cell := Vector3i(18, 12, 12)
var _mined := true


func _ready() -> void:
    _create_view()

    _extension = load(EXTENSION_PATH)
    if _extension == null:
        push_error(
            "Voxel Tools GDExtension was not loaded. Copy the official "
            + "addons/zylann.voxel folder into this prototype project."
        )
        return

    for class_name_to_check in ["VoxelBuffer", "VoxelMesher", "VoxelMesherTransvoxel"]:
        var exists := ClassDB.class_exists(class_name_to_check)
        print("%s registered: %s" % [class_name_to_check, exists])
        if not exists:
            push_error("Required Voxel Tools class is not registered: " + class_name_to_check)
            return

    _mesher = ClassDB.instantiate("VoxelMesherTransvoxel")
    if _mesher == null:
        push_error("Could not instantiate VoxelMesherTransvoxel.")
        return

    var min_padding := int(_mesher.call("get_minimum_padding"))
    var max_padding := int(_mesher.call("get_maximum_padding"))
    print("Transvoxel padding: minimum=%d maximum=%d" % [min_padding, max_padding])

    _rebuild_mesh()
    SECTION_SDF_TEST.run(_mesher)


func _unhandled_key_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_M:
            _mined = not _mined
            _rebuild_mesh()


func _create_view() -> void:
    _mesh_instance = MeshInstance3D.new()
    _mesh_instance.name = "TransvoxelMesh"

    var material := StandardMaterial3D.new()
    material.albedo_color = Color(0.43, 0.32, 0.22)
    material.roughness = 0.96
    material.cull_mode = BaseMaterial3D.CULL_DISABLED
    _mesh_instance.material_override = material
    add_child(_mesh_instance)

    var camera := Camera3D.new()
    camera.name = "Camera3D"
    camera.position = GRID_CENTER + Vector3(22.0, 17.0, 26.0)
    camera.current = true
    camera.fov = 48.0
    add_child(camera)
    camera.look_at(GRID_CENTER, Vector3.UP)

    var light := DirectionalLight3D.new()
    light.name = "DirectionalLight3D"
    light.rotation_degrees = Vector3(-42.0, -32.0, 0.0)
    light.light_energy = 1.4
    add_child(light)


func _rebuild_mesh() -> void:
    var started := Time.get_ticks_usec()
    var occupancy := _build_occupancy()
    var occupancy_ms := float(Time.get_ticks_usec() - started) / 1000.0

    started = Time.get_ticks_usec()
    var voxel_buffer := _build_sdf_buffer(occupancy)
    var sdf_ms := float(Time.get_ticks_usec() - started) / 1000.0

    started = Time.get_ticks_usec()
    var generated_mesh: Mesh = _mesher.call("build_mesh", voxel_buffer, [])
    var meshing_ms := float(Time.get_ticks_usec() - started) / 1000.0

    _mesh_instance.mesh = generated_mesh

    if generated_mesh == null or generated_mesh.get_surface_count() == 0:
        push_error("Transvoxel returned an empty mesh.")
        return

    var arrays: Array = generated_mesh.surface_get_arrays(0)
    var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
    var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]

    var status_format := (
        "Mesh rebuilt | mined=%s | occupancy=%.2f ms | SDF=%.2f ms "
        + "| Transvoxel=%.2f ms | vertices=%d | triangles=%d"
    )
    print(
        status_format % [
            str(_mined),
            occupancy_ms,
            sdf_ms,
            meshing_ms,
            vertices.size(),
            int(indices.size() / 3)
        ]
    )


func _build_occupancy() -> PackedByteArray:
    var occupancy := PackedByteArray()
    occupancy.resize(GRID_SIZE * GRID_SIZE * GRID_SIZE)

    for z in range(GRID_SIZE):
        for y in range(GRID_SIZE):
            for x in range(GRID_SIZE):
                var p := Vector3(x, y, z) + Vector3.ONE * 0.5 - GRID_CENTER
                var distance := p.length()

                # Deterministic low-frequency displacement gives the block field
                # a rocky outline without introducing random per-rebuild changes.
                var detail := (
                    0.52 * sin(p.x * 0.82 + p.z * 0.31)
                    * cos(p.y * 0.73 - p.x * 0.27)
                    + 0.24 * sin(p.z * 1.31 + p.y * 0.46)
                )

                var solid := distance <= BASE_RADIUS + detail
                if _mined and Vector3i(x, y, z) == _mined_cell:
                    solid = false

                occupancy[_index(x, y, z)] = 1 if solid else 0

    return occupancy


func _build_sdf_buffer(occupancy: PackedByteArray) -> Object:
    var voxel_buffer: Object = ClassDB.instantiate("VoxelBuffer")
    voxel_buffer.call("create", GRID_SIZE, GRID_SIZE, GRID_SIZE)
    voxel_buffer.call("set_channel_depth", CHANNEL_SDF, DEPTH_32_BIT)

    var radius_squared := SDF_SEARCH_RADIUS * SDF_SEARCH_RADIUS

    for z in range(GRID_SIZE):
        for y in range(GRID_SIZE):
            for x in range(GRID_SIZE):
                var is_solid: bool = occupancy[_index(x, y, z)] == 1
                var nearest_squared := radius_squared + 1

                for dz in range(-SDF_SEARCH_RADIUS, SDF_SEARCH_RADIUS + 1):
                    var nz := z + dz
                    if nz < 0 or nz >= GRID_SIZE:
                        continue

                    for dy in range(-SDF_SEARCH_RADIUS, SDF_SEARCH_RADIUS + 1):
                        var ny := y + dy
                        if ny < 0 or ny >= GRID_SIZE:
                            continue

                        for dx in range(-SDF_SEARCH_RADIUS, SDF_SEARCH_RADIUS + 1):
                            var nx := x + dx
                            if nx < 0 or nx >= GRID_SIZE:
                                continue

                            var distance_squared := dx * dx + dy * dy + dz * dz
                            if distance_squared == 0 or distance_squared >= nearest_squared:
                                continue

                            var neighbor_is_solid: bool = occupancy[_index(nx, ny, nz)] == 1
                            if neighbor_is_solid != is_solid:
                                nearest_squared = distance_squared

                var distance_to_boundary := SDF_CLAMP
                if nearest_squared <= radius_squared:
                    # Occupied/empty voxel centers are one unit apart at a flat
                    # boundary. Subtracting half a voxel places the zero crossing
                    # between their centers instead of rounding to either cell.
                    distance_to_boundary = maxf(
                        0.001,
                        sqrt(float(nearest_squared)) - 0.5
                    )

                var signed_distance := -distance_to_boundary if is_solid else distance_to_boundary
                voxel_buffer.call(
                    "set_voxel_f",
                    signed_distance,
                    x,
                    y,
                    z,
                    CHANNEL_SDF
                )

    return voxel_buffer


func _index(x: int, y: int, z: int) -> int:
    return z * GRID_SIZE * GRID_SIZE + y * GRID_SIZE + x
