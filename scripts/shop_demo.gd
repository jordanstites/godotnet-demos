extends Control

# ShopDemo — RPC request/response with await-based result handling.
#
# Demonstrates:
#   - GodotNet.rpc_call (await the response Dictionary)
#   - Disabling UI controls while a call is in flight
#   - Branching on result.error_code (SERVER_ERROR vs TIMEOUT vs
#     DISCONNECTED) to give the user a useful message
#
# Flow:
#   1. On connect, call ListItems → populate the item list, show gold.
#   2. Click Buy → call BuyItem → on success update gold + receipt log,
#      on error show the server's reason in a toast.
#
# See proto/game.proto > "Shop demo (RPC)" section for the wire
# messages, and godotnet/rpc/rpc.go for the server-side typed
# registration pattern.

const DemoHeaderScene := preload("res://scenes/demo_header.tscn")
const GamePb := preload("res://proto-gd/game_pb.gd")

var _header
var _gold_label: Label
var _items_box: VBoxContainer
var _receipt_log: RichTextLabel
var _toast_label: Label
var _refresh_button: Button

# Track per-item buy buttons so they can be disabled during in-flight
# RPCs. Keyed by item id.
var _buy_buttons: Dictionary = {}

func _ready() -> void:
	_build_ui()
	_header.header_connected.connect(_on_header_connected)
	_header.header_disconnected.connect(_on_header_disconnected)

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

	# Header row: gold + refresh button.
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 12)
	body.add_child(top_row)

	_gold_label = Label.new()
	_gold_label.text = "gold: —"
	_gold_label.add_theme_font_size_override("font_size", 18)
	top_row.add_child(_gold_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(spacer)

	_refresh_button = Button.new()
	_refresh_button.text = "Refresh items"
	_refresh_button.disabled = true
	_refresh_button.pressed.connect(_on_refresh_pressed)
	top_row.add_child(_refresh_button)

	body.add_child(HSeparator.new())

	# Two-column split: items list on the left, receipt log on the right.
	var columns := HSplitContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(columns)

	# Left column: scrolling items list.
	var items_scroll := ScrollContainer.new()
	items_scroll.custom_minimum_size = Vector2(360, 0)
	columns.add_child(items_scroll)

	_items_box = VBoxContainer.new()
	_items_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_items_box.add_theme_constant_override("separation", 4)
	items_scroll.add_child(_items_box)

	# Right column: receipt log.
	var right_col := VBoxContainer.new()
	right_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.add_child(right_col)

	var receipt_label := Label.new()
	receipt_label.text = "receipt log:"
	right_col.add_child(receipt_label)

	_receipt_log = RichTextLabel.new()
	_receipt_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_receipt_log.bbcode_enabled = true
	_receipt_log.scroll_following = true
	right_col.add_child(_receipt_log)

	# Toast row at the bottom for last error / status.
	_toast_label = Label.new()
	_toast_label.text = ""
	_toast_label.modulate = Color(1, 0.6, 0.6)
	body.add_child(_toast_label)

# ---- Connection lifecycle ------------------------------------------

func _on_header_connected(_player_id: int) -> void:
	_refresh_button.disabled = false
	_toast("connected. Loading items...")
	_call_list_items()

func _on_header_disconnected(_code: int, reason: String) -> void:
	_refresh_button.disabled = true
	_clear_items()
	_gold_label.text = "gold: —"
	_toast("disconnected: %s" % reason)

# ---- RPC calls ------------------------------------------------------

func _on_refresh_pressed() -> void:
	_call_list_items()

func _call_list_items() -> void:
	_refresh_button.disabled = true
	var req := GamePb.RpcRequest.new()
	req.new_list_items()  # godobuf oneof: new_* activates the variant; ListItems has no fields
	var result = await GodotNet.rpc_call(req.to_bytes(), 5.0)
	_refresh_button.disabled = not GodotNet.is_ready()

	if not result.ok:
		_toast("ListItems failed: %s" % _format_rpc_error(result))
		return

	var resp := GamePb.ListItemsResponse.new()
	if resp.from_bytes(result.payload) != GamePb.PB_ERR.NO_ERRORS:
		_toast("ListItems: malformed response payload")
		return
	_set_gold(resp.get_gold())
	_populate_items(resp.get_items())
	_toast("")

func _call_buy_item(item: Object) -> void:
	var item_id := int(item.get_id())
	var button = _buy_buttons.get(item_id)
	if button != null:
		button.disabled = true
		button.text = "buying..."

	var req := GamePb.RpcRequest.new()
	var buy := req.new_buy_item()  # godobuf oneof: new_* creates + activates the variant
	buy.set_item_id(item_id)

	var result = await GodotNet.rpc_call(req.to_bytes(), 5.0)

	# Re-enable button regardless of outcome.
	if button != null and is_instance_valid(button):
		button.disabled = false
		button.text = "Buy"

	if not result.ok:
		_toast("buy %s failed: %s" % [item.get_name(), _format_rpc_error(result)])
		_append_receipt("[color=tomato]✗ %s — %s[/color]" % [item.get_name(), _format_rpc_error(result)])
		return

	var resp := GamePb.BuyItemResponse.new()
	if resp.from_bytes(result.payload) != GamePb.PB_ERR.NO_ERRORS:
		_toast("BuyItem: malformed response payload")
		return

	_set_gold(resp.get_new_gold())
	_append_receipt("[color=lime]✓ bought %s for %d gold (remaining: %d)[/color]" % [
		resp.get_item().get_name(), item.get_price(), resp.get_new_gold(),
	])
	_toast("")

# ---- UI population --------------------------------------------------

func _set_gold(g: int) -> void:
	_gold_label.text = "gold: %d" % g

func _clear_items() -> void:
	for child in _items_box.get_children():
		child.queue_free()
	_buy_buttons.clear()

func _populate_items(items: Array) -> void:
	_clear_items()
	for item in items:
		_items_box.add_child(_build_item_row(item))

func _build_item_row(item: Object) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var name_label := Label.new()
	name_label.text = item.get_name()
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)

	var price_label := Label.new()
	price_label.text = "%dg" % item.get_price()
	price_label.custom_minimum_size = Vector2(60, 0)
	row.add_child(price_label)

	var buy_button := Button.new()
	buy_button.text = "Buy"
	buy_button.pressed.connect(func(): _call_buy_item(item))
	row.add_child(buy_button)

	_buy_buttons[int(item.get_id())] = buy_button
	return row

func _append_receipt(line: String) -> void:
	_receipt_log.append_text(line + "\n")

func _toast(msg: String) -> void:
	_toast_label.text = msg

# ---- RPC error formatting ------------------------------------------

func _format_rpc_error(result: Dictionary) -> String:
	# Surface the error_code AND the server message — useful for
	# distinguishing "server said no" from "network problem".
	match int(result.get("error_code", -1)):
		GodotNet.RpcErrorCode.NOT_CONNECTED: return "not connected"
		GodotNet.RpcErrorCode.TIMEOUT:        return "timeout"
		GodotNet.RpcErrorCode.DISCONNECTED:   return "connection dropped"
		GodotNet.RpcErrorCode.SERVER_ERROR:   return String(result.get("error_message", "server error"))
		_:                                     return String(result.get("error_message", "?"))
