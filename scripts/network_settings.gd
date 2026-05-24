extends Node

# NetworkSettings — autoload that remembers the last-used connection
# fields across scene changes. In-memory only; resets on app restart.
# Each demo's DemoHeader reads from / writes to these directly.

var host: String = "127.0.0.1"
var tcp_port: int = 7777
var udp_port: int = 7778
var username: String = "alice"
var token: String = "dev"
