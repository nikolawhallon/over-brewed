extends Node2D


signal leave_requested

var match_id = null

enum State {
	VOID,
	STARTING,
	PLAYING,
	GAME_OVER
}

var state = State.VOID
var left_score = 0
var right_score = 0
var time_left = 180

# each match needs its own physics space so that physics bodies
# don't collide with physics bodies from other matches
var physics_space = RID()

func _enter_tree():
	if not multiplayer.is_server() or physics_space.is_valid():
		return

	physics_space = PhysicsServer2D.space_create()
	PhysicsServer2D.space_set_active(physics_space, true)
	get_tree().node_added.connect(_on_node_added)

func _exit_tree():
	if get_tree().node_added.is_connected(_on_node_added):
		get_tree().node_added.disconnect(_on_node_added)

	if physics_space.is_valid():
		PhysicsServer2D.free_rid(physics_space)
		physics_space = RID()

# all area and body nodes that are added to the arena need to be added to the arena's physics space
func _on_node_added(node):
	if not node is CollisionObject2D or not is_ancestor_of(node):
		return

	if node is Area2D:
		PhysicsServer2D.area_set_space(node.get_rid(), physics_space)
	else:
		PhysicsServer2D.body_set_space(node.get_rid(), physics_space)

# we have to manually move TileMapLayer collision bodies into the new physics space
func move_tile_map_bodies_to_physics_space():
	var space_state = get_world_2d().direct_space_state

	for tile_map in find_children("*", "TileMapLayer", true, false):
		var used_rect = tile_map.get_used_rect()
		if used_rect.size == Vector2i.ZERO:
			continue

		var tile_size = Vector2(tile_map.tile_set.tile_size)
		var shape = RectangleShape2D.new()
		shape.size = (Vector2(used_rect.size) + Vector2(2, 2)) * tile_size

		var query = PhysicsShapeQueryParameters2D.new()
		query.shape = shape
		query.transform = tile_map.global_transform * Transform2D(0.0, Rect2(used_rect).get_center() * tile_size)
		query.collide_with_areas = false
		query.collide_with_bodies = true

		var moved = {}
		for result in space_state.intersect_shape(query, 1024):
			if result["collider"] == tile_map and not moved.has(result["rid"]):
				moved[result["rid"]] = true
				PhysicsServer2D.body_set_space(result["rid"], physics_space)

func _ready():
	if not multiplayer.is_server():
		return

	# a hack to get the TileMapLayer in the new physics space
	get_tree().physics_frame.connect(move_tile_map_bodies_to_physics_space, CONNECT_ONE_SHOT)

	for peer in NodeUtils.get_first_ancestor_in_group_for_node(self, "App").get_peer_ids_for_match(match_id):
		if peer == 1:
			continue
		announce_update_time_left.rpc_id(peer, time_left)

	announce_update_time_left(time_left)

func _process(_delta: float) -> void:
	if state == State.STARTING:
		state = State.PLAYING
		if multiplayer.is_server():
			var skin_types = [1, 2, 3, 4]
			skin_types.shuffle()

			for peer in NodeUtils.get_first_ancestor_in_group_for_node(self, "App").get_peer_ids_for_match(match_id):
				if DisplayServer.get_name() == "headless" and peer == 1:
					continue
				var num_baristas = len(NodeUtils.get_nodes_in_group_for_node(self, "Barista"))
				var skin_type = skin_types[num_baristas % len(skin_types)]
				print(skin_type)

				if num_baristas % 2 == 0:
					var barista = load("res://scenes/barista.tscn").instantiate()
					barista.init(peer, "left", $LeftCafe.position + Vector2(0, - num_baristas / 2 * 16), skin_type)
					$Replicated.add_child(barista, true)
				else:
					var barista = load("res://scenes/barista.tscn").instantiate()
					barista.init(peer, "right", $RightCafe.position + Vector2(0, - num_baristas / 2 * 16), skin_type)
					$Replicated.add_child(barista, true)

	if Input.is_action_just_pressed("leave") and state == State.GAME_OVER:
		print(state)
		$CanvasLayer/LobbyButtonContainer/LobbyButton.pressed.emit()

	if not multiplayer.is_server():
		return

@rpc("authority", "reliable")
func announce_start_game(_random_seed, _peers):
	state = State.STARTING

@rpc("authority", "reliable")
func announce_update_left_score(new_score: int) -> void:
	left_score = new_score
	$CanvasLayer/LeftContainer/LeftScore.text = "LEFT: %d" % left_score
	$CanvasLayer/TotalContainer/TotalScore.text = "TOTAL: %d" % (left_score + right_score)

@rpc("authority", "reliable")
func announce_update_right_score(new_score: int) -> void:
	right_score = new_score
	$CanvasLayer/RightContainer/RightScore.text = "RIGHT: %d" % right_score
	$CanvasLayer/TotalContainer/TotalScore.text = "TOTAL: %d" % (left_score + right_score)

@rpc("authority", "reliable")
func announce_update_time_left(new_time_left: int) -> void:
	time_left = new_time_left
	$CanvasLayer/TimeLeftContainer/TimeLeftLabel.text = "%d" % time_left
	if time_left == 0:
		state = State.GAME_OVER
		$CanvasLayer/LobbyButtonContainer.visible = true
		$CanvasLayer/LobbyButtonContainer/LobbyButton.grab_focus()

func _on_customer_timer_timeout() -> void:
	if not multiplayer.is_server():
		return

	if state == State.GAME_OVER:
		return

	var customer = load("res://scenes/customer.tscn").instantiate()
	var desire = "coffee"
	var spawn_area = $LeftCustomerSpawnArea
	var target_area = $RightCustomerSpawnArea
	if randf() > 0.5:
		desire = "wine"
	if randf() > 0.5:
		spawn_area = $RightCustomerSpawnArea
		target_area = $LeftCustomerSpawnArea
	var initial_global_position = spawn_area.get_random_position()
	var target = target_area.get_random_position()
	customer.init(initial_global_position, spawn_area.get_path(), target, desire)
	$Replicated.add_child(customer, true)

func _on_left_cafe_customer_left(served) -> void:
	if not multiplayer.is_server():
		return

	if not served:
		return

	var new_score = left_score
	
	if served == "coffee":
		new_score = left_score + 2
	elif served == "wine":
		new_score = left_score + 3
	for peer in NodeUtils.get_first_ancestor_in_group_for_node(self, "App").get_peer_ids_for_match(match_id):
		if peer == 1:
			continue
		announce_update_left_score.rpc_id(peer, new_score)

	announce_update_left_score(new_score)

func _on_right_cafe_customer_left(served) -> void:
	if not multiplayer.is_server():
		return

	if not served:
		return

	var new_score = right_score
	
	if served == "coffee":
		new_score = right_score + 2
	elif served == "wine":
		new_score = right_score + 3
	for peer in NodeUtils.get_first_ancestor_in_group_for_node(self, "App").get_peer_ids_for_match(match_id):
		if peer == 1:
			continue
		announce_update_right_score.rpc_id(peer, new_score)

	announce_update_right_score(new_score)

func _on_power_up_timer_timeout() -> void:
	if not multiplayer.is_server():
		return

	if state == State.GAME_OVER:
		return

	var power_ups = NodeUtils.get_nodes_in_group_for_node(self, "PowerUp")
	
	if len(power_ups) > 0:
		return

	var spawn_area = $LeftMailmanSpawnArea
	var target_area = $RightMailmanSpawnArea
	if randf() > 0.5:
		spawn_area = $RightMailmanSpawnArea
		target_area = $LeftMailmanSpawnArea
	var initial_global_position = spawn_area.get_random_position()
	var target = target_area.get_random_position()

	var mailman = load("res://scenes/mailman.tscn").instantiate()
	mailman.init(initial_global_position, spawn_area.get_path(), target)
	$Replicated.add_child(mailman, true)

func _on_game_timer_timeout() -> void:
	if not multiplayer.is_server():
		return

	if time_left == 0:
		return

	var new_time_left = time_left - 1
	for peer in NodeUtils.get_first_ancestor_in_group_for_node(self, "App").get_peer_ids_for_match(match_id):
		if peer == 1:
			continue
		announce_update_time_left.rpc_id(peer, new_time_left)

	announce_update_time_left(new_time_left)

func _on_lobby_button_pressed() -> void:
	emit_signal("leave_requested")
