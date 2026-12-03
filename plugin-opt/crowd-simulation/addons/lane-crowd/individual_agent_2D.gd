extends CharacterBody2D
class_name IndividualAgent2D

enum SimMode { FLUID, RVO, ORCA }

@export var speed: float = 60.0
@export var radius: float = 20.0
@export var group_id: int = 0

@export_group("FLUID")
@export var chiral_mode: bool = true
@export_range(0.0, 10.0) var chiral_bias_factor: float = 2
@export var detection_radius_multiplier: float = 5.0
# Síla laterálního driftu musí být výrazná, aby pruhy spolehlivě vznikly
@export_range(0.0, 10.0) var lateral_drift_strength: float = 10
@export var repulsion_same_group: float = 0.8
@export var repulsion_different_group: float = 1.6

@export_group("RVO + ORCA")
@export var max_speed_multiplier: float = 1.5
@export var time_horizon_agents: float = 1.0
@export var neighbor_distance_multiplier: float = 5.0
@export var max_neighbors: int = 10
@export var path_desired_distance: float = 60.0

var nav_agent: NavigationAgent2D
var target_position: Vector2
var mode: SimMode = SimMode.FLUID

var nearby_agents: Array[IndividualAgent2D] = []

# ToDo ORCA nefunguje
# ToDo jina optimalizace nez jen kontrola okolnich agentu u Fluid
# ToDo Deadlock implementace

func _setup_neighbor_sensor() -> void:
	var sensor = Area2D.new()
	sensor.name = "NeighborSensor"
	sensor.monitorable = false
	sensor.collision_layer = 0
	sensor.collision_mask = collision_layer

	var shape = CollisionShape2D.new()
	var circle = CircleShape2D.new()
	circle.radius = radius * detection_radius_multiplier
	shape.shape = circle

	sensor.add_child(shape)
	add_child(sensor)
	sensor.body_entered.connect(_on_neighbor_entered)
	sensor.body_exited.connect(_on_neighbor_exited)

func _on_neighbor_entered(body: Node2D) -> void:
	if body != self and body is IndividualAgent2D and not nearby_agents.has(body):
		nearby_agents.append(body)

func _on_neighbor_exited(body: Node2D) -> void:
	if body is IndividualAgent2D:
		nearby_agents.erase(body)

func _ready() -> void:
	add_to_group("sim_agents")

	for child in get_children():
		if child is NavigationAgent2D:
			child.avoidance_enabled = false
			remove_child(child)
			child.queue_free()
		elif child.name == "NeighborSensor":
			remove_child(child)
			child.queue_free()

	var parent = get_parent()
	if parent != null and parent.has_method("get_group_target"):
		group_id = parent.group_id
		mode = parent.mode

	# Inicializace RVO/ORCA NavigationAgent2D
	nav_agent = NavigationAgent2D.new()
	nav_agent.avoidance_enabled = (mode != SimMode.FLUID)
	nav_agent.radius = radius
	nav_agent.max_speed = speed * max_speed_multiplier
	nav_agent.time_horizon_agents = time_horizon_agents
	nav_agent.neighbor_distance = radius * neighbor_distance_multiplier
	nav_agent.max_neighbors = max_neighbors
	nav_agent.path_desired_distance = path_desired_distance
	nav_agent.velocity_computed.connect(_on_safe_velocity_computed)
	add_child(nav_agent)
	
	if is_inside_tree() and get_world_2d():
		nav_agent.set_navigation_map(get_world_2d().get_navigation_map())
	
	if parent != null and parent.has_method("get_group_target"):
		set_target(parent.get_group_target(global_position))

	if mode == SimMode.FLUID:
		_setup_neighbor_sensor()

func set_target(new_target: Vector2) -> void:
	target_position = new_target
	if nav_agent:
		nav_agent.target_position = new_target

# debug
#var debug_pref_vel: Vector2 = Vector2.ZERO
#var debug_safe_vel: Vector2 = Vector2.ZERO
#
#func _draw() -> void:
#	draw_line(Vector2.ZERO, to_local(target_position), Color.CYAN, 1.0)
#	draw_line(Vector2.ZERO, debug_pref_vel, Color.GREEN, 6.0)
#	draw_line(Vector2.ZERO, debug_safe_vel, Color.RED, 2.0)

func _physics_process(delta: float) -> void:
	if global_position.distance_to(target_position) < 10.0:
		nav_agent.set_velocity(Vector2.ZERO)
		return

	var direction: Vector2
	var map_rid = nav_agent.get_navigation_map()
	if NavigationServer2D.map_get_iteration_id(map_rid) == 0:
		return
	var closest_point = NavigationServer2D.map_get_closest_point(map_rid, global_position)

	if global_position.distance_to(closest_point) > 10.0 or nav_agent.is_navigation_finished():
		direction = global_position.direction_to(target_position)
	else:
		var next_path_pos = nav_agent.get_next_path_position()
		direction = global_position.direction_to(next_path_pos)

	var preferred_velocity = direction * speed
	
	# debug
	#debug_pref_vel = preferred_velocity
	#queue_redraw()

	if mode == SimMode.FLUID:
		var final_velocity = calculate_kinetic_velocity(preferred_velocity, direction)
		velocity = final_velocity
		move_and_slide()
	elif mode == SimMode.ORCA:
		nav_agent.set_velocity(preferred_velocity)
	elif mode == SimMode.RVO:
		nav_agent.set_velocity(preferred_velocity)

# Mikroskopický operátor G_x(x) podle Bacik et al.
func G_x(x: float, sigma: float) -> float:
	var norm_x = x / sigma
	var base = -norm_x * exp(-pow(norm_x, 2.0) / 2.0)
	return base

func calculate_kinetic_velocity(preferred_velocity: Vector2, forward_direction: Vector2) -> Vector2:
	# Laterální jednotkový vektor (kolmice na směr chůze)
	var lateral_unit = Vector2(-forward_direction.y, forward_direction.x).normalized()
	var sigma = radius * 0.9
	
	var repulsion_force = Vector2.ZERO
	var lateral_drift_force = Vector2.ZERO
	
	for other_agent in nearby_agents:
		if not is_instance_valid(other_agent) or other_agent == self:
			continue
			
		var to_other = other_agent.global_position - global_position
		var distance = to_other.length()
		var min_dist = radius + other_agent.radius
		
		#ponechano rozdeleni stejna / ostatni skupina
		if other_agent.group_id == self.group_id:
			if distance > 0.01 and distance < min_dist:
				var overlap = (min_dist - distance) / min_dist
				var push_away = -to_other / distance
				repulsion_force += push_away * overlap * (speed * repulsion_same_group)
			continue

		#promena pro vzdalenost nebo navazat na hustotu Bacik a nebo fixne dle Wang
		if distance > 0.01 and distance < (min_dist * 2.0):
			
			var is_ahead = to_other.dot(forward_direction) > -radius * 0.5
			
			if is_ahead:
				if distance < min_dist:
					var overlap = (min_dist - distance) / min_dist
					var push_away = -to_other / distance
					repulsion_force += push_away * overlap * (speed * repulsion_different_group)
				
				var lateral_offset = to_other.dot(lateral_unit)
				var gx = G_x(lateral_offset, sigma)
				
				lateral_drift_force += lateral_unit * gx * (speed * lateral_drift_strength)

	if repulsion_force.length() > speed * 1.2:
		repulsion_force = repulsion_force.normalized() * (speed * 1.2)

	# Výsledná rychlost kombinuje dopředný tah, separaci a boční drift
	var right_bias = Vector2.ZERO
	if chiral_mode:
		right_bias = lateral_unit * (speed * 0.2)

	var desired_velocity = preferred_velocity + right_bias + repulsion_force + lateral_drift_force
	
	# Zastropovano na 2nasobku bezne rychlosti chuze
	var max_allowed_speed = speed * 2
	if desired_velocity.length() > max_allowed_speed:
		desired_velocity = desired_velocity.normalized() * max_allowed_speed
		
	return desired_velocity

func _on_safe_velocity_computed(safe_velocity: Vector2) -> void:
	# debug
	#debug_safe_vel = safe_velocity
	if mode == SimMode.ORCA or mode == SimMode.RVO:
		velocity = safe_velocity
		move_and_slide()
