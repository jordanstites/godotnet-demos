extends Control

# TickerDemo — server-pushed events filtered per subscriber via sub.
#
# Demonstrates:
#   - Dynamic subscribe/unsubscribe — toggle a checkbox to start /
#     stop receiving updates for that symbol
#   - Per-client filtering — the server publishes to "stock:AAPL",
#     and only AAPL subscribers receive that update. Untick AAPL
#     and the log goes quiet for AAPL while still showing the others
#     you have ticked.
#
# Wire (game-plane):
#   client → server: SubscribeTopic / UnsubscribeTopic (TCP, reliable)
#   server → client: StockTick (UDP, fire-and-forget per subscriber)
#
# See proto/game.proto > "Stock ticker demo" section.

const DemoHeaderScene := preload("res://scenes/demo_header.tscn")
const GamePb := preload("res://proto-gd/game_pb.gd")

const SYMBOLS := ["AAPL", "MSFT", "GOOG", "NVDA", "META", "TSLA"]
const MAX_LOG_LINES := 200

var _header
var _checkboxes: Dictionary = {} # symbol → CheckBox
var _log: RichTextLabel

func _ready() -> void:
	_build_ui()
	_header.header_connected.connect(_on_header_connected)
	_header.header_disconnected.connect(_on_header_disconnected)
	GodotNet.server_message.connect(_on_server_message)
	_set_checkboxes_enabled(false)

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

	# Top row: subscription checkboxes + clear log button.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 16)
	body.add_child(top)

	var subs_label := Label.new()
	subs_label.text = "subscribe:"
	top.add_child(subs_label)

	for sym in SYMBOLS:
		var cb := CheckBox.new()
		cb.text = sym
		cb.toggled.connect(func(pressed): _on_symbol_toggled(sym, pressed))
		_checkboxes[sym] = cb
		top.add_child(cb)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)

	var clear_button := Button.new()
	clear_button.text = "Clear log"
	clear_button.pressed.connect(func(): _log.clear())
	top.add_child(clear_button)

	body.add_child(HSeparator.new())

	# Log.
	_log = RichTextLabel.new()
	_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log.bbcode_enabled = true
	_log.scroll_following = true
	body.add_child(_log)

# ---- Connection lifecycle ------------------------------------------

func _on_header_connected(_player_id: int) -> void:
	_set_checkboxes_enabled(true)
	_append("[color=lime]connected. Tick a symbol to subscribe.[/color]")

func _on_header_disconnected(_code: int, reason: String) -> void:
	_set_checkboxes_enabled(false)
	# Reset all checkboxes — server-side subscriptions are gone.
	for sym in SYMBOLS:
		var cb: CheckBox = _checkboxes[sym]
		cb.set_block_signals(true)
		cb.button_pressed = false
		cb.set_block_signals(false)
	_append("[color=tomato]disconnected: %s[/color]" % reason)

func _set_checkboxes_enabled(enabled: bool) -> void:
	for cb in _checkboxes.values():
		cb.disabled = not enabled

# ---- Subscribe / unsubscribe ---------------------------------------

func _on_symbol_toggled(symbol: String, pressed: bool) -> void:
	if not GodotNet.is_ready():
		return
	var cm := GamePb.ClientMessage.new()
	var topic := "stock:" + symbol
	# godobuf oneof: new_* creates + activates the variant and returns it.
	if pressed:
		var req := cm.new_subscribe_topic()
		req.set_topic(topic)
		_append("→ subscribe %s" % topic)
	else:
		var req := cm.new_unsubscribe_topic()
		req.set_topic(topic)
		_append("→ unsubscribe %s" % topic)
	GodotNet.send_reliable(cm.to_bytes())

# ---- Receive --------------------------------------------------------

func _on_server_message(payload: PackedByteArray, _reliable: bool) -> void:
	var sm := GamePb.ServerMessage.new()
	if sm.from_bytes(payload) != GamePb.PB_ERR.NO_ERRORS:
		push_warning("[ticker_demo] malformed ServerMessage")
		return
	if sm.has_stock_tick():
		var tick := sm.get_stock_tick()
		var color := "lime" if tick.get_change_pct() >= 0 else "tomato"
		var arrow := "▲" if tick.get_change_pct() >= 0 else "▼"
		_append("[b]%s[/b]  $%6.2f  [color=%s]%s %+.2f%%[/color]" % [
			tick.get_symbol(),
			tick.get_price(),
			color,
			arrow,
			tick.get_change_pct(),
		])

# ---- Helpers --------------------------------------------------------

func _append(line: String) -> void:
	var ts := "%02d:%02d:%02d" % [
		Time.get_time_dict_from_system()["hour"],
		Time.get_time_dict_from_system()["minute"],
		Time.get_time_dict_from_system()["second"],
	]
	_log.append_text("[color=gray]%s[/color]  %s\n" % [ts, line])
	if _log.get_line_count() > MAX_LOG_LINES:
		_log.remove_paragraph(0)
