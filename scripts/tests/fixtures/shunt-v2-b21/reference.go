// Build inside the pinned Xray source module. No app config or production
// endpoint is read. Decode what the two CLI clients actually sent over gRPC.
package main

import (
	"context"
	"encoding/hex"
	"fmt"
	"net"
	"os"

	r "github.com/xtls/xray-core/app/router"
	c "github.com/xtls/xray-core/app/router/command"
	"google.golang.org/grpc"
	"google.golang.org/protobuf/encoding/protojson"
	"google.golang.org/protobuf/proto"
)

type sink struct {
	c.UnimplementedRoutingServiceServer
}

func emit(m proto.Message) {
	if len(m.ProtoReflect().GetUnknown()) != 0 {
		panic("unknown wire field")
	}
	b, err := protojson.Marshal(m)
	if err != nil {
		panic(err)
	}
	fmt.Println(string(b))
}

func (sink) AddRule(_ context.Context, a *c.AddRuleRequest) (*c.AddRuleResponse, error) {
	if a.Config.GetType() != "xray.app.router.Config" || a.ShouldAppend {
		return nil, fmt.Errorf("wrong AddRule envelope")
	}
	v := &r.Config{}
	if err := proto.Unmarshal(a.Config.Value, v); err != nil {
		return nil, err
	}
	emit(v)
	return &c.AddRuleResponse{}, nil
}
func (sink) TestRoute(_ context.Context, a *c.TestRouteRequest) (*c.RoutingContext, error) {
	emit(a)
	return &c.RoutingContext{OutboundTag: "probe"}, nil
}
func main() {
	if len(os.Args) == 2 {
		b, err := hex.DecodeString(os.Args[1])
		if err != nil {
			panic(err)
		}
		v := &r.Config{}
		if err := proto.Unmarshal(b, v); err != nil {
			panic(err)
		}
		emit(v)
		return
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	g := grpc.NewServer()
	c.RegisterRoutingServiceServer(g, sink{})
	fmt.Println(l.Addr())
	if err := g.Serve(l); err != nil {
		panic(err)
	}
}
