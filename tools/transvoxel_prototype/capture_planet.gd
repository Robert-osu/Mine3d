extends SceneTree

const EXTENSION_PATH := "res://tools/transvoxel_prototype/addons/zylann.voxel/voxel.gdextension"
const OUTPUT_DATA_PATH := "res://tools/transvoxel_prototype/captured_section.bin"
const OUTPUT_CONFIG_PATH := "res://tools/transvoxel_prototype/captured_section.cfg"
const SDF_RADIUS := 3
const PATCH_SECTIONS_X := 6
const PATCH_SECTIONS_Y := 12
const PATCH_SECTIONS_Z := 12
const CAPTURE_PLANET_SCALE := 5
const USE_SHAPE_EXPERIMENT := true
const SHAPE_EXPERIMENT = preload("res://tools/transvoxel_prototype/planet_shape_experiment.gd")


func _initialize() -> void:
	call_deferred("_capture_planet_patch")


func _capture_planet_patch() -> void:
	var main_scene_path := str(ProjectSettings.get_setting("application/run/main_scene"))
	var packed_scene := load(main_scene_path) as PackedScene
	if packed_scene == null:
		push_error("Could not load Mine3d main scene: " + main_scene_path)
		quit(1)
		return

	root.add_child(packed_scene.instantiate())

	var planet: Planet = null
	for frame in range(120):
		await process_frame
		var planets := get_nodes_in_group("planet")
		if not planets.is_empty():
			planet = planets[0] as Planet
			break

	if planet == null:
		push_error("Planet node was not found after loading the main scene.")
		quit(1)
		return

	# Override only this isolated capture instance. Planet.SIZE and RADIUS
	# derive from world_scale, so is_solid() uses the requested compact world.
	planet.world_scale = CAPTURE_PLANET_SCALE

	var extension := load(EXTENSION_PATH)
	if extension == null:
		push_error("Could not load the Voxel Tools extension from " + EXTENSION_PATH)
		quit(1)
		return
	if not ClassDB.class_exists("VoxelMesherTransvoxel"):
		push_error("VoxelMesherTransvoxel is not registered.")
		quit(1)
		return

	var mesher: Object = ClassDB.instantiate("VoxelMesherTransvoxel")
	if mesher == null:
		push_error("Could not instantiate VoxelMesherTransvoxel.")
		quit(1)
		return

	var minimum_padding := int(mesher.call("get_minimum_padding"))
	var maximum_padding := int(mesher.call("get_maximum_padding"))
	var section_size := int(planet.SECTION_SIZE)
	var buffer_size := section_size + minimum_padding + maximum_padding
	var source_size := buffer_size + SDF_RADIUS * 2
	var shape_noise_fields: Dictionary = SHAPE_EXPERIMENT.create_noise_fields()

	# Capture a contiguous 3D volume around the +X surface. A tangent-only
	# grid at one fixed X coordinate is merely a planar cross-section and
	# produces a disk, not a curved surface patch.
	var center: Vector3 = planet.get_planet_center()
	var target_cell := Vector3i(
		floori(center.x + float(planet.RADIUS) - 1.0),
		floori(center.y),
		floori(center.z)
	)
	var center_section := Vector3i(
		floori(float(target_cell.x) / section_size) * section_size,
		floori(float(target_cell.y) / section_size) * section_size,
		floori(float(target_cell.z) / section_size) * section_size
	)
	var patch_origin := center_section - Vector3i(
		(PATCH_SECTIONS_X / 2) * section_size,
		(PATCH_SECTIONS_Y / 2) * section_size,
		(PATCH_SECTIONS_Z / 2) * section_size
	)
	# One global occupancy volume contains every section's mesher input plus
	# the full radius-3 SDF halo. This avoids storing and processing the same
	# overlapping 17³ source neighborhoods 864 times.
	var source_origin := patch_origin - Vector3i.ONE * (minimum_padding + SDF_RADIUS)
	var patch_size := Vector3i(
		PATCH_SECTIONS_X * section_size,
		PATCH_SECTIONS_Y * section_size,
		PATCH_SECTIONS_Z * section_size
	)
	var source_dimensions := Vector3i(
		patch_size.x + minimum_padding + maximum_padding + SDF_RADIUS * 2,
		patch_size.y + minimum_padding + maximum_padding + SDF_RADIUS * 2,
		patch_size.z + minimum_padding + maximum_padding + SDF_RADIUS * 2
	)
	var occupancy := PackedByteArray()
	occupancy.resize(source_dimensions.x * source_dimensions.y * source_dimensions.z)
	var solid_count := 0

	for z in range(source_dimensions.z):
		for y in range(source_dimensions.y):
			for x in range(source_dimensions.x):
				var global_cell := source_origin + Vector3i(x, y, z)
				var solid := planet.is_solid(global_cell.x, global_cell.y, global_cell.z)
				if USE_SHAPE_EXPERIMENT:
					solid = SHAPE_EXPERIMENT.is_solid(
						global_cell, int(planet.SIZE), float(planet.RADIUS), shape_noise_fields
					)
				var index := x + y * source_dimensions.x + z * source_dimensions.x * source_dimensions.y
				occupancy[index] = 1 if solid else 0
				if solid:
					solid_count += 1

	var data_file := FileAccess.open(OUTPUT_DATA_PATH, FileAccess.WRITE)
	if data_file == null:
		push_error("Could not write captured occupancy: " + OUTPUT_DATA_PATH)
		quit(1)
		return
	data_file.store_buffer(occupancy)
	data_file.close()

	var config := ConfigFile.new()
	config.set_value("capture", "section_origin", patch_origin)
	config.set_value("capture", "source_origin", source_origin)
	config.set_value("capture", "center_section_origin", center_section)
	config.set_value("capture", "section_size", section_size)
	config.set_value("capture", "patch_sections_x", PATCH_SECTIONS_X)
	config.set_value("capture", "patch_sections_y", PATCH_SECTIONS_Y)
	config.set_value("capture", "patch_sections_z", PATCH_SECTIONS_Z)
	config.set_value("capture", "patch_size_x", PATCH_SECTIONS_X * section_size)
	config.set_value("capture", "patch_size_y", PATCH_SECTIONS_Y * section_size)
	config.set_value("capture", "patch_size_z", PATCH_SECTIONS_Z * section_size)
	config.set_value("capture", "buffer_size", buffer_size)
	config.set_value("capture", "source_size", source_size)
	config.set_value("capture", "source_size_x", source_dimensions.x)
	config.set_value("capture", "source_size_y", source_dimensions.y)
	config.set_value("capture", "source_size_z", source_dimensions.z)
	config.set_value("capture", "sdf_radius", SDF_RADIUS)
	config.set_value("capture", "minimum_padding", minimum_padding)
	config.set_value("capture", "maximum_padding", maximum_padding)
	config.set_value("capture", "planet_size", int(planet.SIZE))
	config.set_value("capture", "planet_radius", float(planet.RADIUS))
	config.set_value("capture", "shape_experiment", USE_SHAPE_EXPERIMENT)
	config.set_value("capture", "shape_seed", SHAPE_EXPERIMENT.SHAPE_SEED)
	var config_error := config.save(OUTPUT_CONFIG_PATH)
	if config_error != OK:
		push_error("Could not write capture metadata. Error: %d" % config_error)
		quit(1)
		return

	print("--- Mine3d 3D surface volume capture ---")
	print("Planet | scale=%d | size=%d | radius=%.1f" % [CAPTURE_PLANET_SCALE, int(planet.SIZE), float(planet.RADIUS)])
	print("Shape | %s | seed=%d" % ["multi-scale deterministic" if USE_SHAPE_EXPERIMENT else "original Planet.is_solid", SHAPE_EXPERIMENT.SHAPE_SEED])
	print("Patch origin | %s | %dx%dx%d sections | patch=%dx%dx%d blocks" % [
		str(patch_origin), PATCH_SECTIONS_X, PATCH_SECTIONS_Y, PATCH_SECTIONS_Z,
		PATCH_SECTIONS_X * section_size, PATCH_SECTIONS_Y * section_size, PATCH_SECTIONS_Z * section_size
	])
	print("Center section | %s" % str(center_section))
	print("Transvoxel padding | minimum=%d maximum=%d" % [minimum_padding, maximum_padding])
	print("Global occupancy | %dx%dx%d | SDF halo=%d | sections=%d" % [
		source_dimensions.x, source_dimensions.y, source_dimensions.z,
		SDF_RADIUS, PATCH_SECTIONS_X * PATCH_SECTIONS_Y * PATCH_SECTIONS_Z
	])
	print("Solid samples | %d/%d" % [solid_count, occupancy.size()])
	print("Wrote " + OUTPUT_DATA_PATH)
	print("Run: godot --path tools/transvoxel_prototype")
	quit()
