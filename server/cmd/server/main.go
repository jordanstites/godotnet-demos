// Command server runs the godotnet-demos backend — a single binary
// that hosts every demo (chat, shop RPC, pong, stock ticker). Each
// demo's handlers live in their own internal/<demo> package; this
// file is a table of contents that wires them up.
package main

import (
	"context"
	"log"
	"os/signal"
	"syscall"

	"github.com/jordanstites/godotnet"
	"github.com/jordanstites/godotnet/rpc"

	"github.com/jordanstites/godotnet-demos/server/internal/auth"
	"github.com/jordanstites/godotnet-demos/server/internal/chat"
	"github.com/jordanstites/godotnet-demos/server/internal/pong"
	"github.com/jordanstites/godotnet-demos/server/internal/shop"
	"github.com/jordanstites/godotnet-demos/server/internal/ticker"
	pb "github.com/jordanstites/godotnet-demos/server/pb"
)

func main() {
	srv := godotnet.NewServer(godotnet.Config{
		TCPAddr:                ":7777",
		UDPAddr:                ":7778",
		LoginPrototype:         &pb.Credentials{},
		ClientMessagePrototype: &pb.ClientMessage{},
		RPCRequestPrototype:    &pb.RpcRequest{},

		Authenticate: auth.Authenticate,
		OnAuth:       auth.OnAuth,

		// OnConnect runs once both TCP login and UDP pairing are done.
		// We queue pong paddle assignment with a few-tick grace period
		// so a quick disconnect+reconnect cycle from the same client
		// doesn't race a previous session's Release; without it the
		// reconnecting client could end up assigned to the OTHER
		// paddle (or spectator) while the old slot lingers held by
		// a session the server hasn't fully torn down yet.
		OnConnect: func(s *godotnet.Session) {
			pendingAssignments = append(pendingAssignments, pendingAssignment{
				playerID:    s.ID,
				notBeforeAt: currentTick + pongAssignGraceTicks,
			})
			log.Printf("player %d connected (%s)", s.ID, usernameOf(s))
		},
		OnDisconnect: func(s *godotnet.Session, err error) {
			log.Printf("player %d disconnected: %v", s.ID, err)
			pong.Release(s.ID)
			ticker.HandleDisconnect(s.ID)
		},

		Logger: godotnet.NewDefaultLogger(nil),
	})

	srv.HandleClient(&pb.ChatMessage{},      chat.HandleChat)
	srv.HandleClient(&pb.PaddleInput{},      pong.HandlePaddleInput)
	srv.HandleClient(&pb.PongServe{},        pong.HandleServe)
	srv.HandleClient(&pb.SubscribeTopic{},   ticker.HandleSubscribe)
	srv.HandleClient(&pb.UnsubscribeTopic{}, ticker.HandleUnsubscribe)

	rpc.Register[*pb.ListItems, *pb.ListItemsResponse](srv, &pb.ListItems{}, shop.HandleListItems)
	rpc.Register[*pb.BuyItem, *pb.BuyItemResponse](srv, &pb.BuyItem{}, shop.HandleBuyItem)

	srv.OnTick(func(tc godotnet.TickCtx) {
		currentTick = tc.Tick()

		// Drain pong paddle assignments whose grace period has
		// elapsed. Keep the rest queued for a later tick.
		remaining := pendingAssignments[:0]
		for _, pa := range pendingAssignments {
			if currentTick < pa.notBeforeAt {
				remaining = append(remaining, pa)
				continue
			}
			if sess := tc.Session(pa.playerID); sess != nil {
				pong.Assign(tc, sess)
			}
		}
		pendingAssignments = remaining

		// Skip ball simulation entirely when nobody is in the arena —
		// no point burning ticks (and broadcasting state to nobody)
		// when there are no players.
		if pong.HasPlayers() {
			pong.Tick(tc)
		}
		ticker.Tick(tc)
	})

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	log.Println("server listening: tcp :7777, udp :7778")
	if err := srv.Run(ctx); err != nil {
		log.Printf("server stopped: %v", err)
	}
}

// pongAssignGraceTicks is how many ticks we wait after OnConnect
// before assigning a paddle slot. Buys the server time to process
// the previous session's TCP-close → OnDisconnect → pong.Release
// chain when a player disconnects and reconnects in quick
// succession. 3 ticks ≈ 150ms at the default 20Hz tick rate.
const pongAssignGraceTicks uint64 = 3

// pendingAssignment is one queued pong slot assignment. Processed
// inside OnTick once currentTick >= notBeforeAt.
type pendingAssignment struct {
	playerID    godotnet.PlayerID
	notBeforeAt uint64
}

// pendingAssignments queues sessions waiting for their pong slot
// notification. Accessed only from the tick goroutine (OnConnect
// runs there too — see ARCHITECTURE.md).
var pendingAssignments []pendingAssignment

// currentTick is updated by the OnTick callback so OnConnect can
// stamp pending assignments with a "process not before" deadline.
var currentTick uint64

func usernameOf(s *godotnet.Session) string {
	if p := auth.PlayerFrom(s); p != nil {
		return p.Username
	}
	return "?"
}
