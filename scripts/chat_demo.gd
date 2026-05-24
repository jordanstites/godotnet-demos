extends Control

# ChatDemo — global TCP-broadcast chat room.
#
# Demonstrates:
#   - send_reliable for client → server text messages
#   - server_message signal for receiving ChatBroadcast over TCP
#   - server tags from_username from session state (set by OnAuth),
#     never from a client-attested field
#
# Run two Godot instances with different usernames to see chat go
# both ways. See proto/game.proto > "Chat demo" section for the
# wire messages.

const DemoHeaderScene := preload("res://scenes/demo_header.tscn")
const GamePb := preload("res://proto-gd/game_pb.gd")

const MAX_LOG_LINES := 200

var _header
var _log: RichTextLabel
var _input: LineEdit
var _send_button: Button

func _ready() -> void:
	_build_ui()

	_header.header_connected.connect(_on_header_connected)
	_header.header_disconnected.connect(_on_header_disconnected)

	GodotNet.server_message.connect(_on_server_message)

	_refresh_input_state()

func _build_ui() -> void:
	_header = DemoHeaderScene.instantiate()
	add_child(_header)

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

	var hint := Label.new()
	hint.text = "Connect via the header. Type below and hit Send (or Enter)."
	hint.add_theme_font_size_override("font_size", 11)
	body.add_child(hint)

	_log = RichTextLabel.new()
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.bbcode_enabled = true
	_log.scroll_following = true
	body.add_child(_log)

	var input_row := HBoxContainer.new()
	input_row.add_theme_constant_override("separation", 6)
	body.add_child(input_row)

	_input = LineEdit.new()
	_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input.placeholder_text = "type a message and press Enter"
	_input.text_submitted.connect(_on_text_submitted)
	input_row.add_child(_input)

	_send_button = Button.new()
	_send_button.text = "Send"
	_send_button.pressed.connect(_on_send_pressed)
	input_row.add_child(_send_button)

# ---- Connection lifecycle ------------------------------------------

func _on_header_connected(player_id: int) -> void:
	_log.append_text("[color=lime]-- connected as player %d --[/color]\n" % player_id)
	_refresh_input_state()
	_input.grab_focus()

func _on_header_disconnected(_code: int, reason: String) -> void:
	_log.append_text("[color=tomato]-- disconnected: %s --[/color]\n" % reason)
	_refresh_input_state()

func _refresh_input_state() -> void:
	var ready := GodotNet.is_ready()
	_input.editable = ready
	_send_button.disabled = not ready

# ---- Sending --------------------------------------------------------

func _on_text_submitted(_t: String) -> void:
	_send_current()

func _on_send_pressed() -> void:
	_send_current()

func _send_current() -> void:
	var body := _input.text.strip_edges()
	if body.is_empty():
		return
	if not GodotNet.is_ready():
		return
	var cm := GamePb.ClientMessage.new()
	var chat := cm.new_chat()  # godobuf oneof: new_* creates + activates the variant
	chat.set_body(body)
	GodotNet.send_reliable(cm.to_bytes())
	_input.clear()

# ---- Receiving ------------------------------------------------------

func _on_server_message(payload: PackedByteArray, _reliable: bool) -> void:
	var sm := GamePb.ServerMessage.new()
	if sm.from_bytes(payload) != GamePb.PB_ERR.NO_ERRORS:
		push_warning("[chat_demo] failed to parse ServerMessage")
		return
	if sm.has_chat_broadcast():
		var cb := sm.get_chat_broadcast()
		_append_chat_line(cb.get_from_username(), cb.get_body())

func _append_chat_line(from: String, body: String) -> void:
	_log.append_text("[b]%s:[/b] %s\n" % [from, body])
	if _log.get_line_count() > MAX_LOG_LINES:
		_log.remove_paragraph(0)
