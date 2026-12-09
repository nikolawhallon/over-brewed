extends Node

const MAX_TEAMS = 2
const MAX_MATCHES = 5

var rng = RandomNumberGenerator.new()

var waiting_2p_peer_ids = []
var waiting_4p_peer_ids = []
var matches = {}
var pending_queue_mode = ""

enum State {
	DEFAULT,
	HOST_PRESSED,
	CONNECT_PRESSED,
	WAITING,
	PLAYING
}

var state = State.DEFAULT
var quick_text_input = null

func get_arena_for_peer(peer_id):
	for match_id in matches:
		for peer in matches[match_id]["peers"]:
			if peer["peer_id"] == peer_id:
				return get_arena_by_match_id(match_id)
	return null

func get_arena_by_match_id(match_id):
	for arena in $Matches.get_children():
		if arena.match_id == match_id:
			return arena
	return null

func get_peer_ids_for_match(match_id):
	var peer_ids = []
	if !matches.has(match_id):
		return peer_ids

	for peer in matches[match_id]["peers"]:
		peer_ids.append(peer["peer_id"])

	return peer_ids

func reset_multiplayer_peer():
	if multiplayer.multiplayer_peer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()

func _ready():
	rng.randomize()

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	print(DisplayServer.get_name())

	if DisplayServer.get_name() == "headless":
		var port = 8000
		for arg in OS.get_cmdline_args():
			if arg.begins_with("--port="):
				port = int(arg.split("=")[1])

		if host_game(port):
			state = State.WAITING

	$LobbyUI/MarginContainer/VBoxContainer/OnePlayer.grab_focus()

func _process(_delta: float) -> void:
	if DisplayServer.get_name() == "headless":
		return

	# TODO: consider, the buttons are enabled/disabled depending on the state, so this is redundant
	# we could just rely on whether or not the buttons are enabled/disabled
	if state != State.DEFAULT and state != State.PLAYING and Input.is_action_just_pressed("cancel"):
		$LobbyUI/MarginContainer/VBoxContainer/Cancel.pressed.emit()

	if state == State.DEFAULT and Input.is_action_just_pressed("one_player"):
		$LobbyUI/MarginContainer/VBoxContainer/OnePlayer.pressed.emit()

	if state == State.DEFAULT and Input.is_action_just_pressed("two_player"):
		$LobbyUI/MarginContainer/VBoxContainer/TwoPlayer.pressed.emit()

	if state == State.DEFAULT and Input.is_action_just_pressed("four_player"):
		$LobbyUI/MarginContainer/VBoxContainer/FourPlayer.pressed.emit()

	# TODO: restore ability to HOST 2P/4P and CONNECT - this will probably involve menus

	if state != State.DEFAULT:
		$LobbyUI/MarginContainer/VBoxContainer/OnePlayer.disabled = true
		$LobbyUI/MarginContainer/VBoxContainer/TwoPlayer.disabled = true
		$LobbyUI/MarginContainer/VBoxContainer/FourPlayer.disabled = true
		
		$LobbyUI/MarginContainer/VBoxContainer/Cancel.visible = true
		$LobbyUI/MarginContainer/VBoxContainer/Cancel.disabled = false
	else:
		$LobbyUI/MarginContainer/VBoxContainer/OnePlayer.disabled = false
		$LobbyUI/MarginContainer/VBoxContainer/TwoPlayer.disabled = false
		$LobbyUI/MarginContainer/VBoxContainer/FourPlayer.disabled = false
		
		$LobbyUI/MarginContainer/VBoxContainer/Cancel.visible = false
		$LobbyUI/MarginContainer/VBoxContainer/Cancel.disabled = true

func _on_peer_connected(peer_id: int) -> void:
	print("Peer connected: ", peer_id)

func _on_peer_disconnected(peer_id: int) -> void:
	print("Peer disconnected with peer id: ", peer_id)

	if not multiplayer.is_server():
		return

	waiting_2p_peer_ids.erase(peer_id)
	waiting_4p_peer_ids.erase(peer_id)

	var arena = get_arena_for_peer(peer_id)
	if arena:
		leave_match_for_peer(arena.match_id)

@rpc("any_peer", "reliable")
func request_join_queue(mode: String):
	if not multiplayer.is_server():
		return

	var peer_id = multiplayer.get_remote_sender_id()

	if mode == "2p":
		if not waiting_2p_peer_ids.has(peer_id):
			waiting_2p_peer_ids.append(peer_id)
	elif mode == "4p":
		if not waiting_4p_peer_ids.has(peer_id):
			waiting_4p_peer_ids.append(peer_id)

	try_match_making()

func _on_connected_to_server() -> void:
	print("Connected to server")

	# Join queue if we have a pending mode
	if pending_queue_mode != "":
		request_join_queue.rpc_id(1, pending_queue_mode)
		pending_queue_mode = ""

func _on_connection_failed() -> void:
	print("Connection failed")
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO CONNECT"
	elif multiplayer.multiplayer_peer is WebSocketMultiplayerPeer:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO QUEUE"
	else:
		print("ERROR - this code path should be impossible")

	reset_multiplayer_peer()
	state = State.DEFAULT

func _on_server_disconnected() -> void:
	print("Server disconnected")

	for arena in $Matches.get_children():
		arena.queue_free()

	$LobbyUI.visible = true
	reset_multiplayer_peer()
	state = State.DEFAULT
	$LobbyUI/MarginContainer/VBoxContainer/OnePlayer.grab_focus()

func _on_host_2p_text_submitted(text):
	if host_game(int(text), "2p"):
		if quick_text_input != null:
			quick_text_input.queue_free()
		state = State.WAITING
		$LobbyUI/InfoMarginContainer/Label.text = "WAITING FOR OPPONENT"
	else:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO HOST"

func _on_host_4p_text_submitted(text):
	if host_game(int(text), "4p"):
		if quick_text_input != null:
			quick_text_input.queue_free()
		state = State.WAITING
		$LobbyUI/InfoMarginContainer/Label.text = "WAITING FOR OPPONENT"
	else:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO HOST"

func _on_connect_text_submitted(text):
	if len(text.split(":")) != 2:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO CONNECT"
		return

	if connect_game(text.split(":")[0], int(text.split(":")[1])):
		if quick_text_input != null:
			quick_text_input.queue_free()
		state = State.WAITING
		$LobbyUI/InfoMarginContainer/Label.text = "WAITING FOR OPPONENT"
	else:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO CONNECT"

func host_game(port, mode: String = ""):
	var peer = null
	var result = null

	if DisplayServer.get_name() == "headless":
		peer = WebSocketMultiplayerPeer.new()
		result = peer.create_server(port)
	else:
		peer = ENetMultiplayerPeer.new()
		result = peer.create_server(port, MAX_TEAMS)

	if result != OK:
		print("Failed to host: ", result)
		reset_multiplayer_peer()
		return false

	multiplayer.multiplayer_peer = peer
	print("Hosting on port: ", port)

	if DisplayServer.get_name() != "headless":
		if mode == "2p":
			waiting_2p_peer_ids.append(1)
		elif mode == "4p":
			waiting_4p_peer_ids.append(1)
		else:
			reset_multiplayer_peer()
			return false
		try_match_making()

	return true

func connect_game(ip, port):
	var peer = ENetMultiplayerPeer.new()
	var result = peer.create_client(ip, port)
	if result != OK:
		print("Failed to connect: ", result)
		return false

	multiplayer.multiplayer_peer = peer
	print("Connected to: ", ip, ":", port)

	return true

func queue_game(mode: String):
	if mode != "2p" and mode != "4p":
		return false

	var peer = WebSocketMultiplayerPeer.new()

	var server_url = "wss://overbrewed.vacuumbrewstudios.com"
	if OS.is_debug_build():
		server_url = "wss://overbrewed.staging.vacuumbrewstudios.com"

	var result = peer.create_client(server_url)
	if result != OK:
		print("Failed to connect: ", result)
		return false

	multiplayer.multiplayer_peer = peer
	print("Connected to: ", server_url)

	# Store mode to join queue after connection is established
	pending_queue_mode = mode

	return true

func try_match_making():
	assert(multiplayer.is_server())

	# Try 2P matches
	while waiting_2p_peer_ids.size() >= 2:
		var peers = []
		for i in 2:
			peers.append({
				"peer_id": waiting_2p_peer_ids.pop_front(),
				"ready": false,
			})

		var match_id = rng.randi()
		# ensure no match_id collisions
		while matches.has(match_id):
			match_id = rng.randi()
		var random_seed = rng.randi()

		matches[match_id] = {
			"state": "pending",
			"peers": peers,
			"seed": random_seed,
		}

		var peer_ids = []
		for peer in peers:
			if not peer_ids.has(peer["peer_id"]):
				peer_ids.append(peer["peer_id"])

		for id in peer_ids:
			if id == 1:
				continue
			announce_boot_arena.rpc_id(id, match_id)

		announce_boot_arena(match_id)

	# Try 4P matches
	while waiting_4p_peer_ids.size() >= 4:
		var peers = []
		for i in 4:
			peers.append({
				"peer_id": waiting_4p_peer_ids.pop_front(),
				"ready": false,
			})

		var match_id = rng.randi()
		# ensure no match_id collisions
		while matches.has(match_id):
			match_id = rng.randi()
		var random_seed = rng.randi()

		matches[match_id] = {
			"state": "pending",
			"peers": peers,
			"seed": random_seed,
		}

		var peer_ids = []
		for peer in peers:
			if not peer_ids.has(peer["peer_id"]):
				peer_ids.append(peer["peer_id"])

		for id in peer_ids:
			if id == 1:
				continue
			announce_boot_arena.rpc_id(id, match_id)

		announce_boot_arena(match_id)

@rpc("authority", "reliable")
func announce_boot_arena(match_id):
	$LobbyUI/InfoMarginContainer/Label.text = ""
	$LobbyUI.visible = false

	if DisplayServer.get_name() != "headless":
		state = State.PLAYING

	var arena = load("res://scenes/arena.tscn").instantiate()
	arena.match_id = match_id
	# NOTE: this is key - consistent Arena naming will allow me
	# to use node paths to sync across the network
	arena.name = "Arena_%d" % match_id
	$Matches.add_child(arena, true)
	arena.leave_requested.connect(_on_arena_leave_requested.bind(arena))

	if multiplayer.is_server():
		mark_match_ready_for_peer(multiplayer.get_unique_id(), match_id)
	else:
		request_mark_match_ready.rpc_id(1, match_id)

@rpc("any_peer", "reliable")
func request_mark_match_ready(match_id):
	if not multiplayer.is_server():
		return

	var peer_id = multiplayer.get_remote_sender_id()
	if not get_peer_ids_for_match(match_id).has(peer_id):
		return

	mark_match_ready_for_peer(peer_id, match_id)

func mark_match_ready_for_peer(peer_id, match_id):
	assert(multiplayer.is_server())
	if not matches.has(match_id):
		print("WARN - matches does not have this match_id: ", match_id)
		return

	if matches[match_id]["state"] != "pending":
		return

	var peers = matches[match_id]["peers"]

	for peer in peers:
		if peer["peer_id"] == peer_id:
			peer["ready"] = true
			break

	for peer in peers:
		if not peer["ready"]:
			return

	var random_seed = matches[match_id]["seed"]
	matches[match_id]["state"] = "playing"

	var arena = get_arena_by_match_id(match_id)

	var peer_ids = []
	for peer in peers:
		if not peer_ids.has(peer["peer_id"]):
			peer_ids.append(peer["peer_id"])

	for id in peer_ids:
		if id == 1:
			continue
		arena.announce_start_game.rpc_id(id, random_seed, peers)

	arena.announce_start_game(random_seed, peers)

func _on_arena_leave_requested(arena):
	if multiplayer.is_server():
		leave_match_for_peer(arena.match_id)
	else:
		request_leave_match.rpc_id(1, arena.match_id)

@rpc("any_peer", "reliable")
func request_leave_match(match_id):
	if not multiplayer.is_server():
		return

	if not get_peer_ids_for_match(match_id).has(multiplayer.get_remote_sender_id()):
		return

	leave_match_for_peer(match_id)

func leave_match_for_peer(match_id):
	assert(multiplayer.is_server())
	var arena = get_arena_by_match_id(match_id)
	if arena == null:
		print("ERROR - arena does not exist for match_id: ", match_id)
		return

	var peer_ids = get_peer_ids_for_match(match_id)

	for id in peer_ids:
		if id == 1 or not multiplayer.get_peers().has(id):
			continue
		announce_leave_match.rpc_id(id, match_id)

	announce_leave_match(match_id)

@rpc("authority", "reliable")
func announce_leave_match(match_id):
	$LobbyUI.visible = true

	var arena = get_arena_by_match_id(match_id)
	if arena == null:
		print("ERROR - arena does not exist for match_id: ", match_id)
		return

	print("Freeing arena for peer id: ", multiplayer.get_unique_id())
	matches.erase(match_id)
	arena.queue_free()

	if DisplayServer.get_name() == "headless":
		return

	reset_multiplayer_peer()
	state = State.DEFAULT
	$LobbyUI/MarginContainer/VBoxContainer/OnePlayer.grab_focus()

func _on_one_player_pressed() -> void:
	if state != State.DEFAULT:
		return

	state = State.PLAYING

	var peers = [
		{"peer_id": 1, "ready": false}
	]

	var match_id = rng.randi()
	var random_seed = rng.randi()

	matches[match_id] = {
		"state": "pending",
		"peers": peers,
		"seed": random_seed,
	}

	announce_boot_arena(match_id)

func _on_two_player_pressed() -> void:
	if state != State.DEFAULT:
		return

	if queue_game("2p"):
		state = State.WAITING
		$LobbyUI/InfoMarginContainer/Label.text = "WAITING FOR OPPONENT"
	else:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO QUEUE"
		reset_multiplayer_peer()
		state = State.DEFAULT

func _on_four_player_pressed() -> void:
	if state != State.DEFAULT:
		return

	if queue_game("4p"):
		state = State.WAITING
		$LobbyUI/InfoMarginContainer/Label.text = "WAITING FOR OPPONENT"
	else:
		$LobbyUI/InfoMarginContainer/Label.text = "FAILED TO QUEUE"
		reset_multiplayer_peer()
		state = State.DEFAULT

func _on_cancel_pressed() -> void:
	state = State.DEFAULT
	reset_multiplayer_peer()
	$LobbyUI/InfoMarginContainer/Label.text = ""
	if quick_text_input != null:
		quick_text_input.queue_free()
	$LobbyUI/MarginContainer/VBoxContainer/OnePlayer.grab_focus()
