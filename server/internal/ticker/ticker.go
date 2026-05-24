// Package ticker implements the stock-ticker demo on top of
// godotnet/sub. A fixed list of symbols runs a random-walk price
// simulation in OnTick; subscribers get StockTick messages for the
// symbols they've subscribed to (and only those).
//
// Wire the OnDisconnect callback to ticker.HandleDisconnect so the
// sub.Manager doesn't leak per-disconnected-player subscriptions.
package ticker

import (
	"math/rand"

	"google.golang.org/protobuf/proto"

	"github.com/jordanstites/godotnet"
	"github.com/jordanstites/godotnet/sub"
	pb "github.com/jordanstites/godotnet-demos/server/pb"
)

const publishEveryNTicks = 10 // ~500ms at the default 20Hz tick rate.

// Symbols is the static set of stocks the demo simulates. Topic
// names are derived as "stock:" + symbol.
var Symbols = []string{"AAPL", "MSFT", "GOOG", "NVDA", "META", "TSLA"}

type stock struct {
	symbol string
	price  float64
}

var (
	subMgr       = sub.New()
	stocks       []*stock
	tickCounter  uint64
	rng          = rand.New(rand.NewSource(1)) // deterministic for demo predictability
)

func init() {
	stocks = make([]*stock, 0, len(Symbols))
	for _, sym := range Symbols {
		stocks = append(stocks, &stock{symbol: sym, price: 100 + rng.Float64()*200})
	}
}

// Manager exposes the sub.Manager to other packages (mainly the
// OnDisconnect cleanup in main.go).
func Manager() *sub.Manager { return subMgr }

// HandleSubscribe is registered via srv.HandleClient. Adds the
// player to the named topic's subscriber set.
func HandleSubscribe(_ godotnet.TickCtx, sess *godotnet.Session, msg proto.Message) {
	req, ok := msg.(*pb.SubscribeTopic)
	if !ok || req.GetTopic() == "" {
		return
	}
	subMgr.Subscribe(sess.ID, sub.Topic(req.GetTopic()))
}

// HandleUnsubscribe is registered via srv.HandleClient.
func HandleUnsubscribe(_ godotnet.TickCtx, sess *godotnet.Session, msg proto.Message) {
	req, ok := msg.(*pb.UnsubscribeTopic)
	if !ok || req.GetTopic() == "" {
		return
	}
	subMgr.Unsubscribe(sess.ID, sub.Topic(req.GetTopic()))
}

// HandleDisconnect must be called from the user's OnDisconnect so
// the sub.Manager doesn't accumulate stale subscribers.
func HandleDisconnect(playerID godotnet.PlayerID) {
	subMgr.UnsubscribeAll(playerID)
}

// Tick is called from the central srv.OnTick. Every N ticks it
// advances each stock's price and publishes a StockTick to that
// stock's topic — only subscribers receive the message.
func Tick(tc godotnet.TickCtx) {
	tickCounter++
	if tickCounter%publishEveryNTicks != 0 {
		return
	}
	for _, s := range stocks {
		oldPrice := s.price
		// Random walk: ±0.5% per tick, with a mild mean-reverting pull.
		drift := (150 - s.price) * 0.0002
		jitter := (rng.Float64() - 0.5) * 0.01 * s.price
		s.price = clamp(s.price+drift+jitter, 1, 10000)
		changePct := 0.0
		if oldPrice > 0 {
			changePct = (s.price - oldPrice) / oldPrice * 100
		}
		subMgr.Publish(tc, sub.Topic("stock:"+s.symbol), &pb.ServerMessage{
			Body: &pb.ServerMessage_StockTick{
				StockTick: &pb.StockTick{
					Symbol:    s.symbol,
					Price:     s.price,
					ChangePct: changePct,
				},
			},
		})
	}
}

// Avoid importing math just for one clamp.
func clamp(v, lo, hi float64) float64 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}
