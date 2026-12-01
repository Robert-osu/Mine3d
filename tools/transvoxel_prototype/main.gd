extends Node3D

# Matches Mine3d's planet_scale = 1000 configuration.
const PLANET_SCALE := 1000
const BLOCK_SIZE := 1.0
const CHUNK_SIZE := 32
const PLANET_SIZE := CHUNK_SIZE * PLANET_SCALE
const PLANET_RADIUS := 14.0 * PLANET_SCALE
const PLANET_CENTER := Vector3.ONE * (PLANET_SIZE * 0.5)

const PLANET_LONGITUDE_SEGMENTS := 512
const PLANET_LATITUDE_SEGMENTS := 256
const TERRAIN_DETAIL_AMPLITUDE := 1.8
const MOVE_SPEED := 18.0
const GROUND_ACCELERATION := 48.0
const AIR_ACCELERATION := 12.0
const GRAVITY := 24.0
const JUMP_SPEED := 10.5
const MOUSE_SENSITIVITY := 0.0025
const CAMERA_DISTANCE := 5.5

const EXTENSION_PATH := "res://addons/zylann.voxel/voxel.gdextension"

var _planet_noise := FastNoiseLite.new()
var _player: CharacterBody3D
var _camera_pivot: Node3D
var _camera: Camera3D
var _camera_pitch := 0.24


func _ready() -> void:
    _configure_input()
    _verify_voxel_tools()
    _print_world_configuration()
    _create_environment()
    _create_planet()
    _create_player()
    Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _verify_voxel_tools() -> void:
    var extension := load(EXTENSION_PATH)
    if extension == null:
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


func _print_world_configuration() -> void:
    var status_format := (
        "Large-world test | planet_scale=%d | size=%d | radius=%.1f "
        + "| circumference=%.1f | block_size=%.1f"
    )
    print(
        status_format % [
            PLANET_SCALE,
            PLANET_SIZE,
            PLANET_RADIUS,
            TAU * PLANET_RADIUS,
            BLOCK_SIZE
        ]
    )


func _create_environment() -> void:
    var world_environment := WorldEnvironment.new()
    var environment := Environment.new()
    environment.background_mode = Environment.BG_COLOR
    environment.background_color = Color(0.025, 0.04, 0.065)
    environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    environment.ambient_light_color = Color(0.62, 0.68, 0.78)
    environment.ambient_light_energy = 0.8
    environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    world_environment.environment = environment
    add_child(world_environment)

    var sun := DirectionalLight3D.new()
    sun.name = "SunLight"
    sun.rotation_degrees = Vector3(-48.0, -32.0, 0.0)
    sun.light_color = Color(1.0, 0.91, 0.78)
    sun.light_energy = 1.25
    sun.shadow_enabled = false
    add_child(sun)


func _create_planet() -> void:
    _planet_noise.seed = 141126
    _planet_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
    _planet_noise.frequency = 1.0

    var planet_body := StaticBody3D.new()
    planet_body.name = "Planet"
    planet_body.position = PLANET_CENTER
    add_child(planet_body)

    var planet_mesh := MeshInstance3D.new()
    planet_mesh.name = "DistantPlanetSurface"
    planet_mesh.mesh = _build_planet_mesh()

    var material := StandardMaterial3D.new()
    material.albedo_color = Color(0.56, 0.43, 0.29)
    material.roughness = 1.0
    material.cull_mode = BaseMaterial3D.CULL_DISABLED
    planet_mesh.material_override = material
    planet_body.add_child(planet_mesh)

    var collision := CollisionShape3D.new()
    collision.name = "PlanetCollision"
    var sphere := SphereShape3D.new()
    sphere.radius = PLANET_RADIUS
    collision.shape = sphere
    planet_body.add_child(collision)

    _create_mining_test_patch(planet_body)


func _create_mining_test_patch(planet_body: StaticBody3D) -> void:
    # Temporary 1 m block patch at the spawn point. Two adjacent cells are
    # intentionally absent so the player can inspect a small mined-out notch.
    var block_material := StandardMaterial3D.new()
    block_material.albedo_color = Color(0.48, 0.37, 0.25)
    block_material.roughness = 1.0

    var block_mesh := BoxMesh.new()
    block_mesh.size = Vector3.ONE

    var removed_cells := [Vector2i(0, -2), Vector2i(1, -2)]
    for z in range(-2, 3):
        for x in range(-2, 3):
            if Vector2i(x, z) in removed_cells:
                continue

            var block_body := StaticBody3D.new()
            block_body.name = "TestBlock_%d_%d" % [x, z]
            block_body.position = Vector3(
                float(x) * BLOCK_SIZE,
                PLANET_RADIUS + BLOCK_SIZE * 0.5,
                float(z) * BLOCK_SIZE
            )

            var block_visual := MeshInstance3D.new()
            block_visual.mesh = block_mesh
            block_visual.material_override = block_material
            block_body.add_child(block_visual)

            var block_collision := CollisionShape3D.new()
            var block_shape := BoxShape3D.new()
            block_shape.size = Vector3.ONE * BLOCK_SIZE
            block_collision.shape = block_shape
            block_body.add_child(block_collision)

            planet_body.add_child(block_body)

    print("Mining visual test: 2 adjacent 1x1x1 blocks are missing in front of spawn.")


func _build_planet_mesh() -> ArrayMesh:
    var vertices := PackedVector3Array()
    var normals := PackedVector3Array()
    var indices := PackedInt32Array()

    var row_size := PLANET_LONGITUDE_SEGMENTS + 1
    vertices.resize((PLANET_LATITUDE_SEGMENTS + 1) * row_size)
    normals.resize(vertices.size())

    for latitude in range(PLANET_LATITUDE_SEGMENTS + 1):
        var v := float(latitude) / float(PLANET_LATITUDE_SEGMENTS)
        var theta := PI * v
        var sin_theta := sin(theta)
        var cos_theta := cos(theta)

        for longitude in range(PLANET_LONGITUDE_SEGMENTS + 1):
            var u := float(longitude) / float(PLANET_LONGITUDE_SEGMENTS)
            var phi := TAU * u
            var direction := Vector3(
                sin_theta * cos(phi),
                cos_theta,
                sin_theta * sin(phi)
            ).normalized()

            # Low-frequency displacement is only for the distant backdrop.
            # Near-field Transvoxel terrain will be streamed separately.
            var detail := _planet_noise.get_noise_3d(
                direction.x * 5.0,
                direction.y * 5.0,
                direction.z * 5.0
            )
            var radius := PLANET_RADIUS + detail * TERRAIN_DETAIL_AMPLITUDE
            var index := latitude * row_size + longitude
            vertices[index] = direction * radius
            normals[index] = direction

    for latitude in range(PLANET_LATITUDE_SEGMENTS):
        for longitude in range(PLANET_LONGITUDE_SEGMENTS):
            var a := latitude * row_size + longitude
            var b := a + row_size
            indices.append(a)
            indices.append(b)
            indices.append(a + 1)
            indices.append(a + 1)
            indices.append(b)
            indices.append(b + 1)

    var arrays: Array = []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = vertices
    arrays[Mesh.ARRAY_NORMAL] = normals
    arrays[Mesh.ARRAY_INDEX] = indices

    var result := ArrayMesh.new()
    result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
    return result


func _create_player() -> void:
    _player = CharacterBody3D.new()
    _player.name = "Player"
    _player.position = PLANET_CENTER + Vector3(0.0, PLANET_RADIUS + 1.9, 0.0)
    _player.floor_max_angle = deg_to_rad(55.0)
    _player.floor_snap_length = 0.5
    add_child(_player)

    var capsule := CapsuleShape3D.new()
    capsule.radius = 0.35
    capsule.height = 1.8
    var collision := CollisionShape3D.new()
    collision.shape = capsule
    _player.add_child(collision)

    var visual := MeshInstance3D.new()
    var capsule_mesh := CapsuleMesh.new()
    capsule_mesh.radius = 0.35
    capsule_mesh.height = 1.8
    visual.mesh = capsule_mesh
    var player_material := StandardMaterial3D.new()
    player_material.albedo_color = Color(0.18, 0.68, 0.9)
    visual.material_override = player_material
    _player.add_child(visual)

    _camera_pivot = Node3D.new()
    _camera_pivot.name = "CameraPivot"
    _camera_pivot.position = Vector3(0.0, 1.0, 0.0)
    _player.add_child(_camera_pivot)

    _camera = Camera3D.new()
    _camera.name = "Camera3D"
    _camera.position = Vector3(0.0, 1.5, CAMERA_DISTANCE)
    _camera.far = 100000.0
    _camera.current = true
    _camera_pivot.add_child(_camera)
    # The camera sits above and behind the pivot, then looks down toward the player.
    # Positive X rotation points its -Z view vector downward in Godot.
    _camera.rotation.x = _camera_pitch

    var flashlight := SpotLight3D.new()
    flashlight.name = "Flashlight"
    flashlight.position = Vector3(0.0, -0.08, -0.12)
    flashlight.light_color = Color(1.0, 0.91, 0.76)
    flashlight.light_energy = 7.0
    flashlight.spot_range = 36.0
    flashlight.spot_angle = 38.0
    flashlight.spot_angle_attenuation = 1.2
    flashlight.shadow_enabled = false
    _camera.add_child(flashlight)


func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventMouseButton and event.pressed:
        Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

    if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
        Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

    if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F:
        var flashlight := _camera.get_node_or_null("Flashlight") as SpotLight3D
        if flashlight != null:
            flashlight.visible = not flashlight.visible
            print("Flashlight: %s" % ("ON" if flashlight.visible else "OFF"))

    if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
        if _player != null:
            var local_up := (_player.global_position - PLANET_CENTER).normalized()
            if local_up.length_squared() > 0.5:
                var yaw_rotation := Basis(local_up, -event.relative.x * MOUSE_SENSITIVITY)
                _player.global_basis = yaw_rotation * _player.global_basis
        _camera_pitch = clampf(
            _camera_pitch + event.relative.y * MOUSE_SENSITIVITY,
            deg_to_rad(-35.0),
            deg_to_rad(70.0)
        )
        _camera.rotation.x = _camera_pitch


func _physics_process(delta: float) -> void:
    if _player == null:
        return

    var up := (_player.global_position - PLANET_CENTER).normalized()
    if up.length_squared() < 0.5:
        up = Vector3.UP

    _player.up_direction = up
    _align_player_to_planet(up)

    var input_2d := Vector2(
        Input.get_action_strength("move_right") - Input.get_action_strength("move_left"),
        Input.get_action_strength("move_forward") - Input.get_action_strength("move_back")
    )
    if input_2d.length_squared() > 1.0:
        input_2d = input_2d.normalized()

    var camera_forward := -_camera.global_basis.z
    camera_forward = (camera_forward - up * camera_forward.dot(up)).normalized()
    var camera_right := _camera.global_basis.x
    camera_right = (camera_right - up * camera_right.dot(up)).normalized()
    var move_direction := camera_right * input_2d.x + camera_forward * input_2d.y
    if move_direction.length_squared() > 1.0:
        move_direction = move_direction.normalized()

    var radial_speed := _player.velocity.dot(up)
    var tangent_velocity := _player.velocity - up * radial_speed
    var acceleration := GROUND_ACCELERATION if _player.is_on_floor() else AIR_ACCELERATION
    var target_velocity := move_direction * MOVE_SPEED
    tangent_velocity = tangent_velocity.move_toward(target_velocity, acceleration * delta)

    if _player.is_on_floor() and Input.is_action_just_pressed("jump"):
        radial_speed = JUMP_SPEED

    radial_speed -= GRAVITY * delta
    _player.velocity = tangent_velocity + up * radial_speed
    _player.move_and_slide()


func _align_player_to_planet(up: Vector3) -> void:
    var forward := -_player.global_basis.z
    forward = (forward - up * forward.dot(up)).normalized()
    if forward.length_squared() < 0.001:
        forward = up.cross(Vector3.RIGHT).normalized()
    _player.global_basis = Basis.looking_at(forward, up).orthonormalized()


func _unhandled_key_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed and not event.echo:
        if event.keycode == KEY_F3:
            var status_format := (
                "Player position=%s | altitude=%.2f | velocity=%.2f | fps=%d"
            )
            print(
                status_format % [
                    _player.global_position,
                    _player.global_position.distance_to(PLANET_CENTER) - PLANET_RADIUS,
                    _player.velocity.length(),
                    Engine.get_frames_per_second()
                ]
            )


func _configure_input() -> void:
    _add_key_action("move_forward", KEY_W)
    _add_key_action("move_back", KEY_S)
    _add_key_action("move_left", KEY_A)
    _add_key_action("move_right", KEY_D)
    _add_key_action("jump", KEY_SPACE)


func _add_key_action(action_name: StringName, keycode: Key) -> void:
    if not InputMap.has_action(action_name):
        InputMap.add_action(action_name)
    var event := InputEventKey.new()
    event.physical_keycode = keycode
    InputMap.action_add_event(action_name, event)
