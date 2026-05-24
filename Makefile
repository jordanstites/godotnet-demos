# godotnet-demos Makefile
#
# Common workflows. `make help` lists them.

.PHONY: help sync-plugin gen-go-proto run-server build-server check-godot

PLUGIN_SRC := ../godotnet-client/addons/godotnet_client
PLUGIN_DST := addons/godotnet_client

help:
	@echo "godotnet-demos targets:"
	@echo "  sync-plugin   copy the canonical godotnet_client plugin from $(PLUGIN_SRC)"
	@echo "  gen-go-proto  regenerate server/pb/game.pb.go from proto/game.proto"
	@echo "  run-server    start the demo server (tcp :7777, udp :7778)"
	@echo "  build-server  build the server binary into server/bin/"
	@echo "  check-godot   sanity-check the Godot project loads headlessly"

sync-plugin:
	rm -rf $(PLUGIN_DST)
	cp -r $(PLUGIN_SRC) $(PLUGIN_DST)

gen-go-proto:
	cd server && protoc --go_out=./pb --go_opt=paths=source_relative -I ../proto ../proto/game.proto

run-server:
	cd server && go run ./cmd/server

build-server:
	mkdir -p server/bin
	cd server && go build -o bin/server ./cmd/server

check-godot:
	godot --headless --quit --path .
