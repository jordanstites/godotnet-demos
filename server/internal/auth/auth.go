// Package auth wires the godotnet auth callbacks for the demo
// server. It also owns the per-player state struct that every demo
// package reads from Session.UserData.
//
// Demonstrates: Config.Authenticate, Config.OnAuth, and the pattern
// of seeding per-player state atomically with auth (vs. doing it in
// OnConnect, which doesn't see credentials).
package auth

import (
	"context"
	"errors"
	"strings"
	"sync/atomic"

	"google.golang.org/protobuf/proto"

	"github.com/jordanstites/godotnet"
	pb "github.com/jordanstites/godotnet-demos/server/pb"
)

// StartingGold is what every player gets at login. The shop demo
// debits this on BuyItem.
const StartingGold = 100

// Player is the per-session game state every demo reads from
// sess.UserData. Seeded by OnAuth so it's available from the moment
// the player is paired.
type Player struct {
	Username  string
	Gold      uint32
	Inventory []*pb.Item // populated by the shop demo
}

// nextPlayerID hands out monotonically-increasing PlayerIDs across
// the lifetime of the server. Demo-grade — production would derive
// from a database row.
var nextPlayerID atomic.Uint32

// Authenticate validates the credentials and returns a fresh
// PlayerID. The demo accepts any non-empty username.
func Authenticate(_ context.Context, credentials proto.Message) (godotnet.PlayerID, error) {
	creds, ok := credentials.(*pb.Credentials)
	if !ok {
		return 0, errors.New("internal: wrong credentials type")
	}
	if strings.TrimSpace(creds.GetUsername()) == "" {
		return 0, errors.New("username required")
	}
	return godotnet.PlayerID(nextPlayerID.Add(1)), nil
}

// OnAuth seeds Session.UserData with the *Player state before
// LoginResponse is sent. This is the unique window in the lifecycle
// that has both *Session (with its assigned ID) and the
// unmarshaled credentials.
func OnAuth(sess *godotnet.Session, credentials proto.Message) {
	creds, ok := credentials.(*pb.Credentials)
	if !ok {
		return
	}
	sess.UserData = &Player{
		Username:  strings.TrimSpace(creds.GetUsername()),
		Gold:      StartingGold,
		Inventory: nil,
	}
}

// PlayerFrom returns the *Player for a session, or nil if missing.
// Centralized so every demo handler does the cast the same way.
func PlayerFrom(sess *godotnet.Session) *Player {
	if sess == nil {
		return nil
	}
	p, _ := sess.UserData.(*Player)
	return p
}
