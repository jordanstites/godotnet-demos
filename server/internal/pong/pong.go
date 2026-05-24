// Package pong runs the multiplayer pong match. Single global match:
// first 2 players in are assigned LEFT and RIGHT paddles, the rest
// are spectators. Ball position is server-authoritative; clients
// only send PaddleInput and render whatever PongState arrives.
package pong

import (
	"log"
	"sync/atomic"

	"google.golang.org/protobuf/proto"

	"github.com/jordanstites/godotnet"
	pb "github.com/jordanstites/godotnet-demos/server/pb"
)

const (
	arenaWidth       = 1.0  // normalized, x in [0..1]
	arenaHeight      = 1.0  // normalized, y in [0..1]
	paddleHeight     = 0.18
	paddleSpeed      = 0.7  // arena-heights per second
	ballSpeedX       = 0.6  // arena-widths per second (initial)
	ballSpeedY       = 0.35
	serveBallOffsetX = 0.03 // ball sits this far from the serving paddle's edge
)

// Match holds the single global pong match. All mutating access
// happens on the tick goroutine (via HandlePaddleInput and Tick), so
// no mutex is needed; the atomics on leftID/rightID are because the
// session-attach path in Assign runs on the same goroutine but may
// be inspected for read elsewhere.
type matchState struct {
	leftID       atomic.Uint32
	rightID      atomic.Uint32
	leftPaddleY  float32
	rightPaddleY float32
	leftInput    float32
	rightInput   float32
	ballX        float32
	ballY        float32
	ballVX       float32
	ballVY       float32
	leftScore    uint32
	rightScore   uint32
	// servingSlot is UNSPECIFIED when the ball is in play; LEFT or
	// RIGHT means the ball is held by that paddle awaiting PongServe.
	// Touched only on the tick goroutine.
	servingSlot pb.PongSlot
	tickCounter uint64
}

var match = &matchState{
	leftPaddleY:  0.5,
	rightPaddleY: 0.5,
	ballX:        serveBallOffsetX,
	ballY:        0.5,
	servingSlot:  pb.PongSlot_PONG_SLOT_LEFT,
}

// Assign is called from OnConnect (with the grace period applied in
// main.go). Hands the new session a paddle slot if one is free, else
// marks them a spectator. Logs the outcome so server output makes
// the slot state visible. If this assignment causes the arena to
// become full (both paddles occupied for the first time), the match
// is reset to 0:0 with LEFT serving — so every "match" feels fresh.
func Assign(tc godotnet.TickCtx, sess *godotnet.Session) {
	wasFull := HasPlayers()
	slot := pb.PongSlot_PONG_SLOT_SPECTATOR
	if match.leftID.CompareAndSwap(0, uint32(sess.ID)) {
		slot = pb.PongSlot_PONG_SLOT_LEFT
	} else if match.rightID.CompareAndSwap(0, uint32(sess.ID)) {
		slot = pb.PongSlot_PONG_SLOT_RIGHT
	}
	if !wasFull && HasPlayers() {
		resetMatch()
	}
	log.Printf("pong: assigned player %d -> %s (leftID=%d, rightID=%d, serving=%s)",
		sess.ID, slot.String(), match.leftID.Load(), match.rightID.Load(), match.servingSlot.String())
	tc.SendTCP(sess.ID, &pb.ServerMessage{
		Body: &pb.ServerMessage_PongAssigned{
			PongAssigned: &pb.PongAssigned{Slot: slot},
		},
	})
}

// resetMatch zeroes score, recenters paddles, and hands serve to LEFT
// so the next match feels like a fresh game.
func resetMatch() {
	match.leftScore = 0
	match.rightScore = 0
	match.leftPaddleY = 0.5
	match.rightPaddleY = 0.5
	match.servingSlot = pb.PongSlot_PONG_SLOT_LEFT
	pinBallToServer()
}

// pinBallToServer parks the ball next to the serving paddle with
// zero velocity. Called once per tick while servingSlot is set, so
// the ball tracks the paddle's vertical position as it moves.
func pinBallToServer() {
	switch match.servingSlot {
	case pb.PongSlot_PONG_SLOT_LEFT:
		match.ballX = serveBallOffsetX
		match.ballY = match.leftPaddleY
	case pb.PongSlot_PONG_SLOT_RIGHT:
		match.ballX = arenaWidth - serveBallOffsetX
		match.ballY = match.rightPaddleY
	}
	match.ballVX = 0
	match.ballVY = 0
}

// HandleServe is registered via srv.HandleClient(&pb.PongServe{}, ...).
// Validates that the requesting session actually holds the serve and
// then launches the ball toward the opposite paddle.
func HandleServe(_ godotnet.TickCtx, sess *godotnet.Session, _ proto.Message) {
	var requesterSlot pb.PongSlot
	switch uint32(sess.ID) {
	case match.leftID.Load():
		requesterSlot = pb.PongSlot_PONG_SLOT_LEFT
	case match.rightID.Load():
		requesterSlot = pb.PongSlot_PONG_SLOT_RIGHT
	default:
		return // spectator / unknown — silently drop
	}
	if match.servingSlot != requesterSlot {
		return // not your serve
	}
	direction := float32(1)
	if requesterSlot == pb.PongSlot_PONG_SLOT_RIGHT {
		direction = -1
	}
	match.ballVX = ballSpeedX * direction
	match.ballVY = ballSpeedY
	match.servingSlot = pb.PongSlot_PONG_SLOT_UNSPECIFIED
}

// HasPlayers returns true if either paddle slot is currently
// occupied. main.go checks this in OnTick to skip the ball
// simulation when the arena is empty.
func HasPlayers() bool {
	return match.leftID.Load() != 0 && match.rightID.Load() != 0
}

// Release frees the paddle slot when a player disconnects.
func Release(playerID godotnet.PlayerID) {
	id := uint32(playerID)
	match.leftID.CompareAndSwap(id, 0)
	match.rightID.CompareAndSwap(id, 0)
}

// HandlePaddleInput is registered via srv.HandleClient. Spectator
// inputs are ignored.
func HandlePaddleInput(_ godotnet.TickCtx, sess *godotnet.Session, msg proto.Message) {
	input, ok := msg.(*pb.PaddleInput)
	if !ok {
		return
	}
	v := clamp(input.GetYVelocity(), -1, 1)
	switch uint32(sess.ID) {
	case match.leftID.Load():
		match.leftInput = v
	case match.rightID.Load():
		match.rightInput = v
	}
}

// Tick is registered via srv.OnTick. Advances paddles + (when not
// being served) the ball, broadcasts PongState every tick, and on a
// goal: increments score, hands serve to the player who got scored
// on, broadcasts PongScore over TCP.
func Tick(tc godotnet.TickCtx) {
	match.tickCounter++

	// dt assumes 20Hz (default godotnet TickRate). If the tick rate
	// changes, the demo will run faster/slower — fine for v0.1 demo
	// purposes; not deriving it from tc.Now() to keep this readable.
	const dt float32 = 0.05

	// Paddles move regardless of serve state — players can position
	// themselves before launching.
	match.leftPaddleY = clamp(match.leftPaddleY+match.leftInput*paddleSpeed*dt, paddleHeight/2, arenaHeight-paddleHeight/2)
	match.rightPaddleY = clamp(match.rightPaddleY+match.rightInput*paddleSpeed*dt, paddleHeight/2, arenaHeight-paddleHeight/2)

	if match.servingSlot != pb.PongSlot_PONG_SLOT_UNSPECIFIED {
		// Ball held by serving paddle — pin it and skip physics.
		// Pinned position tracks the paddle's current Y so moving
		// the paddle visibly drags the ball with it.
		pinBallToServer()
	} else {
		// Normal ball physics.
		match.ballX += match.ballVX * dt
		match.ballY += match.ballVY * dt

		// Top/bottom wall bounce.
		if match.ballY <= 0 {
			match.ballY = 0
			match.ballVY = -match.ballVY
		} else if match.ballY >= arenaHeight {
			match.ballY = arenaHeight
			match.ballVY = -match.ballVY
		}

		// Paddle collision / goal.
		if match.ballX <= 0 {
			if abs(match.ballY-match.leftPaddleY) <= paddleHeight/2 {
				match.ballX = 0
				match.ballVX = -match.ballVX
			} else {
				// LEFT got scored on → LEFT serves next.
				match.rightScore++
				match.servingSlot = pb.PongSlot_PONG_SLOT_LEFT
				pinBallToServer()
				broadcastScore(tc)
			}
		} else if match.ballX >= arenaWidth {
			if abs(match.ballY-match.rightPaddleY) <= paddleHeight/2 {
				match.ballX = arenaWidth
				match.ballVX = -match.ballVX
			} else {
				match.leftScore++
				match.servingSlot = pb.PongSlot_PONG_SLOT_RIGHT
				pinBallToServer()
				broadcastScore(tc)
			}
		}
	}

	tc.BroadcastUDP(&pb.ServerMessage{
		Body: &pb.ServerMessage_PongState{
			PongState: &pb.PongState{
				LeftPaddleY:  match.leftPaddleY,
				RightPaddleY: match.rightPaddleY,
				BallX:        match.ballX,
				BallY:        match.ballY,
				LeftScore:    match.leftScore,
				RightScore:   match.rightScore,
				ServingSlot:  match.servingSlot,
			},
		},
	})
}

func broadcastScore(tc godotnet.TickCtx) {
	tc.BroadcastTCP(&pb.ServerMessage{
		Body: &pb.ServerMessage_PongScore{
			PongScore: &pb.PongScore{Left: match.leftScore, Right: match.rightScore},
		},
	})
}

func clamp(v, lo, hi float32) float32 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func abs(v float32) float32 {
	if v < 0 {
		return -v
	}
	return v
}
