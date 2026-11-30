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
