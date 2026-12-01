extends RefCounted
class_name PlanetShapeExperiment

# Isolated deterministic shape experiment.
# This is deliberately NOT wired into Planet.is_solid() or production terrain.
# Coordinates are sampled in normalized planet-direction space so feature
# wavelengths and elevation amplitudes scale with the planet radius.

const SHAPE_SEED := 73421
const BROAD_DOMAIN := 2.8
const MEDIUM_DOMAIN := 14.0
const FINE_DOMAIN := 48.0

const BROAD_AMPLITUDE := 0.08
const MEDIUM_AMPLITUDE := 0.025
const RIDGE_AMPLITUDE := 0.025
const FINE_AMPLITUDE := 0.008


static func create_noise_fields(seed: int = SHAPE_SEED) -> Dictionary:
	return {
		"broad": _make_noise(seed),
		"medium": _make_noise(seed + 1013),
		"fine": _make_noise(seed + 2027)
	}


static func _make_noise(seed: int) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 1.0
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 2
	noise.fractal_lacunarity = 2.0
	noise.fractal_gain = 0.5
	return noise


static func surface_elevation(direction: Vector3, planet_radius: float, noise_fields: Dictionary) -> float:
	if planet_radius <= 0.0 or direction.length_squared() <= 0.000001:
		return 0.0

	var normal := direction.normalized()
	var broad_noise: FastNoiseLite = noise_fields["broad"]
	var medium_noise: FastNoiseLite = noise_fields["medium"]
	var fine_noise: FastNoiseLite = noise_fields["fine"]

	var broad := broad_noise.get_noise_3d(
		normal.x * BROAD_DOMAIN,
		normal.y * BROAD_DOMAIN,
		normal.z * BROAD_DOMAIN
	)
	var medium := medium_noise.get_noise_3d(
		normal.x * MEDIUM_DOMAIN,
		normal.y * MEDIUM_DOMAIN,
		normal.z * MEDIUM_DOMAIN
	)
	var fine := fine_noise.get_noise_3d(
		normal.x * FINE_DOMAIN,
		normal.y * FINE_DOMAIN,
		normal.z * FINE_DOMAIN
	)

	# The absolute-value ridge term creates narrow crests and adjacent valleys
	# without relying on high-frequency displacement alone.
	var ridges := 1.0 - absf(medium)
	return planet_radius * (
		BROAD_AMPLITUDE * broad
		+ MEDIUM_AMPLITUDE * medium
		+ RIDGE_AMPLITUDE * (ridges - 0.45)
		+ FINE_AMPLITUDE * fine
	)


static func is_solid(
		cell: Vector3i,
		planet_size: int,
		planet_radius: float,
		noise_fields: Dictionary
) -> bool:
	if cell.x < 0 or cell.y < 0 or cell.z < 0:
		return false
	if cell.x >= planet_size or cell.y >= planet_size or cell.z >= planet_size:
		return false

	var center := Vector3.ONE * (float(planet_size) * 0.5)
	var from_center := Vector3(cell) + Vector3.ONE * 0.5 - center
	var distance := from_center.length()
	if distance <= 0.000001:
		return true

	var deformed_radius := planet_radius + surface_elevation(
		from_center / distance,
		planet_radius,
		noise_fields
	)
	return distance <= deformed_radius
