extends RefCounted
class_name PlanetShape

const ALGORITHM_VERSION: int = 1
const SHAPE_SEED: int = 73421
const MAX_DISPLACEMENT_RATIO: float = 0.13
const BROAD_DOMAIN: float = 2.8
const MEDIUM_DOMAIN: float = 14.0
const FINE_DOMAIN: float = 48.0
const BROAD_AMPLITUDE: float = 0.08
const MEDIUM_AMPLITUDE: float = 0.025
const RIDGE_AMPLITUDE: float = 0.025
const FINE_AMPLITUDE: float = 0.008


# Контекст создаётся отдельно для каждой задачи генерации чанка.
# Его Dictionary и кэш принадлежат одному worker-потоку и не разделяются.
static func create_context(planet_size: int, planet_radius: float) -> Dictionary:
    var minimum_radius_twice := planet_radius * (1.0 - MAX_DISPLACEMENT_RATIO) * 2.0
    var maximum_radius_twice := planet_radius * (1.0 + MAX_DISPLACEMENT_RATIO) * 2.0
    return {
        "planet_size": planet_size,
        "planet_radius": planet_radius,
        "minimum_radius_squared_twice": minimum_radius_twice * minimum_radius_twice,
        "maximum_radius_squared_twice": maximum_radius_twice * maximum_radius_twice,
        "noise_cache": {"__cache_enabled": true},
        "cache_hits": 0,
        "cache_misses": 0
    }


static func is_solid(
    x: int, y: int, z: int,
    planet_size: int,
    planet_radius: float,
    destroyed_sections: Dictionary
) -> bool:
    if not is_base_solid(x, y, z, planet_size, planet_radius):
        return false
    return not _is_destroyed(x, y, z, destroyed_sections)


# Exact same occupancy rule, with a worker-local cache for repeated noise lattice points.
static func is_solid_cached(
    x: int, y: int, z: int,
    destroyed_sections: Dictionary,
    context: Dictionary
) -> bool:
    if not is_base_solid_cached(x, y, z, context):
        return false
    return not _is_destroyed(x, y, z, destroyed_sections)


static func _is_destroyed(
    x: int, y: int, z: int,
    destroyed_sections: Dictionary
) -> bool:
    if destroyed_sections.is_empty():
        return false
    var section_key := Vector3i(x >> 3, y >> 3, z >> 3)
    if not destroyed_sections.has(section_key):
        return false
    var delta: PackedByteArray = destroyed_sections[section_key]
    if delta.is_empty():
        return false
    var local_index: int = (((z & 7) << 6) | ((y & 7) << 3) | (x & 7))
    return delta[local_index] != 0


static func is_base_solid(
    x: int, y: int, z: int,
    planet_size: int,
    planet_radius: float
) -> bool:
    if (
        x < 0 or x >= planet_size
        or y < 0 or y >= planet_size
        or z < 0 or z >= planet_size
    ):
        return false
    var minimum_radius_twice := planet_radius * (1.0 - MAX_DISPLACEMENT_RATIO) * 2.0
    var maximum_radius_twice := planet_radius * (1.0 + MAX_DISPLACEMENT_RATIO) * 2.0
    return _is_base_solid_in_bounds(
        x, y, z, planet_size, planet_radius,
        minimum_radius_twice * minimum_radius_twice,
        maximum_radius_twice * maximum_radius_twice,
        {}
    )


static func is_base_solid_cached(
    x: int, y: int, z: int,
    context: Dictionary
) -> bool:
    var planet_size: int = context["planet_size"]
    if (
        x < 0 or x >= planet_size
        or y < 0 or y >= planet_size
        or z < 0 or z >= planet_size
    ):
        return false
    return _is_base_solid_in_bounds(
        x, y, z,
        planet_size,
        float(context["planet_radius"]),
        float(context["minimum_radius_squared_twice"]),
        float(context["maximum_radius_squared_twice"]),
        context
    )


static func _is_base_solid_in_bounds(
    x: int, y: int, z: int,
    planet_size: int,
    planet_radius: float,
    minimum_radius_squared_twice: float,
    maximum_radius_squared_twice: float,
    context: Dictionary
) -> bool:
    var dx: int = x * 2 + 1 - planet_size
    var dy: int = y * 2 + 1 - planet_size
    var dz: int = z * 2 + 1 - planet_size
    var distance_squared_twice: int = dx * dx + dy * dy + dz * dz

    if distance_squared_twice <= minimum_radius_squared_twice:
        return true
    if distance_squared_twice > maximum_radius_squared_twice:
        return false

    var distance: float = sqrt(float(distance_squared_twice)) * 0.5
    var inverse_distance_twice := 1.0 / sqrt(float(distance_squared_twice))
    var direction_x := float(dx) * inverse_distance_twice
    var direction_y := float(dy) * inverse_distance_twice
    var direction_z := float(dz) * inverse_distance_twice
    var elevation: float
    if context.is_empty():
        elevation = surface_elevation(
            direction_x, direction_y, direction_z, planet_radius
        )
    else:
        elevation = surface_elevation(
            direction_x, direction_y, direction_z,
            planet_radius, context["noise_cache"]
        )
    return distance <= planet_radius + elevation


static func surface_elevation(
    direction_x: float, direction_y: float, direction_z: float,
    planet_radius: float,
    noise_cache: Dictionary = {}
) -> float:
    var length_squared := direction_x * direction_x + direction_y * direction_y + direction_z * direction_z
    if planet_radius <= 0.0 or length_squared <= 0.000001:
        return 0.0
    var inverse_length := 1.0 / sqrt(length_squared)
    var nx := direction_x * inverse_length
    var ny := direction_y * inverse_length
    var nz := direction_z * inverse_length

    var broad := _fbm3(SHAPE_SEED, nx * BROAD_DOMAIN, ny * BROAD_DOMAIN, nz * BROAD_DOMAIN, noise_cache)
    var medium := _fbm3(SHAPE_SEED + 1013, nx * MEDIUM_DOMAIN, ny * MEDIUM_DOMAIN, nz * MEDIUM_DOMAIN, noise_cache)
    var fine := _fbm3(SHAPE_SEED + 2027, nx * FINE_DOMAIN, ny * FINE_DOMAIN, nz * FINE_DOMAIN, noise_cache)
    var ridges := 1.0 - absf(medium)
    return planet_radius * (
        BROAD_AMPLITUDE * broad
        + MEDIUM_AMPLITUDE * medium
        + RIDGE_AMPLITUDE * (ridges - 0.45)
        + FINE_AMPLITUDE * fine
    )


static func surface_radius(direction: Vector3, planet_radius: float) -> float:
    return planet_radius + surface_elevation(
        direction.x, direction.y, direction.z, planet_radius
    )


static func maximum_surface_radius(planet_radius: float) -> float:
    return planet_radius * (1.0 + MAX_DISPLACEMENT_RATIO)


static func _fbm3(
    seed: int, x: float, y: float, z: float,
    noise_cache: Dictionary
) -> float:
    var first := _value_noise_3d(seed, x, y, z, noise_cache)
    var second := _value_noise_3d(
        seed + 7919,
        x * 2.0 + 17.0,
        y * 2.0 - 11.0,
        z * 2.0 + 5.0,
        noise_cache
    )
    return first * 0.6666666667 + second * 0.3333333333


static func _value_noise_3d(
    seed: int, x: float, y: float, z: float,
    noise_cache: Dictionary
) -> float:
    var ix := floori(x)
    var iy := floori(y)
    var iz := floori(z)
    var tx := _fade(x - float(ix))
    var ty := _fade(y - float(iy))
    var tz := _fade(z - float(iz))

    var c000: float
    var c100: float
    var c010: float
    var c110: float
    var c001: float
    var c101: float
    var c011: float
    var c111: float
    if noise_cache.is_empty():
        c000 = _lattice_value(seed, ix, iy, iz)
        c100 = _lattice_value(seed, ix + 1, iy, iz)
        c010 = _lattice_value(seed, ix, iy + 1, iz)
        c110 = _lattice_value(seed, ix + 1, iy + 1, iz)
        c001 = _lattice_value(seed, ix, iy, iz + 1)
        c101 = _lattice_value(seed, ix + 1, iy, iz + 1)
        c011 = _lattice_value(seed, ix, iy + 1, iz + 1)
        c111 = _lattice_value(seed, ix + 1, iy + 1, iz + 1)
    else:
        c000 = _cached_lattice_value(seed, ix, iy, iz, noise_cache)
        c100 = _cached_lattice_value(seed, ix + 1, iy, iz, noise_cache)
        c010 = _cached_lattice_value(seed, ix, iy + 1, iz, noise_cache)
        c110 = _cached_lattice_value(seed, ix + 1, iy + 1, iz, noise_cache)
        c001 = _cached_lattice_value(seed, ix, iy, iz + 1, noise_cache)
        c101 = _cached_lattice_value(seed, ix + 1, iy, iz + 1, noise_cache)
        c011 = _cached_lattice_value(seed, ix, iy + 1, iz + 1, noise_cache)
        c111 = _cached_lattice_value(seed, ix + 1, iy + 1, iz + 1, noise_cache)

    var x00 := lerpf(c000, c100, tx)
    var x10 := lerpf(c010, c110, tx)
    var x01 := lerpf(c001, c101, tx)
    var x11 := lerpf(c011, c111, tx)
    var y0 := lerpf(x00, x10, ty)
    var y1 := lerpf(x01, x11, ty)
    return lerpf(y0, y1, tz)


static func _cached_lattice_value(
    seed: int, x: int, y: int, z: int,
    noise_cache: Dictionary
) -> float:
    var key := Vector4i(seed, x, y, z)
    if noise_cache.has(key):
        noise_cache["__hits"] = int(noise_cache.get("__hits", 0)) + 1
        return float(noise_cache[key])

    var value: int = (
        x * 374761393
        + y * 668265263
        + z * 2147483647
        + seed * 1274126177
    ) & 0x7fffffff
    value = ((value ^ (value >> 13)) * 1274126177) & 0x7fffffff
    value = value ^ (value >> 16)
    var result := float(value) / 1073741823.5 - 1.0
    noise_cache["__misses"] = int(noise_cache.get("__misses", 0)) + 1
    noise_cache[key] = result
    return result


static func _lattice_value(seed: int, x: int, y: int, z: int) -> float:
    var value: int = (
        x * 374761393
        + y * 668265263
        + z * 2147483647
        + seed * 1274126177
    ) & 0x7fffffff
    value = ((value ^ (value >> 13)) * 1274126177) & 0x7fffffff
    value = value ^ (value >> 16)
    return float(value) / 1073741823.5 - 1.0


static func _fade(value: float) -> float:
    return value * value * value * (value * (value * 6.0 - 15.0) + 10.0)
