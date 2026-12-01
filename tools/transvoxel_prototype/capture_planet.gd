extends SceneTree

const EXTENSION_PATH := "res://tools/transvoxel_prototype/addons/zylann.voxel/voxel.gdextension"
const OUTPUT_DATA_PATH := "res://tools/transvoxel_prototype/captured_section.bin"
const OUTPUT_CONFIG_PATH := "res://tools/transvoxel_prototype/captured_section.cfg"
const SDF_RADIUS := 3


func _initialize() -> void:
	call_deferred("_capture_planet_section")


func _capture_planet_section() -> void:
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

	# Capture one section on the +X surface. The occupancy queries go through
	# Planet.is_solid(), so the sample uses the same sphere and destroyed-cell
	# store as the live game rather than a second copy of the planet formula.
	var center: Vector3 = planet.get_planet_center()
	var target_cell := Vector3i(
		floori(center.x + float(planet.RADIUS) - 1.0),
		floori(center.y),
		floori(center.z)
	)
	var section_origin := Vector3i(
		floori(float(target_cell.x) / section_size) * section_size,
		floori(float(target_cell.y) / section_size) * section_size,
		floori(float(target_cell.z) / section_size) * section_size
	)
	var source_origin := section_origin - Vector3i.ONE * (minimum_padding + SDF_RADIUS)

	var occupancy := PackedByteArray()
	occupancy.resize(source_size * source_size * source_size)
	var solid_count := 0
	for z in range(source_size):
		for y in range(source_size):
			for x in range(source_size):
				var global_cell := source_origin + Vector3i(x, y, z)
				var solid := planet.is_solid(global_cell.x, global_cell.y, global_cell.z)
				var index := x + y * source_size + z * source_size * source_size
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
	config.set_value("capture", "section_origin", section_origin)
	config.set_value("capture", "source_origin", source_origin)
	config.set_value("capture", "section_size", section_size)
	config.set_value("capture", "buffer_size", buffer_size)
	config.set_value("capture", "source_size", source_size)
	config.set_value("capture", "sdf_radius", SDF_RADIUS)
	config.set_value("capture", "minimum_padding", minimum_padding)
	config.set_value("capture", "maximum_padding", maximum_padding)
	config.set_value("capture", "planet_size", int(planet.SIZE))
	config.set_value("capture", "planet_radius", float(planet.RADIUS))
	var config_error := config.save(OUTPUT_CONFIG_PATH)
	if config_error != OK:
		push_error("Could not write capture metadata. Error: %d" % config_error)
		quit(1)
		return

	print("--- Mine3d occupancy capture ---")
	print("Planet | size=%d | radius=%.1f" % [int(planet.SIZE), float(planet.RADIUS)])
	print("Section origin | %s | section=%d³" % [str(section_origin), section_size])
	print("Transvoxel padding | minimum=%d maximum=%d" % [minimum_padding, maximum_padding])
	print("Occupancy source | %d³ | SDF halo=%d | solid samples=%d/%d" % [
		source_size, SDF_RADIUS, solid_count, occupancy.size()
	])
	print("Wrote " + OUTPUT_DATA_PATH)
	print("Run: godot --path tools/transvoxel_prototype")
	quit()
