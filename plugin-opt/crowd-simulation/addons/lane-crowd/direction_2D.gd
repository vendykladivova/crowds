@tool
extends Node2D
class_name Direction2D

enum SimMode { FLUID, RVO, ORCA }

@export var mode: SimMode = SimMode.FLUID
@export var target_line: NodePath
@export var group_id: int = 0

@export_group("Spawning")
@export var start: Area2D = null
@export var repeat: bool = true
@export var repeat_times: int = 15

func _ready() -> void:
	_spawn_agents()

func _spawn_agents() -> void:
	var originals: Array = []
	print("--- START SPAWNOVANI PRO: ", name, " ---")
	if repeat and (start != null):
		originals = self.get_children()
		
		var x1: float = 0.0
		var x2: float = 0.0
		var y1: float = 0.0
		var y2: float = 0.0
		var found_shape: bool = false
		
		# Detekce rozměrů Start area
		for child in start.get_children():
			print(child)
			if child is CollisionShape2D and child.shape is RectangleShape2D:
				var center = child.global_position
				var extents = (child.shape.size / 2.0) * child.global_scale
				x1 = center.x - extents.x
				x2 = center.x + extents.x
				y1 = center.y - extents.y
				y2 = center.y + extents.y
				found_shape = true
				break
			
		if not found_shape:
			push_warning("Start Area2D without CollisionShape2D with RectangleShape2D.")
			return
		
		print("Klonovani")
		for node in originals:
			print("before", )
			if not (node is IndividualAgent2D):
				continue
			print(node)
			# Vytvoření klonů
			var number=0
			print(repeat_times)
			for i in range(1, repeat_times):
				var clone = node.duplicate()
				add_child(clone)
				
				var rand_pos = Vector2(randf_range(x1, x2), randf_range(y1, y2))
				clone.global_position = rand_pos
				clone.set_target(get_group_target(rand_pos))
				number += 1
			print("Konec spawn, celkem ",number)	

func get_group_target(agent_pos: Vector2, samples: int = 5) -> Vector2:
	var line = get_node_or_null(target_line) as Line2D
	if not line or line.get_point_count() < 2:
		return global_position

	var p1 = line.to_global(line.get_point_position(0))
	var p2 = line.to_global(line.get_point_position(line.get_point_count() - 1))
	var map_rid = get_world_2d().get_navigation_map()

	var best_point = Geometry2D.get_closest_point_to_segment(agent_pos, p1, p2)
	if NavigationServer2D.map_get_iteration_id(map_rid) == 0:
		return best_point

	var shortest_len = INF
	for i in range(samples + 1):
		var candidate = p1.lerp(p2, float(i) / samples)
		var path = NavigationServer2D.map_get_path(map_rid, agent_pos, candidate, true)
		var path_len = 0.0
		for j in range(path.size() - 1):
			path_len += path[j].distance_to(path[j + 1])
		if not path.is_empty() and path_len < shortest_len:
			shortest_len = path_len
			best_point = candidate

	return best_point
