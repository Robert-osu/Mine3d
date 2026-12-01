extends Node3D

const EXTENSION_PATH := "res://addons/zylann.voxel/voxel.gdextension"
const SECTION_SDF_TEST := preload("res://section_sdf_test.gd")
const CAPTURE_DATA_PATH := "res://captured_section.bin"
const CAPTURE_CONFIG_PATH := "res://captured_section.cfg"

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
var _camera: Camera3D
var _mined_cell := Vector3i(18, 12, 12)
var _mined := true
var _unshaded_view := true

var _captured_mode := false
var _captured_occupancy := PackedByteArray()
var _captured_source_size := 0
var _captured_source_dimensions := Vector3i.ZERO
var _captured_source_origin := Vector3i.ZERO
var _captured_buffer_size := 0
var _captured_minimum_padding := 1
var _captured_section_origin := Vector3i.ZERO
var _captured_section_size := 8
var _captured_patch_sections_x := 1
var _captured_patch_sections_y := 1
var _captured_patch_sections_z := 1
var _captured_shape_experiment := false
var _captured_shape_seed := 0


func _ready() -> void:
	_captured_mode = _load_capture()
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
			if _captured_mode:
				print("Captured Mine3d patch is read-only; recapture after changing the world.")
				return
			_mined = not _mined
			_rebuild_mesh()
		elif event.keycode == KEY_F1:
			_unshaded_view = not _unshaded_view
			_update_material_mode()
			print("Material view: %s" % ("unshaded" if _unshaded_view else "lit"))


func _load_capture() -> bool:
	if not FileAccess.file_exists(CAPTURE_DATA_PATH) or not FileAccess.file_exists(CAPTURE_CONFIG_PATH):
		return false

	var config := ConfigFile.new()
	var config_error := config.load(CAPTURE_CONFIG_PATH)
	if config_error != OK:
		push_warning("Captured patch metadata could not be loaded; using synthetic fixture.")
		return false

	_captured_source_size = int(config.get_value("capture", "source_size", 0))
	_captured_source_dimensions = Vector3i(
		int(config.get_value("capture", "source_size_x", 0)),
		int(config.get_value("capture", "source_size_y", 0)),
		int(config.get_value("capture", "source_size_z", 0))
	)
	_captured_source_origin = config.get_value("capture", "source_origin", Vector3i.ZERO)
	_captured_buffer_size = int(config.get_value("capture", "buffer_size", 0))
	_captured_minimum_padding = int(config.get_value("capture", "minimum_padding", 1))
	_captured_section_origin = config.get_value("capture", "section_origin", Vector3i.ZERO)
	_captured_section_size = int(config.get_value("capture", "section_size", 8))
	_captured_patch_sections_x = int(config.get_value("capture", "patch_sections_x", 1))
	_captured_patch_sections_y = int(config.get_value("capture", "patch_sections_y", 1))
	_captured_patch_sections_z = int(config.get_value("capture", "patch_sections_z", 1))
	_captured_shape_experiment = bool(config.get_value("capture", "shape_experiment", false))
	_captured_shape_seed = int(config.get_value("capture", "shape_seed", 0))
	var expected_size := _captured_source_dimensions.x * _captured_source_dimensions.y * _captured_source_dimensions.z

	var file := FileAccess.open(CAPTURE_DATA_PATH, FileAccess.READ)
	if file == null or _captured_source_dimensions.x <= 0 or expected_size <= 0 or file.get_length() != expected_size:
		push_warning("Captured occupancy data is missing or has an invalid size; using synthetic fixture.")
		return false

	_captured_occupancy = file.get_buffer(expected_size)
	file.close()
	print("Loaded Mine3d capture | origin=%s | patch=%dx%dx%d sections (%dx%dx%d blocks) | global source=%dx%dx%d" % [
		str(_captured_section_origin),
		_captured_patch_sections_x, _captured_patch_sections_y, _captured_patch_sections_z,
		_captured_patch_sections_x * _captured_section_size,
		_captured_patch_sections_y * _captured_section_size,
		_captured_patch_sections_z * _captured_section_size,
		_captured_source_dimensions.x, _captured_source_dimensions.y, _captured_source_dimensions.z
	])
	print("Captured shape | %s | seed=%d" % [
		"multi-scale experimental relief" if _captured_shape_experiment else "original spherical occupancy",
		_captured_shape_seed
	])
	return true


func _create_view() -> void:
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.name = "TransvoxelMesh"

	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.72, 0.62, 0.48)
	material.roughness = 0.96
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mesh_instance.material_override = material
	_update_material_mode()
	add_child(_mesh_instance)

	_camera = Camera3D.new()
	_camera.name = "Camera3D"
	var target := (
		Vector3(
			float(_captured_patch_sections_x * _captured_section_size) * 0.5,
			float(_captured_patch_sections_y * _captured_section_size) * 0.5,
			float(_captured_patch_sections_z * _captured_section_size) * 0.5
		)
		if _captured_mode else GRID_CENTER
	)
	var patch_extent := float(maxi(
		_captured_patch_sections_x * _captured_section_size,
		maxi(_captured_patch_sections_y * _captured_section_size, _captured_patch_sections_z * _captured_section_size)
	))
	var camera_offset := (
		Vector3(patch_extent * 1.15, patch_extent * 0.8, patch_extent * 1.15)
		if _captured_mode else Vector3(22.0, 17.0, 26.0)
	)
	_camera.position = target + camera_offset
	_camera.current = true
	_camera.fov = 48.0
	add_child(_camera)
	_camera.look_at(target, Vector3.UP)

	var light := DirectionalLight3D.new()
	light.name = "DirectionalLight3D"
	light.rotation_degrees = Vector3(-42.0, -32.0, 0.0)
	light.light_energy = 1.4
	add_child(light)


func _update_material_mode() -> void:
	if _mesh_instance == null:
		return
	var material := _mesh_instance.material_override as StandardMaterial3D
	if material == null:
		return
	material.shading_mode = (
		BaseMaterial3D.SHADING_MODE_UNSHADED
		if _unshaded_view
		else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	)


func _rebuild_mesh() -> void:
	if _captured_mode:
		_rebuild_captured_patch()
		return

	var occupancy_ms := 0.0
	var occupancy_started := Time.get_ticks_usec()
	var occupancy := _build_occupancy()
	occupancy_ms = float(Time.get_ticks_usec() - occupancy_started) / 1000.0
	var sdf_started := Time.get_ticks_usec()
	var voxel_buffer := _build_sdf_buffer(occupancy)
	var sdf_ms := float(Time.get_ticks_usec() - sdf_started) / 1000.0
	var started := Time.get_ticks_usec()
	var generated_mesh: Mesh = _mesher.call("build_mesh", voxel_buffer, [])
	var meshing_ms := float(Time.get_ticks_usec() - started) / 1000.0
	_mesh_instance.mesh = generated_mesh
	if generated_mesh == null or generated_mesh.get_surface_count() == 0:
		push_error("Transvoxel returned an empty mesh.")
		return
	var counts := _mesh_counts(generated_mesh)
	print("Mesh rebuilt | synthetic fixture | occupancy=%.2f ms | SDF=%.2f ms | Transvoxel=%.2f ms | vertices=%d | triangles=%d" % [
		occupancy_ms, sdf_ms, meshing_ms, counts.x, counts.y
	])


func _rebuild_captured_patch() -> void:
	var combined_mesh := ArrayMesh.new()
	var sdf_started := Time.get_ticks_usec()
	var section_buffers: Array = SECTION_SDF_TEST.build_captured_patch_buffers(
		_captured_occupancy,
		_captured_source_dimensions,
		_captured_source_origin,
		_captured_section_origin,
		Vector3i(_captured_patch_sections_x, _captured_patch_sections_y, _captured_patch_sections_z),
		_captured_section_size,
		_captured_buffer_size,
		1
	)
	var sdf_usec := Time.get_ticks_usec() - sdf_started
	var expected_section_count := _captured_patch_sections_x * _captured_patch_sections_y * _captured_patch_sections_z
	if section_buffers.size() != expected_section_count:
		push_error("Global SDF conversion returned %d section buffers; expected %d." % [
			section_buffers.size(), expected_section_count
		])
		return
	SECTION_SDF_TEST.validate_global_patch_buffers(
		_captured_occupancy,
		_captured_source_dimensions,
		_captured_source_origin,
		_captured_section_origin,
		Vector3i(_captured_patch_sections_x, _captured_patch_sections_y, _captured_patch_sections_z),
		_captured_section_size,
		_captured_buffer_size,
		_captured_minimum_padding,
		section_buffers
	)
	var meshing_usec := 0
	var total_vertices := 0
	var total_triangles := 0
	var empty_sections := 0

	for tile_z in range(_captured_patch_sections_z):
		for tile_y in range(_captured_patch_sections_y):
			for tile_x in range(_captured_patch_sections_x):
				var tile_index := (tile_z * _captured_patch_sections_y + tile_y) * _captured_patch_sections_x + tile_x
				var voxel_buffer: Object = section_buffers[tile_index]
				var mesh_started := Time.get_ticks_usec()
				var section_mesh: Mesh = _mesher.call("build_mesh", voxel_buffer, [])
				meshing_usec += Time.get_ticks_usec() - mesh_started
				if section_mesh == null or section_mesh.get_surface_count() == 0:
					empty_sections += 1
					continue

				var offset := Vector3(
					float(tile_x * _captured_section_size),
					float(tile_y * _captured_section_size),
					float(tile_z * _captured_section_size)
				)
				for surface_index in range(section_mesh.get_surface_count()):
					var source_arrays: Array = section_mesh.surface_get_arrays(surface_index)
					var arrays: Array = []
					arrays.resize(Mesh.ARRAY_MAX)
					for array_index in [
						Mesh.ARRAY_VERTEX,
						Mesh.ARRAY_NORMAL,
						Mesh.ARRAY_TANGENT,
						Mesh.ARRAY_COLOR,
						Mesh.ARRAY_TEX_UV,
						Mesh.ARRAY_TEX_UV2,
						Mesh.ARRAY_BONES,
						Mesh.ARRAY_WEIGHTS,
						Mesh.ARRAY_INDEX
					]:
						arrays[array_index] = source_arrays[array_index]
					var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
					for vertex_index in range(vertices.size()):
						vertices[vertex_index] += offset
					arrays[Mesh.ARRAY_VERTEX] = vertices
					combined_mesh.add_surface_from_arrays(
						section_mesh.surface_get_primitive_type(surface_index), arrays
					)
					total_vertices += vertices.size()
					var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
					total_triangles += int(indices.size() / 3)

	_mesh_instance.mesh = combined_mesh
	if total_vertices == 0:
		push_error("Transvoxel returned an empty captured patch.")
		return

	print("Captured patch mesh | sections=%d | empty=%d | size=%dx%dx%d blocks | SDF=%.2f ms | Transvoxel=%.2f ms | vertices=%d | triangles=%d" % [
		_captured_patch_sections_x * _captured_patch_sections_y * _captured_patch_sections_z, empty_sections,
		_captured_patch_sections_x * _captured_section_size,
		_captured_patch_sections_y * _captured_section_size,
		_captured_patch_sections_z * _captured_section_size,
		float(sdf_usec) / 1000.0, float(meshing_usec) / 1000.0,
		total_vertices, total_triangles
	])

func _mesh_counts(mesh: Mesh) -> Vector2i:
	var vertex_count := 0
	var triangle_count := 0
	for surface_index in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(surface_index)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		vertex_count += vertices.size()
		triangle_count += int(indices.size() / 3)
	return Vector2i(vertex_count, triangle_count)


func _build_occupancy() -> PackedByteArray:
	var occupancy := PackedByteArray()
	occupancy.resize(GRID_SIZE * GRID_SIZE * GRID_SIZE)
	for z in range(GRID_SIZE):
		for y in range(GRID_SIZE):
			for x in range(GRID_SIZE):
				var p := Vector3(x, y, z) + Vector3.ONE * 0.5 - GRID_CENTER
				var distance := p.length()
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
					distance_to_boundary = maxf(0.001, sqrt(float(nearest_squared)) - 0.5)
				var signed_distance := -distance_to_boundary if is_solid else distance_to_boundary
				voxel_buffer.call("set_voxel_f", signed_distance, x, y, z, CHANNEL_SDF)
	return voxel_buffer


func _index(x: int, y: int, z: int) -> int:
	return z * GRID_SIZE * GRID_SIZE + y * GRID_SIZE + x
