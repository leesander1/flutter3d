package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func dial(t *testing.T, ctx context.Context, url string) *websocket.Conn {
	t.Helper()
	ws, _, err := websocket.Dial(ctx, url, nil)
	if err != nil {
		t.Fatal(err)
	}
	ws.SetReadLimit(maxMessage)
	return ws
}

func read(t *testing.T, ctx context.Context, ws *websocket.Conn) map[string]any {
	t.Helper()
	_, b, err := ws.Read(ctx)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		t.Fatalf("%s: %v", b, err)
	}
	return m
}

func TestRoomFlow(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/ws", newRelay().serveWS)
	srv := httptest.NewServer(mux)
	defer srv.Close()
	base := "ws" + strings.TrimPrefix(srv.URL, "http") + "/ws"
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	host := dial(t, ctx, base+"?create=1")
	room := read(t, ctx, host)
	code, _ := room["code"].(string)
	if room["op"] != "ROOM" || len(code) != 4 {
		t.Fatalf("room: %v", room)
	}

	bad := dial(t, ctx, base+"?room=ZZZZ")
	if m := read(t, ctx, bad); m["op"] != "ERROR" {
		t.Fatalf("unknown room: %v", m)
	}

	guest := dial(t, ctx, base+"?room="+code)
	if m := read(t, ctx, guest); m["op"] != "JOINED" || m["peer"] != 1.0 {
		t.Fatalf("joined: %v", m)
	}
	if m := read(t, ctx, host); m["op"] != "PEER" || m["peer"] != 1.0 {
		t.Fatalf("peer: %v", m)
	}

	// Guest -> host, wrapped with the sender.
	guest.Write(ctx, websocket.MessageText, []byte(`{"op":"INPUT","x":3}`))
	m := read(t, ctx, host)
	inner, _ := m["msg"].(map[string]any)
	if m["op"] != "FROM" || m["peer"] != 1.0 || inner["x"] != 3.0 {
		t.Fatalf("from: %v", m)
	}

	// Host -> every guest, unwrapped.
	host.Write(ctx, websocket.MessageText, []byte(`{"to":-1,"msg":{"op":"TURN","t":7}}`))
	if m := read(t, ctx, guest); m["op"] != "TURN" || m["t"] != 7.0 {
		t.Fatalf("turn: %v", m)
	}

	// The host leaving closes the room for its guests.
	host.Close(websocket.StatusNormalClosure, "")
	if m := read(t, ctx, guest); m["op"] != "CLOSED" {
		t.Fatalf("closed: %v", m)
	}
}
