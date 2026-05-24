extends Control

# MainMenu — landing scene with one button per demo. No connection
# state owned here; each demo scene's DemoHeader handles connecting
# on demand. Builds its UI in code to keep the .tscn trivial.

const DEMOS := [
	{
		"label": "Auth — handshake & reconnect",
		"scene": "res://scenes/auth_demo.tscn",
		"blurb": "Watch the connection state machine in real time. Toggle auto-reconnect and force-disconnect to see backoff.",
	},
	{
		"label": "Chat — global room",
		"scene": "res://scenes/chat_demo.tscn",
		"blurb": "TCP-broadcast text chat. Run two instances to see messages go both ways.",
	},
	{
		"label": "Shop — RPC request/response",
		"scene": "res://scenes/shop_demo.tscn",
		"blurb": "Click Buy. The button disables while awaiting the server, then shows success or an error from the RPC error envelope.",
	},
	{
		"label": "Pong — UDP movement, TCP score",
		"scene": "res://scenes/pong_demo.tscn",
		"blurb": "Server-authoritative ball. First two connections get paddles; the rest spectate. Run two instances to play.",
	},
	{
		"label": "Stock ticker — sub topic filtering",
		"scene": "res://scenes/ticker_demo.tscn",
		"blurb": "Tick the symbols you care about. Server publishes per-symbol; you only see updates for what you subscribed to.",
	},
]

func _ready() -> void:
	var root := VBoxContainer.new()
	root.anchor_right = 1.0
	root.anchor_bottom = 1.0
	root.add_theme_constant_override("separation", 12)
	root.offset_left = 24
	root.offset_top = 24
	root.offset_right = -24
	root.offset_bottom = -24
	add_child(root)

	var title := Label.new()
	title.text = "godotnet demos"
	title.add_theme_font_size_override("font_size", 28)
	root.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Pick a demo. The server should be running first: cd server && go run ./cmd/server"
	subtitle.add_theme_font_size_override("font_size", 12)
	root.add_child(subtitle)

	root.add_child(HSeparator.new())

	for demo in DEMOS:
		root.add_child(_build_demo_row(demo))

func _build_demo_row(demo: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)

	var button := Button.new()
	button.text = demo["label"]
	button.custom_minimum_size = Vector2(0, 40)
	button.pressed.connect(func(): get_tree().change_scene_to_file(demo["scene"]))
	box.add_child(button)

	var blurb := Label.new()
	blurb.text = "    " + demo["blurb"]
	blurb.add_theme_font_size_override("font_size", 11)
	blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(blurb)

	return box
