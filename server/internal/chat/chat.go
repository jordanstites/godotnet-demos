// Package chat implements the global-chat demo: every ChatMessage
// is broadcast to all connected players, tagged with the sender's
// server-known username.
package chat

import (
	"google.golang.org/protobuf/proto"

	"github.com/jordanstites/godotnet"
	"github.com/jordanstites/godotnet-demos/server/internal/auth"
	pb "github.com/jordanstites/godotnet-demos/server/pb"
)

// HandleChat is registered via srv.HandleClient(&pb.ChatMessage{}, ...).
// Filled in during the chat-demo milestone.
func HandleChat(tc godotnet.TickCtx, sess *godotnet.Session, msg proto.Message) {
	chat, ok := msg.(*pb.ChatMessage)
	if !ok || chat.GetBody() == "" {
		return
	}
	p := auth.PlayerFrom(sess)
	if p == nil {
		return
	}
	tc.BroadcastTCP(&pb.ServerMessage{
		Body: &pb.ServerMessage_ChatBroadcast{
			ChatBroadcast: &pb.ChatBroadcast{
				FromUsername: p.Username,
				Body:         chat.GetBody(),
			},
		},
	})
}
