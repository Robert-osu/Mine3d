extends RefCounted
class_name SectionSdfTest

const SECTION_SIZE := 8
const SDF_SEARCH_RADIUS := 3
const CHANNEL_SDF := 1
const DEPTH_32_BIT := 2


static func run(mesher: Object) -> void:
	print("--- SDF fixture tests ---")
	_test_plane()
	_test_isolated_cell()
	_test_one_cell_wall()
	print("--- Adjacent section seam-input test ---")
	_test_adjacent_sections(mesher)


static func _test_plane() -> void:
	var inside := _sample_fixture_sdf(0, Vector3i(3, 4, 4))
	var outside := _sample_fixture_sdf(0, Vector3i(4, 4, 4))
	_assert_close("plane inside", inside, -0.5)
	_assert_close("plane outside", outside, 0.5)


static func _test_isolated_cell() -> void:
	var center := _sample_fixture_sdf(1, Vector3i(4, 4, 4))
	var neighbor := _sample_fixture_sdf(1, Vector3i(5, 4, 4))
	if center >= 0.0 or neighbor <= 0.0:
		push_error("Isolated-cell SDF sign test failed: center=%f neighbor=%f" % [center, neighbor])
	else:
		print("PASS isolated cell signs | center=%.3f neighbor=%.3f" % [center, neighbor])


static func _test_one_cell_wall() -> void:
	var wall := _sample_fixture_sdf(2, Vector3i(4, 4, 4))
	# The wall occupies y=1..7; y=5 is still inside it. Sample just
	# beyond its lower edge so this assertion actually tests the air side.
	var air := _sample_fixture_sdf(2, Vector3i(4, 0, 4))
	if wall >= 0.0 or air <= 0.0:
		push_error("One-cell-wall SDF sign test failed: wall=%f air=%f" % [wall, air])
	else:
		print("PASS one-cell wall signs | wall=%.3f air=%.3f" % [wall, air])


static func _test_adjacent_sections(mesher: Object) -> void:
	var minimum_padding := int(mesher.call("get_minimum_padding"))
	var maximum_padding := int(mesher.call("get_maximum_padding"))
	var buffer_size := SECTION_SIZE + minimum_padding + maximum_padding
	var left_origin := Vector3i(8, 15, 15)
	var right_origin := Vector3i(16, 15, 15)
	var left_buffer := _build_section_buffer(left_origin, minimum_padding, buffer_size)
	var right_buffer := _build_section_buffer(right_origin, minimum_padding, buffer_size)

	# The input buffers overlap by minimum_padding + maximum_padding samples.
	# Compare those samples in global coordinates, not local buffer coordinates.
	var overlap_start := maxi(left_origin.x - minimum_padding, right_origin.x - minimum_padding)
	var overlap_end := mini(
		left_origin.x + SECTION_SIZE + maximum_padding,
		right_origin.x + SECTION_SIZE + maximum_padding
	)
	var compared := 0
	var mismatches := 0
	for gz in range(left_origin.z - minimum_padding, left_origin.z + SECTION_SIZE + maximum_padding):
		for gy in range(left_origin.y - minimum_padding, left_origin.y + SECTION_SIZE + maximum_padding):
			for gx in range(overlap_start, overlap_end):
				var left_value := _read_global_sample(left_buffer, left_origin, minimum_padding, gx, gy, gz)
				var right_value := _read_global_sample(right_buffer, right_origin, minimum_padding, gx, gy, gz)
				compared += 1
				if not is_equal_approx(left_value, right_value):
					mismatches += 1

	var left_mesh: Mesh = mesher.call("build_mesh", left_buffer, [])
	var right_mesh: Mesh = mesher.call("build_mesh", right_buffer, [])
	var left_vertices := _vertex_count(left_mesh)
	var right_vertices := _vertex_count(right_mesh)

	# VoxelMesher removes the input padding from output vertex coordinates.
	# Therefore the shared section face is x=SECTION_SIZE in the left mesh
	# and x=0 in the right mesh. Compare the actual generated seam vertices,
	# not merely the overlapping SDF input samples.
	var left_seam := _collect_seam_vertices(left_mesh, float(SECTION_SIZE))
	var right_seam := _collect_seam_vertices(right_mesh, 0.0)
	var seam_missing := 0
	for key in left_seam:
		if not right_seam.has(key):
			seam_missing += 1
	var right_only := 0
	for key in right_seam:
		if not left_seam.has(key):
			right_only += 1

	print(
		"Section buffers | size=%d³ | padding=%d/%d | shared samples=%d | mismatches=%d"
		% [buffer_size, minimum_padding, maximum_padding, compared, mismatches]
	)
	print(
		"Section meshes | left vertices=%d | right vertices=%d | seam vertices=%d/%d | missing=%d/%d"
		% [left_vertices, right_vertices, left_seam.size(), right_seam.size(), seam_missing, right_only]
	)
	if mismatches != 0:
		push_error("Adjacent section SDF samples differ in their shared input region.")
	elif left_vertices == 0 or right_vertices == 0:
		push_error("Adjacent section mesher smoke test returned an empty mesh.")
	elif left_seam.is_empty() or right_seam.is_empty():
		push_error("No vertices were generated on the shared section plane; inspect mesh bounds and fixture.")
	elif seam_missing != 0 or right_only != 0:
		push_error("Adjacent section boundary vertices do not match.")
	else:
		print("PASS adjacent section SDF samples and generated boundary vertices")


static func _collect_seam_vertices(mesh: Mesh, plane_x: float) -> Dictionary:
	var result := {}
	if mesh == null:
		return result

	const POSITION_EPSILON := 0.0001
	const QUANTIZATION := 10000.0
	for surface_index in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(surface_index)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for vertex in vertices:
			if absf(vertex.x - plane_x) > POSITION_EPSILON:
				continue
			var y := roundi(vertex.y * QUANTIZATION)
			var z := roundi(vertex.z * QUANTIZATION)
			result["%d:%d" % [y, z]] = true
	return result


static func _build_section_buffer(
	section_origin: Vector3i,
	minimum_padding: int,
	buffer_size: int
) -> Object:
	var buffer: Object = ClassDB.instantiate("VoxelBuffer")
	buffer.call("create", buffer_size, buffer_size, buffer_size)
	buffer.call("set_channel_depth", CHANNEL_SDF, DEPTH_32_BIT)
	for z in range(buffer_size):
		for y in range(buffer_size):
			for x in range(buffer_size):
				var global_pos := section_origin + Vector3i(x, y, z) - Vector3i.ONE * minimum_padding
				var value := _sample_planet_sdf(global_pos)
				buffer.call("set_voxel_f", value, x, y, z, CHANNEL_SDF)
	return buffer


static func _read_global_sample(
	buffer: Object,
	section_origin: Vector3i,
	minimum_padding: int,
	gx: int,
	gy: int,
	gz: int
) -> float:
	var local := Vector3i(gx, gy, gz) - section_origin + Vector3i.ONE * minimum_padding
	return float(buffer.call("get_voxel_f", local.x, local.y, local.z, CHANNEL_SDF))


static func _sample_planet_sdf(position: Vector3i) -> float:
	return _sample_sdf(position, -1)


static func _sample_fixture_sdf(kind: int, position: Vector3i) -> float:
	return _sample_sdf(position, kind)


static func _sample_sdf(position: Vector3i, fixture_kind: int) -> float:
	var is_solid: bool = _is_solid(fixture_kind, position)
	var nearest_squared := SDF_SEARCH_RADIUS * SDF_SEARCH_RADIUS + 1
	for dz in range(-SDF_SEARCH_RADIUS, SDF_SEARCH_RADIUS + 1):
		for dy in range(-SDF_SEARCH_RADIUS, SDF_SEARCH_RADIUS + 1):
			for dx in range(-SDF_SEARCH_RADIUS, SDF_SEARCH_RADIUS + 1):
				var distance_squared := dx * dx + dy * dy + dz * dz
				if distance_squared == 0 or distance_squared >= nearest_squared:
					continue
				var neighbor := position + Vector3i(dx, dy, dz)
				if _is_solid(fixture_kind, neighbor) != is_solid:
					nearest_squared = distance_squared
	var distance_to_boundary := 3.5
	if nearest_squared <= SDF_SEARCH_RADIUS * SDF_SEARCH_RADIUS:
		distance_to_boundary = maxf(0.001, sqrt(float(nearest_squared)) - 0.5)
	return -distance_to_boundary if is_solid else distance_to_boundary


static func _is_solid(fixture_kind: int, position: Vector3i) -> bool:
	if fixture_kind >= 0:
		return _fixture_solid(fixture_kind, position)
	var p := Vector3(position) + Vector3.ONE * 0.5 - Vector3(12.0, 12.0, 12.0)
	var detail := (
		0.52 * sin(p.x * 0.82 + p.z * 0.31) * cos(p.y * 0.73 - p.x * 0.27)
		+ 0.24 * sin(p.z * 1.31 + p.y * 0.46)
	)
	return p.length() <= 7.2 + detail


static func _fixture_solid(kind: int, p: Vector3i) -> bool:
	match kind:
		0:
			return p.x < 4
		1:
			return p == Vector3i(4, 4, 4)
		2:
			return p.x == 4 and p.y >= 1 and p.y <= 7 and p.z >= 1 and p.z <= 7
	return false


static func _assert_close(label: String, actual: float, expected: float) -> void:
	if not is_equal_approx(actual, expected):
		push_error("%s failed: expected %.3f, got %.3f" % [label, expected, actual])
	else:
		print("PASS %s | %.3f" % [label, actual])


static func _vertex_count(mesh: Mesh) -> int:
	if mesh == null or mesh.get_surface_count() == 0:
		return 0
	var arrays: Array = mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	return vertices.size()
