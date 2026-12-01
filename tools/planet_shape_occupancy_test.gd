extends SceneTree

const PLANET_SHAPE = preload("res://World/Planet/planet_shape.gd")

func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 73421

	for planet_size in [32, 160, 32000]:
		var scale: int = planet_size >> 5
		var radius: float = 14.0 * scale
		var center := Vector3.ONE * (float(planet_size) * 0.5)
		var minimum_elevation := INF
		var maximum_elevation := -INF

		# Sample actual surface directions and check the voxel-center rule.
		for _sample in range(12000):
			var direction := Vector3(
				rng.randf_range(-1.0, 1.0),
				rng.randf_range(-1.0, 1.0),
				rng.randf_range(-1.0, 1.0)
			)
			if direction.length_squared() < 0.0001:
				continue
			direction = direction.normalized()

			var elevation := PLANET_SHAPE.surface_elevation(
				direction.x,
				direction.y,
				direction.z,
				radius
			)
			minimum_elevation = minf(minimum_elevation, elevation)
			maximum_elevation = maxf(maximum_elevation, elevation)

			var repeated := PLANET_SHAPE.surface_elevation(
				direction.x,
				direction.y,
				direction.z,
				radius
			)
			if not is_equal_approx(elevation, repeated):
				push_error("Non-deterministic shape sample at scale %d" % scale)
				quit(1)
				return

			var distance := rng.randf_range(
				radius * 0.84,
				radius * 1.16
			)
			var point := center + direction * distance
			var cell := Vector3i(
				floori(point.x - 0.5),
				floori(point.y - 0.5),
				floori(point.z - 0.5)
			)
			var cell_center := Vector3(cell) + Vector3.ONE * 0.5
			var from_center := cell_center - center
			var cell_distance := from_center.length()
			var expected := (
				cell_distance
				<= PLANET_SHAPE.surface_radius(from_center, radius)
			)
			var actual := PLANET_SHAPE.is_base_solid(
				cell.x, cell.y, cell.z, planet_size, radius
			)
			if expected != actual:
				push_error(
					"Shape occupancy mismatch at %s scale=%d expected=%s actual=%s"
					% [str(cell), scale, str(expected), str(actual)]
				)
				quit(1)
				return

		var max_radius := PLANET_SHAPE.maximum_surface_radius(radius)
		if max_radius >= float(planet_size) * 0.5:
			push_error("Deformed planet exceeds world bounds at scale %d" % scale)
			quit(1)
			return

		if maximum_elevation - minimum_elevation < radius * 0.015:
			push_error("Terrain variation is too weak at scale %d" % scale)
			quit(1)
			return

		# Destroyed-cell deltas must override the new base terrain unchanged.
		var center_cell := Vector3i(planet_size >> 1, planet_size >> 1, planet_size >> 1)
		var section_key := Vector3i(
			center_cell.x >> 3,
			center_cell.y >> 3,
			center_cell.z >> 3
		)
		var delta := PackedByteArray()
		delta.resize(512)
		var local_index := (
			((center_cell.z & 7) << 6)
			| ((center_cell.y & 7) << 3)
			| (center_cell.x & 7)
		)
		delta[local_index] = 1
		var deltas := {section_key: delta}
		if PLANET_SHAPE.is_solid(
			center_cell.x, center_cell.y, center_cell.z,
			planet_size, radius, deltas
		):
			push_error("Destroyed-cell override failed at scale %d" % scale)
			quit(1)
			return

		print(
			"PASS deformed planet | size=%d | elevation=%.3f..%.3f | max_radius=%.3f"
			% [planet_size, minimum_elevation, maximum_elevation, max_radius]
		)

	# Exact cached-vs-uncached comparison for a complete surface chunk.
	var benchmark_size := 160
	var benchmark_radius := 70.0
	var benchmark_key := Vector3i(4, 2, 2)
	var benchmark_origin := benchmark_key * 32
	var cache_context := PLANET_SHAPE.create_context(benchmark_size, benchmark_radius)
	var cached_results := PackedByteArray()
	cached_results.resize(34 * 34 * 34)
	var output_index := 0
	var cached_start := Time.get_ticks_usec()
	for z in range(-1, 33):
		for y in range(-1, 33):
			for x in range(-1, 33):
				cached_results[output_index] = int(PLANET_SHAPE.is_base_solid_cached(
					benchmark_origin.x + x,
					benchmark_origin.y + y,
					benchmark_origin.z + z,
					cache_context
				))
				output_index += 1
	var cached_usec := Time.get_ticks_usec() - cached_start

	output_index = 0
	var uncached_start := Time.get_ticks_usec()
	for z in range(-1, 33):
		for y in range(-1, 33):
			for x in range(-1, 33):
				var expected := PLANET_SHAPE.is_base_solid(
					benchmark_origin.x + x,
					benchmark_origin.y + y,
					benchmark_origin.z + z,
					benchmark_size,
					benchmark_radius
				)
				if bool(cached_results[output_index]) != expected:
					push_error("Cached occupancy differs at sample %d" % output_index)
					quit(1)
					return
				output_index += 1
	var uncached_usec := Time.get_ticks_usec() - uncached_start
	var noise_cache: Dictionary = cache_context["noise_cache"]
	var cache_hits := int(noise_cache.get("__hits", 0))
	var cache_misses := int(noise_cache.get("__misses", 0))
	var cache_entries: int = noise_cache.size() - 3
	print(
		"PASS exact cached occupancy | samples=%d | entries=%d | hits=%d | misses=%d | cached=%.3fms | uncached=%.3fms"
		% [
			cached_results.size(), cache_entries, cache_hits, cache_misses,
			float(cached_usec) / 1000.0, float(uncached_usec) / 1000.0
		]
	)

	print("PASS all deterministic destructible planet shape tests")
	quit(0)
