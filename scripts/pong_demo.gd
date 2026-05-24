extends Control

# PongDemo — multiplayer pong with server-authoritative ball.
#
# Demonstrates:
#   - send_unreliable for high-rate paddle input (UDP)
#   - server_message handling for both UDP state and TCP score
#   - server-authoritative simulation — the client renders only what
#     the server reports; no local prediction
#
# Slots:
#   - First connection: LEFT paddle (W/S keys)
#   - Second:           RIGHT paddle (Up/Down arrows)
#   - Third+:           SPECTATOR (read-only)
#
# Run two Godot instances to play. See proto/game.proto > "Pong demo"
# section for the wire messages.

const DemoHeaderScene := preload("res://scenes/demo_header.tscn")
const GamePb := preload("res://proto-gd/game_pb.gd")

# Send paddle input no more often than this (keeps UDP send rate
# bounded regardless of frame rate).
const INPUT_SEND_INTERVAL_SEC := 0.033 # ~30Hz

var _header
var _slot_label: Label
var _score_label: Label
var _serve_label: Label
var _arena: Control

var _my_slot: int = -1 # GamePb.PongSlot.* once assigned
var _serving_slot: int = -1 # GamePb.PongSlot.* (UNSPECIFIED while in play)

# Latest server-authoritative state (rendered each frame).
var _state := {
	"left_paddle_y":  0.5,
	"right_paddle_y": 0.5,
	"ball_x":         0.5,
	"ball_y":         0.5,
	"left_score":     0,
	"right_score":    0,
}

var _last_input_sent := 0.0
var _last_y_velocity := 0.0

# Edge-detect spacebar so a single key press = one PongServe (not one
# per frame while the key is held).
var _space_was_down := false

func _ready() -> void:
	_build_ui()
	_header.header_connected.connect(_on_header_connected)
	_header.header_disconnected.connect(_on_header_disconnected)
	GodotNet.server_message.connect(_on_server_message)
	set_process(true)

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

	# Info row.
	var info_row := HBoxContainer.new()
	info_row.add_theme_constant_override("separation", 24)
	body.add_child(info_row)

	_slot_label = Label.new()
	_slot_label.text = "slot: —"
	info_row.add_child(_slot_label)

	_score_label = Label.new()
	_score_label.text = "0  :  0"
	_score_label.add_theme_font_size_override("font_size", 24)
	info_row.add_child(_score_label)

	_serve_label = Label.new()
	_serve_label.text = ""
	_serve_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_serve_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_row.add_child(_serve_label)

	var hint := Label.new()
	hint.text = "LEFT: W/S    RIGHT: ↑/↓    SERVE: SPACE"
	hint.add_theme_font_size_override("font_size", 11)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	info_row.add_child(hint)

	# The arena — custom-drawn.
	_arena = Control.new()
	_arena.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_arena.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_arena.draw.connect(_draw_arena)
	body.add_child(_arena)

# ---- Connection lifecycle ------------------------------------------

func _on_header_connected(_player_id: int) -> void:
	_slot_label.text = "slot: assigning..."

func _on_header_disconnected(_code: int, _reason: String) -> void:
	_my_slot = -1
	_serving_slot = -1
	_space_was_down = false
	_slot_label.text = "slot: —"
	_serve_label.text = ""
	_arena.queue_redraw()

func _refresh_serve_label() -> void:
	if _serving_slot == GamePb.PongSlot.UNSPECIFIED:
		_serve_label.text = "" # ball in play
	elif _serving_slot == _my_slot:
		_serve_label.text = "[ YOUR SERVE — press SPACE ]"
	else:
		_serve_label.text = "(opponent serving...)"

# ---- Per-frame: send input + redraw --------------------------------

func _process(delta: float) -> void:
	_arena.queue_redraw()

	if not GodotNet.is_ready():
		return
	if _my_slot != GamePb.PongSlot.LEFT and _my_slot != GamePb.PongSlot.RIGHT:
		return # spectator — no input to send

	# Serve: spacebar edge-detected → one reliable PongServe per press.
	# The server validates that we actually hold the serve before
	# launching, so spurious presses (e.g. mashing during play) are
	# cheap no-ops there.
	var space_now := Input.is_key_pressed(KEY_SPACE)
	if space_now and not _space_was_down and _serving_slot == _my_slot:
		_send_serve()
	_space_was_down = space_now

	var y_vel := _current_input_y()
	_last_input_sent += delta

	# Send when the velocity changes OR at the throttle interval (so
	# the server gets a heartbeat for "still pressing").
	if y_vel != _last_y_velocity or _last_input_sent >= INPUT_SEND_INTERVAL_SEC:
		_send_paddle_input(y_vel)
		_last_y_velocity = y_vel
		_last_input_sent = 0.0

func _current_input_y() -> float:
	# LEFT player uses W/S; RIGHT uses Up/Down. Map to ±1 normalized.
	# Y=0 is top of arena, Y=1 is bottom (matches server math), so
	# "down" increases Y.
	var up := false
	var down := false
	if _my_slot == GamePb.PongSlot.LEFT:
		up = Input.is_key_pressed(KEY_W)
		down = Input.is_key_pressed(KEY_S)
	elif _my_slot == GamePb.PongSlot.RIGHT:
		up = Input.is_key_pressed(KEY_UP)
		down = Input.is_key_pressed(KEY_DOWN)
	if up and not down: return -1.0
	if down and not up: return 1.0
	return 0.0

func _send_paddle_input(y_velocity: float) -> void:
	var cm := GamePb.ClientMessage.new()
	var pi := cm.new_paddle_input()  # godobuf oneof: new_* creates + activates the variant
	pi.set_y_velocity(y_velocity)
	GodotNet.send_unreliable(cm.to_bytes())

func _send_serve() -> void:
	# PongServe is empty; activating the oneof field is all we need.
	var cm := GamePb.ClientMessage.new()
	cm.new_pong_serve()
	GodotNet.send_reliable(cm.to_bytes())

# ---- Receive server state ------------------------------------------

func _on_server_message(payload: PackedByteArray, _reliable: bool) -> void:
	var sm := GamePb.ServerMessage.new()
	if sm.from_bytes(payload) != GamePb.PB_ERR.NO_ERRORS:
		push_warning("[pong_demo] malformed ServerMessage")
		return
	if sm.has_pong_assigned():
		_my_slot = sm.get_pong_assigned().get_slot()
		_slot_label.text = "slot: %s" % _slot_name(_my_slot)
	elif sm.has_pong_state():
		var s := sm.get_pong_state()
		_state["left_paddle_y"]  = s.get_left_paddle_y()
		_state["right_paddle_y"] = s.get_right_paddle_y()
		_state["ball_x"]         = s.get_ball_x()
		_state["ball_y"]         = s.get_ball_y()
		_state["left_score"]     = s.get_left_score()
		_state["right_score"]    = s.get_right_score()
		_score_label.text = "%d  :  %d" % [s.get_left_score(), s.get_right_score()]
		_serving_slot = s.get_serving_slot()
		_refresh_serve_label()
	elif sm.has_pong_score():
		var ps := sm.get_pong_score()
		# Score event arrives reliably over TCP — useful for sound/UI
		# flourishes that must not be missed even if a UDP state
		# packet drops.
		_score_label.text = "%d  :  %d" % [ps.get_left(), ps.get_right()]

# ---- Drawing --------------------------------------------------------

const PADDLE_HEIGHT_NORM := 0.18
const PADDLE_WIDTH_PX    := 12.0
const BALL_RADIUS_PX     := 8.0

func _draw_arena() -> void:
	var dim := _arena.get_size()
	if dim.x < 50 or dim.y < 50:
		return

	# Background.
	_arena.draw_rect(Rect2(Vector2.ZERO, dim), Color(0.06, 0.06, 0.10))

	# Center dashed line.
	var dash_h := 8.0
	var gap := 6.0
	var y := 0.0
	while y < dim.y:
		_arena.draw_rect(Rect2(Vector2(dim.x / 2 - 1, y), Vector2(2, dash_h)),
				Color(0.3, 0.3, 0.3))
		y += dash_h + gap

	# Paddles.
	var paddle_h_px := PADDLE_HEIGHT_NORM * dim.y
	var left_y_px  := float(_state["left_paddle_y"])  * dim.y
	var right_y_px := float(_state["right_paddle_y"]) * dim.y

	_arena.draw_rect(Rect2(
		Vector2(0, left_y_px - paddle_h_px / 2),
		Vector2(PADDLE_WIDTH_PX, paddle_h_px),
	), Color(0.8, 0.85, 1.0))

	_arena.draw_rect(Rect2(
		Vector2(dim.x - PADDLE_WIDTH_PX, right_y_px - paddle_h_px / 2),
		Vector2(PADDLE_WIDTH_PX, paddle_h_px),
	), Color(1.0, 0.85, 0.8))

	# Ball.
	var ball := Vector2(float(_state["ball_x"]) * dim.x, float(_state["ball_y"]) * dim.y)
	_arena.draw_circle(ball, BALL_RADIUS_PX, Color(1, 1, 1))

	# Slot indicator strip on your side.
	if _my_slot == GamePb.PongSlot.LEFT:
		_arena.draw_rect(Rect2(Vector2(0, 0), Vector2(4, dim.y)), Color(0.3, 0.8, 1.0))
	elif _my_slot == GamePb.PongSlot.RIGHT:
		_arena.draw_rect(Rect2(Vector2(dim.x - 4, 0), Vector2(4, dim.y)), Color(1.0, 0.8, 0.3))

func _slot_name(slot: int) -> String:
	match slot:
		GamePb.PongSlot.LEFT:      return "LEFT (W/S)"
		GamePb.PongSlot.RIGHT:     return "RIGHT (↑/↓)"
		GamePb.PongSlot.SPECTATOR: return "SPECTATOR"
		_:                          return "?"
