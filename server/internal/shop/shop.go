// Package shop implements the RPC demo. Each player has a gold
// balance (seeded by OnAuth in package auth) and an inventory. The
// two RPC handlers list items + handle purchases atomically on the
// tick goroutine.
package shop

import (
	"errors"
	"fmt"

	"github.com/jordanstites/godotnet"
	"github.com/jordanstites/godotnet-demos/server/internal/auth"
	pb "github.com/jordanstites/godotnet-demos/server/pb"
)

// catalog is the demo's static inventory. In a real game this is a
// database table; here it lives in-process so the demo has no
// external dependencies.
var catalog = []*pb.Item{
	{Id: 1, Name: "Bronze dagger",      Price: 25},
	{Id: 2, Name: "Iron sword",         Price: 60},
	{Id: 3, Name: "Healing potion",     Price: 15},
	{Id: 4, Name: "Leather boots",      Price: 40},
	{Id: 5, Name: "Cloak of dexterity", Price: 90},
	{Id: 6, Name: "Diamond crown",      Price: 999},
}

// HandleListItems is registered via rpc.Register. Returns the
// catalog + the player's current gold.
func HandleListItems(_ godotnet.TickCtx, sess *godotnet.Session, _ *pb.ListItems) (*pb.ListItemsResponse, error) {
	p := auth.PlayerFrom(sess)
	if p == nil {
		return nil, errors.New("no player state")
	}
	return &pb.ListItemsResponse{
		Items: catalog,
		Gold:  p.Gold,
	}, nil
}

// HandleBuyItem is registered via rpc.Register. Validates gold,
// debits, appends to inventory. Errors surface to the client via the
// RpcResponse error envelope (handled by the library).
func HandleBuyItem(_ godotnet.TickCtx, sess *godotnet.Session, req *pb.BuyItem) (*pb.BuyItemResponse, error) {
	p := auth.PlayerFrom(sess)
	if p == nil {
		return nil, errors.New("no player state")
	}
	item := findItem(req.GetItemId())
	if item == nil {
		return nil, fmt.Errorf("unknown item id %d", req.GetItemId())
	}
	if p.Gold < item.GetPrice() {
		return nil, fmt.Errorf("not enough gold: have %d, need %d", p.Gold, item.GetPrice())
	}
	p.Gold -= item.GetPrice()
	p.Inventory = append(p.Inventory, item)
	return &pb.BuyItemResponse{
		NewGold: p.Gold,
		Item:    item,
	}, nil
}

func findItem(id uint32) *pb.Item {
	for _, it := range catalog {
		if it.GetId() == id {
			return it
		}
	}
	return nil
}
