extends PanelContainer

# DemoHeader — the strip across the top of every demo scene.
#
# What it owns:
#   - Connect/disconnect controls (host, username — pulled from NetworkSettings)
#   - State label wired to GodotNet.state_changed
#   - Back button that returns to the main menu
#
# What it emits:
#   header_connected(player_id)   — fires when GodotNet reaches READY
#   header_disconnected(code, reason)
#
# Demos should connect to these signals and use them as their "go" /
# "stop" triggers — keeping all connection plumbing here means each
# demo script only handles its own message types.
#
# Builds its UI in code; the matching .tscn is just a placeholder node
# with this script attached.

signal header_connected(player_id: int)
signal header_disconnected(code: int, reason: String)

const GamePb := preload("res://proto-gd/game_pb.gd")

var _host_field: LineEdit
var _user_field: LineEdit
var _connect_button: Button
var _disconnect_button: Button
var _state_label: Label
var _back_button: Button

func _ready() -> void:
	_build_ui()
	_refresh_button_states(GodotNet.get_state())

	GodotNet.state_changed.connect(_on_state_changed)
	GodotNet.connected.connect(_on_connected)
	GodotNet.disconnected.connect(_on_disconnected)
	GodotNet.login_failed.connect(_on_login_failed)

func _build_ui() -> void:
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 4)
	add_child(rows)

	# Row 1: back button on the left, state label on the right.
	var top_row := HBoxContainer.new()
	rows.add_child(top_row)

	_back_button = Button.new()
	_back_button.text = "< Back to menu"
	_back_button.pressed.connect(_on_back_pressed)
	top_row.add_child(_back_button)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(spacer)

	_state_label = Label.new()
	_state_label.text = "state: %s" % _state_name(GodotNet.get_state())
	top_row.add_child(_state_label)

	# Row 2: host / user fields + connect / disconnect.
	var bottom_row := HBoxContainer.new()
	bottom_row.add_theme_constant_override("separation", 6)
	rows.add_child(bottom_row)

	var host_label := Label.new()
	host_label.text = "host"
	bottom_row.add_child(host_label)

	_host_field = LineEdit.new()
	_host_field.text = NetworkSettings.host
	_host_field.custom_minimum_size = Vector2(140, 0)
	_host_field.text_changed.connect(func(t): NetworkSettings.host = t)
	bottom_row.add_child(_host_field)

	var user_label := Label.new()
	user_label.text = "user"
	bottom_row.add_child(user_label)

	_user_field = LineEdit.new()
	_user_field.text = NetworkSettings.username
	_user_field.custom_minimum_size = Vector2(120, 0)
	_user_field.text_changed.connect(func(t): NetworkSettings.username = t)
	bottom_row.add_child(_user_field)

	_connect_button = Button.new()
	_connect_button.text = "Connect"
	_connect_button.pressed.connect(_on_connect_pressed)
	bottom_row.add_child(_connect_button)

	_disconnect_button = Button.new()
	_disconnect_button.text = "Disconnect"
	_disconnect_button.pressed.connect(_on_disconnect_pressed)
	bottom_row.add_child(_disconnect_button)

# ---- Public --------------------------------------------------------

# is_connected_to_server returns true while in READY (game messages
# can flow). Demos use this to know whether to enable their inputs.
func is_connected_to_server() -> bool:
	return GodotNet.is_ready()

# ---- Button handlers ----------------------------------------------

func _on_connect_pressed() -> void:
	if GodotNet.get_state() != GodotNet.State.DISCONNECTED:
		return
	# Push edits back to NetworkSettings before building creds.
	NetworkSettings.host = _host_field.text
	NetworkSettings.username = _user_field.text

	var creds := GamePb.Credentials.new()
	creds.set_username(NetworkSettings.username)
	creds.set_token(NetworkSettings.token)
	GodotNet.connect_to_server(
		NetworkSettings.host,
		NetworkSettings.tcp_port,
		creds.to_bytes(),
		NetworkSettings.udp_port,
	)

func _on_disconnect_pressed() -> void:
	GodotNet.disconnect_from_server()

func _on_back_pressed() -> void:
	# Tear down the connection cleanly so the next scene starts fresh.
	if GodotNet.get_state() != GodotNet.State.DISCONNECTED:
		GodotNet.disconnect_from_server()
	get_tree().change_scene_to_file("res://scenes/main_menu.tscn")

# ---- GodotNet signal handlers --------------------------------------

func _on_state_changed(new_state: int) -> void:
	_state_label.text = "state: %s" % _state_name(new_state)
	_refresh_button_states(new_state)

func _on_connected(player_id: int) -> void:
	header_connected.emit(player_id)

func _on_disconnected(code: int, reason: String) -> void:
	header_disconnected.emit(code, reason)

func _on_login_failed(error_message: String) -> void:
	# Login failures already trigger disconnected; surface the message
	# inline so a casual user sees why.
	_state_label.text = "login failed: %s" % error_message

# ---- Internals -----------------------------------------------------

func _refresh_button_states(state: int) -> void:
	var disconnected := state == GodotNet.State.DISCONNECTED
	_connect_button.disabled = not disconnected
	_disconnect_button.disabled = disconnected
	_host_field.editable = disconnected
	_user_field.editable = disconnected

func _state_name(state: int) -> String:
	# match-on-enum, never magic ints
	match state:
		GodotNet.State.DISCONNECTED:     return "DISCONNECTED"
		GodotNet.State.CONNECTING_TCP:   return "CONNECTING_TCP"
		GodotNet.State.LOGGING_IN:       return "LOGGING_IN"
		GodotNet.State.HANDSHAKING_UDP:  return "HANDSHAKING_UDP"
		GodotNet.State.READY:            return "READY"
		_:                                return "?"
