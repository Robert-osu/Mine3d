
extends RefCounted
class_name NodeDefinitions


const DEFINITIONS := {
    "Start": {
        "title": "Start",
        "category": "Flow",
        "inputs": [],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": []
    },

    "Process": {
        "title": "Process",
        "category": "Flow",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": [
            {
                "name": "Operation",
                "type": "enum",
                "options": ["Add", "Subtract", "Multiply", "Divide"],
                "default": 0
            },
            {
                "name": "Value",
                "type": "float",
                "default": 1.0
            }
        ]
    },

    "Condition": {
        "title": "Condition",
        "category": "Flow",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "True", "type": "exec"},
            {"name": "False", "type": "exec"}
        ],
        "properties": [
            {
                "name": "Expression",
                "type": "string",
                "default": "Value > 0"
            }
        ]
    },

    "End": {
        "title": "End",
        "category": "Flow",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [],
        "properties": []
    },

    "MoveForward": {
        "title": "Move Forward",
        "category": "Robot",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": [
            {
                "name": "Distance",
                "type": "float",
                "default": 1.0
            }
        ]
    },

    "MoveBackward": {
        "title": "Move Backward",
        "category": "Robot",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": [
            {
                "name": "Distance",
                "type": "float",
                "default": 1.0
            }
        ]
    },

    "TurnLeft": {
        "title": "Turn Left",
        "category": "Robot",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": [
            {
                "name": "Angle",
                "type": "float",
                "default": 90.0
            }
        ]
    },

    "TurnRight": {
        "title": "Turn Right",
        "category": "Robot",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": [
            {
                "name": "Angle",
                "type": "float",
                "default": 90.0
            }
        ]
    },

    "Jump": {
        "title": "Jump",
        "category": "Robot",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": []
    },

    "Mine": {
        "title": "Mine",
        "category": "Robot",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": []
    },

    "Wait": {
        "title": "Wait",
        "category": "Robot",
        "inputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "outputs": [
            {"name": "Exec", "type": "exec"}
        ],
        "properties": [
            {
                "name": "Duration",
                "type": "float",
                "default": 1.0
            }
        ]
    }
}


static func get_definition(node_name: String) -> Dictionary:
    if not DEFINITIONS.has(node_name):
        return {}

    return DEFINITIONS[node_name].duplicate(true)


static func get_node_names() -> Array:
    return DEFINITIONS.keys()
