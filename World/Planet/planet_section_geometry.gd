extends RefCounted

# Создаёт визуальный меш и физическую коллизию одной секции.
# Вызывается только из главного потока: здесь создаются SceneTree-узлы.
static func create(
    chunk_root: Node3D,
    section_key: Vector3i,
    section_size: int,
    vertices: PackedVector3Array,
    normals: PackedVector3Array,
    terrain_material: StandardMaterial3D
) -> Dictionary:
    var section_root := Node3D.new()
    section_root.name = "Section_%d_%d_%d" % [
        section_key.x,
        section_key.y,
        section_key.z
    ]

    section_root.position = Vector3(
        section_key * section_size
    )

    chunk_root.add_child(section_root)

    # Визуальный меш.
    var mesh := ArrayMesh.new()

    var arrays: Array = []
    arrays.resize(Mesh.ARRAY_MAX)

    arrays[Mesh.ARRAY_VERTEX] = vertices
    arrays[Mesh.ARRAY_NORMAL] = normals

    mesh.add_surface_from_arrays(
        Mesh.PRIMITIVE_TRIANGLES,
        arrays
    )

    mesh.surface_set_material(0, terrain_material)

    var mesh_instance := MeshInstance3D.new()
    mesh_instance.name = "SectionMesh"
    mesh_instance.mesh = mesh

    section_root.add_child(mesh_instance)

    # Физическая коллизия.
    var collision_shape := ConcavePolygonShape3D.new()
    collision_shape.set_faces(vertices)

    var body := StaticBody3D.new()
    body.name = "SectionCollision"
    body.collision_layer = 1
    body.collision_mask = 1

    var shape_node := CollisionShape3D.new()
    shape_node.shape = collision_shape

    body.add_child(shape_node)
    section_root.add_child(body)

    return {
        "root": section_root,
        "mesh_instance": mesh_instance,
        "physics_body": body
    }

static func add_temporary_face(
    chunk_data: Dictionary,
    chunk_root: Node3D,
    chunk_key: Vector3i,
    section_key: Vector3i,
    cell: Vector3i,
    chunk_size: int,
    section_size: int,
    face_index: int,
    face_vertices: Array,
    face_normals: Array[Vector3],
    terrain_material: StandardMaterial3D
) -> void:
    var temporary_faces: Dictionary = chunk_data.get("temporary_faces", {})
    var face_data: Dictionary = temporary_faces.get(section_key, {})

    # Создаём временный узел секции, если его ещё нет.
    if face_data.is_empty():
        var section_root := Node3D.new()
        section_root.name = "TemporaryFaces"
        section_root.position = Vector3(section_key * section_size)
        chunk_root.add_child(section_root)

        var mesh_instance := MeshInstance3D.new()
        section_root.add_child(mesh_instance)

        face_data = {
            "root": section_root,
            "mesh_instance": mesh_instance,
            "vertices": PackedVector3Array(),
            "normals": PackedVector3Array()
        }

    var vertices: PackedVector3Array = face_data["vertices"]
    var normals: PackedVector3Array = face_data["normals"]

    # Координаты блока относительно секции.
    var section_origin := chunk_key * chunk_size + section_key * section_size
    var block_origin := Vector3(cell - section_origin)
    var face: Array = face_vertices[face_index]

    var a: Vector3 = block_origin + face[0]
    var b: Vector3 = block_origin + face[1]
    var c: Vector3 = block_origin + face[2]
    var d: Vector3 = block_origin + face[3]

    vertices.append_array([
        a, c, b,
        a, d, c
    ])

    for i in range(6):
        normals.append(face_normals[face_index])

    face_data["vertices"] = vertices
    face_data["normals"] = normals

    # Обновляем только маленький временный меш.
    var mesh := ArrayMesh.new()
    var arrays: Array = []
    arrays.resize(Mesh.ARRAY_MAX)
    arrays[Mesh.ARRAY_VERTEX] = vertices
    arrays[Mesh.ARRAY_NORMAL] = normals

    mesh.add_surface_from_arrays(
        Mesh.PRIMITIVE_TRIANGLES,
        arrays
    )
    mesh.surface_set_material(0, terrain_material)

    var mesh_instance: MeshInstance3D = face_data["mesh_instance"]
    mesh_instance.mesh = mesh

    temporary_faces[section_key] = face_data
    chunk_data["temporary_faces"] = temporary_faces


static func clear_temporary_section_faces(
    chunk_data: Dictionary,
    section_key: Vector3i
) -> void:
    var temporary_faces: Dictionary = chunk_data.get("temporary_faces", {})

    if not temporary_faces.has(section_key):
        return

    var face_data: Dictionary = temporary_faces[section_key]
    var root: Node3D = face_data["root"]

    if is_instance_valid(root):
        root.queue_free()

    temporary_faces.erase(section_key)
    chunk_data["temporary_faces"] = temporary_faces
