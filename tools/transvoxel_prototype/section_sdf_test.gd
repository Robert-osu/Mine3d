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
	print("--- EDT versus bounded baseline benchmark ---")
	_benchmark_edt()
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
	print("SDF source | size=%d³ | occupancy halo=%d | cropped mesher input=%d³" % [buffer_size + SDF_SEARCH_RADIUS * 2, SDF_SEARCH_RADIUS, buffer_size])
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
	# The mesher needs 11³ samples for an 8³ output section. Each of those
	# samples needs a radius-3 occupancy neighborhood for the clamped SDF,
	# so build a 17³ source volume and crop its central 11³ region.
	var source_size := buffer_size + SDF_SEARCH_RADIUS * 2
	var source_origin := section_origin - Vector3i.ONE * (minimum_padding + SDF_SEARCH_RADIUS)
	var occupancy := PackedByteArray()
	occupancy.resize(source_size * source_size * source_size)
	for z in range(source_size):
		for y in range(source_size):
			for x in range(source_size):
				var global_pos := source_origin + Vector3i(x, y, z)
				occupancy[_volume_index(x, y, z, source_size)] = 1 if _is_solid(-1, global_pos) else 0

	var to_solid := _edt_squared_distance(occupancy, source_size, true)
	var to_air := _edt_squared_distance(occupancy, source_size, false)
	var buffer: Object = ClassDB.instantiate("VoxelBuffer")
	buffer.call("create", buffer_size, buffer_size, buffer_size)
	buffer.call("set_channel_depth", CHANNEL_SDF, DEPTH_32_BIT)
	for z in range(buffer_size):
		for y in range(buffer_size):
			for x in range(buffer_size):
				var source_x := x + SDF_SEARCH_RADIUS
				var source_y := y + SDF_SEARCH_RADIUS
				var source_z := z + SDF_SEARCH_RADIUS
				var source_index := _volume_index(source_x, source_y, source_z, source_size)
				var is_solid := occupancy[source_index] != 0
				var squared_distance: float = to_air[source_index] if is_solid else to_solid[source_index]
				var distance := 3.5
				if squared_distance <= float(SDF_SEARCH_RADIUS * SDF_SEARCH_RADIUS):
					distance = maxf(0.001, sqrt(squared_distance) - 0.5)
				var value := -distance if is_solid else distance
				buffer.call("set_voxel_f", value, x, y, z, CHANNEL_SDF)
	return buffer



# Builds the Transvoxel input buffer from a captured authoritative occupancy
# source. The source includes the radius-3 neighborhood around every mesher
# sample, so the EDT never treats a cropped edge as artificial empty space.
static func build_captured_section_buffer(
	occupancy: PackedByteArray,
	source_size: int,
	buffer_size: int
) -> Object:
	var expected_source_size := buffer_size + SDF_SEARCH_RADIUS * 2
	if source_size != expected_source_size or occupancy.size() != source_size * source_size * source_size:
		push_error("Captured occupancy dimensions do not match the expected SDF halo.")
		return null

	var to_solid := _edt_squared_distance(occupancy, source_size, true)
	var to_air := _edt_squared_distance(occupancy, source_size, false)
	var buffer: Object = ClassDB.instantiate("VoxelBuffer")
	buffer.call("create", buffer_size, buffer_size, buffer_size)
	buffer.call("set_channel_depth", CHANNEL_SDF, DEPTH_32_BIT)

	for z in range(buffer_size):
		for y in range(buffer_size):
			for x in range(buffer_size):
				var sx := x + SDF_SEARCH_RADIUS
				var sy := y + SDF_SEARCH_RADIUS
				var sz := z + SDF_SEARCH_RADIUS
				var source_index := _volume_index(sx, sy, sz, source_size)
				var is_solid := occupancy[source_index] != 0
				var squared_distance: float = to_air[source_index] if is_solid else to_solid[source_index]
				var distance := 3.5
				if squared_distance <= float(SDF_SEARCH_RADIUS * SDF_SEARCH_RADIUS):
					distance = maxf(0.001, sqrt(squared_distance) - 0.5)
				var value := -distance if is_solid else distance
				buffer.call("set_voxel_f", value, x, y, z, CHANNEL_SDF)
	return buffer


# Builds the entire captured SDF field once, then crops the exact Transvoxel
# input region for every section. Shared samples therefore come from the same
# global distance transforms rather than repeating EDT for each 17³ tile.
static func build_captured_patch_buffers(
	occupancy: PackedByteArray,
	dimensions: Vector3i,
	source_origin: Vector3i,
	patch_origin: Vector3i,
	section_counts: Vector3i,
	section_size: int,
	buffer_size: int,
	minimum_padding: int
) -> Array:
	var expected := dimensions.x * dimensions.y * dimensions.z
	if dimensions.x <= 0 or dimensions.y <= 0 or dimensions.z <= 0 or occupancy.size() != expected:
		push_error("Captured patch occupancy dimensions are invalid.")
		return []
	var to_solid := _edt_squared_distance_rect(occupancy, dimensions, true)
	var to_air := _edt_squared_distance_rect(occupancy, dimensions, false)
	var buffers: Array = []
	for tile_z in range(section_counts.z):
		for tile_y in range(section_counts.y):
			for tile_x in range(section_counts.x):
				var section_origin := patch_origin + Vector3i(
					tile_x * section_size, tile_y * section_size, tile_z * section_size
				)
				var buffer: Object = ClassDB.instantiate("VoxelBuffer")
				buffer.call("create", buffer_size, buffer_size, buffer_size)
				buffer.call("set_channel_depth", CHANNEL_SDF, DEPTH_32_BIT)
				for z in range(buffer_size):
					for y in range(buffer_size):
						for x in range(buffer_size):
							var global_sample := section_origin - Vector3i.ONE * minimum_padding + Vector3i(x, y, z)
							var local := global_sample - source_origin
							if local.x < 0 or local.y < 0 or local.z < 0 or local.x >= dimensions.x or local.y >= dimensions.y or local.z >= dimensions.z:
								push_error("Global SDF volume does not cover a section input sample.")
								return []
							var index := _volume_index_rect(local.x, local.y, local.z, dimensions)
							var is_solid := occupancy[index] != 0
							var squared_distance: float = to_air[index] if is_solid else to_solid[index]
							var distance := 3.5
							if squared_distance <= float(SDF_SEARCH_RADIUS * SDF_SEARCH_RADIUS):
								distance = maxf(0.001, sqrt(squared_distance) - 0.5)
							var value := -distance if is_solid else distance
							buffer.call("set_voxel_f", value, x, y, z, CHANNEL_SDF)
				buffers.append(buffer)
	return buffers


# Cross-check selected sections against the original independent 17³ EDT path.
# This catches rectangular indexing, global-origin, and crop-offset mistakes.
static func validate_global_patch_buffers(
	occupancy: PackedByteArray,
	dimensions: Vector3i,
	source_origin: Vector3i,
	patch_origin: Vector3i,
	section_counts: Vector3i,
	section_size: int,
	buffer_size: int,
	minimum_padding: int,
	global_buffers: Array
) -> bool:
	var checks: Array[Vector3i] = [
		Vector3i.ZERO,
		Vector3i(section_counts.x / 2, section_counts.y / 2, section_counts.z / 2),
		Vector3i(section_counts.x - 1, section_counts.y - 1, section_counts.z - 1),
		Vector3i(section_counts.x / 2, 0, 0),
		Vector3i(section_counts.x / 2, section_counts.y - 1, section_counts.z - 1),
		Vector3i(section_counts.x - 1, section_counts.y / 2, section_counts.z / 2)
	]
	var seen := {}
	var checked_sections := 0
	var compared_samples := 0
	var mismatches := 0
	var independent_source_size := buffer_size + SDF_SEARCH_RADIUS * 2
	for tile in checks:
		var tile_key := "%d:%d:%d" % [tile.x, tile.y, tile.z]
		if seen.has(tile_key):
			continue
		seen[tile_key] = true
		var tile_index := (tile.z * section_counts.y + tile.y) * section_counts.x + tile.x
		if tile_index < 0 or tile_index >= global_buffers.size():
			push_error("Global SDF validation selected a missing section buffer.")
			return false
		var section_origin := patch_origin + tile * section_size
		var independent_origin := section_origin - Vector3i.ONE * (minimum_padding + SDF_SEARCH_RADIUS)
		var independent_occupancy := PackedByteArray()
		independent_occupancy.resize(independent_source_size * independent_source_size * independent_source_size)
		for z in range(independent_source_size):
			for y in range(independent_source_size):
				for x in range(independent_source_size):
					var global_cell := independent_origin + Vector3i(x, y, z)
					var local := global_cell - source_origin
					var global_index := _volume_index_rect(local.x, local.y, local.z, dimensions)
					var local_index := _volume_index(x, y, z, independent_source_size)
					independent_occupancy[local_index] = occupancy[global_index]
		var independent_buffer: Object = build_captured_section_buffer(
			independent_occupancy, independent_source_size, buffer_size
		)
		var global_buffer: Object = global_buffers[tile_index]
		for z in range(buffer_size):
			for y in range(buffer_size):
				for x in range(buffer_size):
					var expected := float(independent_buffer.call("get_voxel_f", x, y, z, CHANNEL_SDF))
					var actual := float(global_buffer.call("get_voxel_f", x, y, z, CHANNEL_SDF))
					compared_samples += 1
					if absf(expected - actual) > 0.000001:
						mismatches += 1
		checked_sections += 1
	print("Global vs independent EDT | sections=%d | samples=%d | mismatches=%d" % [
		checked_sections, compared_samples, mismatches
	])
	if mismatches != 0:
		push_error("Global SDF differs from independent per-section EDT.")
		return false
	print("PASS global SDF matches independent per-section EDT")
	return true


static func _edt_squared_distance_rect(
	occupancy: PackedByteArray,
	dimensions: Vector3i,
	target_solid: bool
) -> PackedFloat64Array:
	const INF := 1.0e20
	var distances := PackedFloat64Array()
	distances.resize(occupancy.size())
	for i in range(occupancy.size()):
		var is_solid := occupancy[i] != 0
		distances[i] = 0.0 if is_solid == target_solid else INF
	for axis in range(3):
		distances = _edt_axis_pass_rect(distances, dimensions, axis)
	return distances


static func _edt_axis_pass_rect(
	input_data: PackedFloat64Array,
	dimensions: Vector3i,
	axis: int
) -> PackedFloat64Array:
	var output := PackedFloat64Array()
	output.resize(input_data.size())
	var line_size := dimensions.x
	var line_count := dimensions.y * dimensions.z
	var stride := 1
	if axis == 1:
		line_size = dimensions.y
		line_count = dimensions.x * dimensions.z
		stride = dimensions.x
	elif axis == 2:
		line_size = dimensions.z
		line_count = dimensions.x * dimensions.y
		stride = dimensions.x * dimensions.y
	var line_input := PackedFloat64Array()
	line_input.resize(line_size)
	for line in range(line_count):
		var base_index := 0
		if axis == 0:
			base_index = (line / dimensions.y) * dimensions.x * dimensions.y + (line % dimensions.y) * dimensions.x
		elif axis == 1:
			base_index = (line / dimensions.x) * dimensions.x * dimensions.y + (line % dimensions.x)
		else:
			base_index = (line / dimensions.x) * dimensions.x + (line % dimensions.x)
		for q in range(line_size):
			line_input[q] = input_data[base_index + q * stride]
		var transformed := _edt_1d(line_input)
		for q in range(line_size):
			output[base_index + q * stride] = transformed[q]
	return output


static func _volume_index_rect(x: int, y: int, z: int, dimensions: Vector3i) -> int:
	return x + y * dimensions.x + z * dimensions.x * dimensions.y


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


# Compares the existing bounded nearest-opposite-cell estimate with an exact
# separable squared Euclidean distance transform on the same occupancy volume.
# This is deliberately a prototype benchmark, not a production converter.
static func _benchmark_edt() -> void:
	const SMALL_SIZE := 16
	const LARGE_SIZE := 32
	const RADIUS := 3
	const CLAMP_DISTANCE := 3.5
	var fixtures := [
		{"name": "sphere", "kind": 0},
		{"name": "plane", "kind": 1},
		{"name": "convex corner", "kind": 2},
		{"name": "concave corner", "kind": 3},
		{"name": "one-cell wall", "kind": 4},
		{"name": "narrow tunnel", "kind": 5},
		{"name": "cave and overhang", "kind": 6},
		{"name": "mined cell", "kind": 7}
	]
	print("EDT topology comparison | radius=%d | clamp=%.1f" % [RADIUS, CLAMP_DISTANCE])
	for fixture in fixtures:
		_benchmark_edt_case(
			str(fixture.name),
			int(fixture.kind),
			SMALL_SIZE,
			RADIUS,
			CLAMP_DISTANCE
		)
	print("--- Larger-volume scaling check ---")
	_benchmark_edt_case("sphere 32³", 0, LARGE_SIZE, RADIUS, CLAMP_DISTANCE)


static func _benchmark_edt_case(
	label: String,
	fixture_kind: int,
	size: int,
	radius: int,
	clamp_distance: float
) -> void:
	var occupancy := _build_fixture_occupancy(fixture_kind, size)
	var started := Time.get_ticks_usec()
	var baseline := _build_bounded_sdf(occupancy, size, radius, clamp_distance)
	var baseline_usec := Time.get_ticks_usec() - started

	started = Time.get_ticks_usec()
	var to_solid := _edt_squared_distance(occupancy, size, true)
	var to_air := _edt_squared_distance(occupancy, size, false)
	var edt := PackedFloat32Array()
	edt.resize(occupancy.size())
	for i in range(occupancy.size()):
		var squared_distance: float = to_air[i] if occupancy[i] != 0 else to_solid[i]
		var distance := clamp_distance
		if squared_distance <= float(radius * radius):
			distance = maxf(0.001, sqrt(squared_distance) - 0.5)
		edt[i] = -distance if occupancy[i] != 0 else distance
	var edt_usec := Time.get_ticks_usec() - started

	var max_error := 0.0
	var total_error := 0.0
	for i in range(baseline.size()):
		var error := absf(float(baseline[i]) - float(edt[i]))
		max_error = maxf(max_error, error)
		total_error += error
	var mean_error := total_error / float(maxi(1, baseline.size()))
	var speedup := float(baseline_usec) / float(maxi(1, edt_usec))
	print(
		"%s | %d³ | bounded=%0.3f ms | EDT=%0.3f ms | speedup=%0.2fx | max error=%0.6f | mean=%0.6f"
		% [
			label, size,
			float(baseline_usec) / 1000.0,
			float(edt_usec) / 1000.0,
			speedup, max_error, mean_error
		]
	)
	if max_error > 0.00001:
		push_error("EDT differs from bounded baseline for fixture '%s'." % label)


static func _build_fixture_occupancy(kind: int, size: int) -> PackedByteArray:
	var occupancy := PackedByteArray()
	occupancy.resize(size * size * size)
	var center := float(size) * 0.5
	for z in range(size):
		for y in range(size):
			for x in range(size):
				var p := Vector3(x, y, z) - Vector3.ONE * center
				var solid := false
				match kind:
					0:
						var sphere_detail := (
							0.52 * sin(p.x * 0.82 + p.z * 0.31) * cos(p.y * 0.73 - p.x * 0.27)
							+ 0.24 * sin(p.z * 1.31 + p.y * 0.46)
						)
						solid = p.length() <= float(size) * 0.30 + sphere_detail
					1:
						solid = x < int(center)
					2:
						solid = x < int(center) and y < int(center) and z < int(center)
					3:
						solid = x < int(center) or y < int(center) or z < int(center)
					4:
						solid = x == int(center) and y >= 2 and y < size - 2 and z >= 2 and z < size - 2
					5:
						solid = not (absf(float(y) - center) <= 1.0 and absf(float(z) - center) <= 1.0)
					6:
						var ground := float(y) < center + 2.0 + 1.5 * sin(float(x) * 0.35)
						var cave_center := Vector3(center, center - 3.0, center)
						var cave := (Vector3(x, y, z) - cave_center).length() < 4.0
						solid = ground and not cave
					7:
						var mined_sphere_detail := 0.35 * sin(p.x * 0.7) * cos(p.z * 0.6)
						solid = p.length() <= float(size) * 0.34 + mined_sphere_detail
						# Remove one whole block from the otherwise solid planet.
						if x == int(center) and y == int(center) and z == int(center):
							solid = false
				occupancy[_volume_index(x, y, z, size)] = 1 if solid else 0
	return occupancy

static func _build_bounded_sdf(
	occupancy: PackedByteArray,
	size: int,
	radius: int,
	clamp_distance: float
) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	result.resize(occupancy.size())
	for z in range(size):
		for y in range(size):
			for x in range(size):
				var index := _volume_index(x, y, z, size)
				var is_solid := occupancy[index] != 0
				var nearest_squared := radius * radius + 1
				for dz in range(-radius, radius + 1):
					for dy in range(-radius, radius + 1):
						for dx in range(-radius, radius + 1):
							var distance_squared := dx * dx + dy * dy + dz * dz
							if distance_squared == 0 or distance_squared >= nearest_squared:
								continue
							var nx := x + dx
							var ny := y + dy
							var nz := z + dz
							if nx < 0 or ny < 0 or nz < 0 or nx >= size or ny >= size or nz >= size:
								continue
							if (occupancy[_volume_index(nx, ny, nz, size)] != 0) != is_solid:
								nearest_squared = distance_squared
				var distance := clamp_distance
				if nearest_squared <= radius * radius:
					distance = maxf(0.001, sqrt(float(nearest_squared)) - 0.5)
				result[index] = -distance if is_solid else distance
	return result


static func _edt_squared_distance(
	occupancy: PackedByteArray,
	size: int,
	target_solid: bool
) -> PackedFloat64Array:
	const INF := 1.0e20
	var distances := PackedFloat64Array()
	distances.resize(occupancy.size())
	for i in range(occupancy.size()):
		var is_solid := occupancy[i] != 0
		distances[i] = 0.0 if is_solid == target_solid else INF

	# Three one-dimensional lower-envelope passes produce the exact squared
	# Euclidean distance to the nearest target voxel centre.
	for axis in range(3):
		distances = _edt_axis_pass(distances, size, axis)
	return distances


static func _edt_axis_pass(
	input_data: PackedFloat64Array,
	size: int,
	axis: int
) -> PackedFloat64Array:
	var output := PackedFloat64Array()
	output.resize(input_data.size())
	var stride := 1
	if axis == 1:
		stride = size
	elif axis == 2:
		stride = size * size

	var line_input := PackedFloat64Array()
	line_input.resize(size)
	for line in range(size * size):
		var base_index := 0
		if axis == 0:
			base_index = (line / size) * size * size + (line % size) * size
		elif axis == 1:
			base_index = (line / size) * size * size + (line % size)
		else:
			base_index = (line / size) * size + (line % size)

		for q in range(size):
			line_input[q] = input_data[base_index + q * stride]
		var transformed := _edt_1d(line_input)
		for q in range(size):
			output[base_index + q * stride] = transformed[q]
	return output


static func _edt_1d(values: PackedFloat64Array) -> PackedFloat64Array:
	const INF := 1.0e20
	var size := values.size()
	var result := PackedFloat64Array()
	result.resize(size)
	var sites := PackedInt32Array()
	sites.resize(size)
	var boundaries := PackedFloat64Array()
	boundaries.resize(size + 1)

	var first_site := -1
	for q in range(size):
		if values[q] < INF * 0.5:
			first_site = q
			break
	if first_site == -1:
		for q in range(size):
			result[q] = INF
		return result

	var k := 0
	sites[0] = first_site
	boundaries[0] = -INF
	boundaries[1] = INF
	for q in range(first_site + 1, size):
		if values[q] >= INF * 0.5:
			continue
		var intersection := (
			(values[q] + float(q * q))
			- (values[sites[k]] + float(sites[k] * sites[k]))
		) / float(2 * (q - sites[k]))
		while k > 0 and intersection <= boundaries[k]:
			k -= 1
			intersection = (
				(values[q] + float(q * q))
				- (values[sites[k]] + float(sites[k] * sites[k]))
			) / float(2 * (q - sites[k]))
		k += 1
		sites[k] = q
		boundaries[k] = intersection
		boundaries[k + 1] = INF

	k = 0
	for q in range(size):
		while boundaries[k + 1] < float(q):
			k += 1
		var delta := q - sites[k]
		result[q] = float(delta * delta) + values[sites[k]]
	return result


static func _volume_index(x: int, y: int, z: int, size: int) -> int:
	return x + y * size + z * size * size
