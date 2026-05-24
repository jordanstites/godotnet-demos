extends Control

# AuthDemo — watch the connection state machine in real time.
#
# Demonstrates:
#   - GodotNet state transitions (DISCONNECTED → CONNECTING_TCP →
#     LOGGING_IN → HANDSHAKING_UDP → READY)
#   - GodotNet.set_auto_reconnect + exponential backoff
#   - Force-disconnect to trigger reconnect
#
# No game-plane traffic — pure handshake exercise.
# See proto/game.proto > "Auth" section for the Credentials message
# (built by DemoHeader, not by this script).

const DemoHeaderScene := preload("res://scenes/demo_header.tscn")

const MAX_LOG_LINES := 200

var _header
var _log: RichTextLabel
var _auto_reconnect_toggle: CheckBox
var _force_disconnect_button: Button

func _ready() -> void:
	_build_ui()

	GodotNet.state_changed.connect(_on_state_changed)
	GodotNet.connected.connect(_on_connected)
	GodotNet.disconnected.connect(_on_disconnected)
	GodotNet.login_failed.connect(_on_login_failed)

	_append("ready. Click Connect in the header above to begin.")

func _build_ui() -> void:
	# Header at the top via the shared scene.
	_header = DemoHeaderScene.instantiate()
	add_child(_header)

	# Body sits below the header.
	var body := VBoxContainer.new()
	body.anchor_left = 0.0
	body.anchor_right = 1.0
	body.anchor_top = 0.0
	body.anchor_bottom = 1.0
	body.offset_top = 90
	body.offset_left = 16
	body.offset_right = -16
	body.offset_bottom = -16
	body.add_theme_constant_override("separation", 8)
	add_child(body)

	# Controls row.
	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 12)
	body.add_child(controls)

	_auto_reconnect_toggle = CheckBox.new()
	_auto_reconnect_toggle.text = "auto-reconnect (1s..10s backoff)"
	_auto_reconnect_toggle.toggled.connect(_on_auto_reconnect_toggled)
	controls.add_child(_auto_reconnect_toggle)

	_force_disconnect_button = Button.new()
	_force_disconnect_button.text = "Force disconnect (server-side kick simulation)"
	_force_disconnect_button.pressed.connect(_on_force_disconnect_pressed)
	controls.add_child(_force_disconnect_button)

	# Event log.
	var log_label := Label.new()
	log_label.text = "event log:"
	body.add_child(log_label)

	_log = RichTextLabel.new()
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.bbcode_enabled = true
	_log.scroll_following = true
	body.add_child(_log)

# ---- Controls -------------------------------------------------------

func _on_auto_reconnect_toggled(pressed: bool) -> void:
	GodotNet.set_auto_reconnect(pressed, 1.0, 10.0)
	_append("auto-reconnect %s" % ("enabled" if pressed else "disabled"))

func _on_force_disconnect_pressed() -> void:
	if not GodotNet.is_ready():
		_append("[color=gray]force-disconnect ignored — not connected[/color]")
		return
	_append("[color=yellow]force-disconnecting...[/color]")
	GodotNet.disconnect_from_server()

# ---- GodotNet signals ----------------------------------------------

func _on_state_changed(new_state: int) -> void:
	_append("state -> %s" % _state_name(new_state))

func _on_connected(player_id: int) -> void:
	_append("[color=lime]connected as player %d[/color]" % player_id)

func _on_disconnected(code: int, reason: String) -> void:
	_append("[color=tomato]disconnected (%s): %s[/color]" % [_disconnect_code_name(code), reason])

func _on_login_failed(error_message: String) -> void:
	_append("[color=tomato]login failed: %s[/color]" % error_message)

# ---- Helpers --------------------------------------------------------

func _append(line: String) -> void:
	var ts := "%02d:%02d:%02d" % [Time.get_time_dict_from_system()["hour"],
		Time.get_time_dict_from_system()["minute"],
		Time.get_time_dict_from_system()["second"]]
	_log.append_text("[color=gray]%s[/color]  %s\n" % [ts, line])
	# Cheap line cap.
	if _log.get_line_count() > MAX_LOG_LINES:
		_log.remove_paragraph(0)

func _state_name(state: int) -> String:
	match state:
		GodotNet.State.DISCONNECTED:     return "DISCONNECTED"
		GodotNet.State.CONNECTING_TCP:   return "CONNECTING_TCP"
		GodotNet.State.LOGGING_IN:       return "LOGGING_IN"
		GodotNet.State.HANDSHAKING_UDP:  return "HANDSHAKING_UDP"
		GodotNet.State.READY:            return "READY"
		_:                                return "?"

func _disconnect_code_name(code: int) -> String:
	match code:
		GodotNet.DisconnectCode.USER_REQUESTED:         return "USER_REQUESTED"
		GodotNet.DisconnectCode.TCP_CLOSED:             return "TCP_CLOSED"
		GodotNet.DisconnectCode.TCP_ERROR:              return "TCP_ERROR"
		GodotNet.DisconnectCode.LOGIN_REJECTED:         return "LOGIN_REJECTED"
		GodotNet.DisconnectCode.UDP_HANDSHAKE_REJECTED: return "UDP_HANDSHAKE_REJECTED"
		GodotNet.DisconnectCode.UDP_HANDSHAKE_TIMEOUT:  return "UDP_HANDSHAKE_TIMEOUT"
		GodotNet.DisconnectCode.PROTOCOL_ERROR:         return "PROTOCOL_ERROR"
		_:                                              return "?"
