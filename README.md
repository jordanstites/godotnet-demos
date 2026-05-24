# godotnet-demos

End-to-end demos for the [godotnet](../godotnet) Go server library
and the [godotnet-client](../godotnet-client) Godot 4 plugin. One
Godot project, one Go server binary, five demos covering every
communication style the library supports.

## Demos

| Demo | What it shows | Library APIs |
|---|---|---|
| Auth | Connection state machine + auto-reconnect with backoff + force-disconnect | `connect_to_server`, `state_changed`, `set_auto_reconnect`, `DisconnectCode` |
| Chat | Global text chat with server-attested usernames | `send_reliable` + server `BroadcastTCP`; server reads username from `Session.UserData` seeded by `OnAuth` |
| Shop | RPC request/response with await + typed error envelope | `rpc_call` (await), server `rpc.Register[Req, Resp]`, `RpcErrorCode` branching for TIMEOUT / SERVER_ERROR / DISCONNECTED |
| Pong | 2-player real-time game mixing reliable + unreliable wire types | UDP `send_unreliable` for paddle input, UDP `BroadcastUDP` for per-tick state, TCP `BroadcastTCP` for goals, TCP `send_reliable` for serve (one-shot) |
| Ticker | Topic-filtered server push | Custom `SubscribeTopic` / `UnsubscribeTopic` messages backed by server `sub.Manager`; per-symbol fan-out so unticked checkboxes see zero traffic |

Each demo's `.gd` is self-contained and reads top-to-bottom. The
shared connection UI lives in [demo_header.gd](scripts/demo_header.gd)
so individual demos don't repeat that boilerplate.

### Pong specifics

- **Controls:** LEFT player = W/S, RIGHT player = ↑/↓, **SPACE = serve.**
- **Slots:** the first two connected players get LEFT and RIGHT paddles; everyone after is a spectator (header shows the assigned slot).
- **Serve:** after every goal, the ball pins to whoever got scored on. They press SPACE to launch it toward the scorer. The serve press is `send_reliable` (TCP) — a single missed packet can't cost the game.
- **Auto-pause:** the ball simulation only runs while both paddle slots are occupied. A solo player sees a frozen arena until a second player joins.
- **Auto-reset:** every time the arena fills (both paddles taken), score resets to 0:0 and LEFT serves. New session = fresh match.

## One-time setup

### 1. godotnet-client plugin

Already vendored at [addons/godotnet_client/](addons/godotnet_client/).
If you've changed the canonical plugin in the sibling repo, re-sync:

```sh
make sync-plugin
```

### 2. godobuf (GDScript protobuf generator)

The demos use [godobuf](https://github.com/oniksan/godobuf) — a
Godot 4 plugin that compiles `.proto` files into GDScript classes —
to generate `proto-gd/game_pb.gd` from [proto/game.proto](proto/game.proto).

1. Clone or download [oniksan/godobuf](https://github.com/oniksan/godobuf).
2. Copy its `addons/protobuf/` directory into this project's `addons/` folder.
3. Open this project in Godot 4.6. Project → Project Settings → Plugins → enable **protobuf**.
4. Project → Tools → **Godobuf** tab → **Single file conversion**:
   - Input protobuf file: `res://proto/game.proto`
   - Output GDScript file: `res://proto-gd/game_pb.gd`
   - Leave all Compile options OFF (the default class name `GamePb` is what the demos preload).
   - Click **Compile single file**.

The generated file is gitignored; **rerun the compile any time you
edit `game.proto`** (any new messages or oneof variants are otherwise
invisible to the client).

**Naming gotchas to know about:**

- Enum values get the common prefix stripped. So `PONG_SLOT_LEFT` in `.proto` becomes `GamePb.PongSlot.LEFT` in GDScript — the integer is unchanged so wire-format compatibility with the Go server (which keeps the full name) is preserved.
- Oneof fields use `new_<field>()` (creates + activates the variant, returns inner), NOT `set_<field>(inner)`. So:
  ```gdscript
  # Wrong: cm.set_chat(chat_msg)
  var cm := GamePb.ClientMessage.new()
  var chat := cm.new_chat()    # creates + activates
  chat.set_body("hello")
  ```

### 3. Go toolchain for the server

Needs Go 1.23+ and protoc + protoc-gen-go to regenerate the
server-side protobuf bindings. See
[godotnet/docs/GETTING_STARTED.md](../godotnet/docs/GETTING_STARTED.md)
for full install instructions.

`server/pb/game.pb.go` is checked in, so you don't need protoc
unless you edit `proto/game.proto`. To regenerate:

```sh
make gen-go-proto
```

## Running

In one terminal:

```sh
make run-server
# 2026-... INFO  godotnet server starting tcp=:7777 udp=:7778 ...
```

Open `godotnet-demos` in Godot 4.6 and press Run. The main menu
shows one button per demo. Each demo's header has a Connect button
(prefilled with `127.0.0.1:7777` and username `alice` from the
[NetworkSettings autoload](scripts/network_settings.gd)). The same
field values persist across scene changes within one session.

For the chat and pong demos, launch a second Godot instance to play
with yourself — Windows: just `godot.exe --path .` twice.

## Layout

```
godotnet-demos/
├── proto/game.proto         single canonical schema for client + server
├── proto-gd/game_pb.gd      generated by godobuf (gitignored)
├── addons/godotnet_client/  synced from ../godotnet-client
├── addons/protobuf/         godobuf — install separately (gitignored)
├── scripts/                 GDScript: per-demo controllers + shared autoload + header
├── scenes/                  .tscn files (mostly minimal — UI built in code)
└── server/                  Go module
    ├── cmd/server/main.go   wires everything; ~80 lines reading like a TOC
    ├── pb/game.pb.go        generated by protoc-gen-go
    └── internal/
        ├── auth/            Authenticate + OnAuth (seeds per-player state)
        ├── chat/            ChatMessage → BroadcastTCP
        ├── shop/            ListItems + BuyItem RPC handlers
        ├── pong/            paddle/ball sim + per-tick state broadcast
        └── ticker/          sub.Manager + price-sim OnTick
```

## License

MIT, matching the sibling repos.
