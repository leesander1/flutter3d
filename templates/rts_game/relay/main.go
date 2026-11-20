// Command relay is the RTS Game PvP relay: a tiny WebSocket server that pairs
// players by room code and forwards messages between them.
//
// It runs no game logic. One player's app hosts the match (it paces the
// lockstep ticks); the relay only lets devices on different networks reach
// each other.
//
// Protocol (text frames, JSON):
//
//	GET /ws?create=1    host:  <- {"op":"ROOM","code":"ABCD"}
//	GET /ws?room=ABCD   guest: <- {"op":"JOINED","peer":1}
//	                    host:  <- {"op":"PEER","peer":1}
//	guest -> any JSON   host:  <- {"op":"FROM","peer":1,"msg":<that JSON>}
//	host -> {"to":1,"msg":<JSON>}   guest 1 gets <JSON> (to -1: every guest)
//	guest leaves        host:  <- {"op":"LEFT","peer":1}
//	host leaves         guests <- {"op":"CLOSED"}, room is gone
//	unknown room        guest: <- {"op":"ERROR","error":"..."}
//
// GET /healthz answers "ok".
//
// Run:  go run . [-addr :8787]   (or PORT=8787)
package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"math/big"
	"net/http"
	"os"
	"sync"
	"time"

	"github.com/coder/websocket"
)

const (
	maxMessage   = 8 << 20 // a full game state is ~250 KB
	maxRooms     = 1000
	maxGuests    = 7
	codeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ" // no I or O
	sendTimeout  = 10 * time.Second
	sendBuffer   = 512
)

type conn struct {
	ws   *websocket.Conn
	out  chan []byte
	done chan struct{}
	once sync.Once
}

func newConn(ws *websocket.Conn) *conn {
	return &conn{ws: ws, out: make(chan []byte, sendBuffer), done: make(chan struct{})}
}

// send queues a frame; a peer that cannot keep up is dropped.
func (c *conn) send(b []byte) {
	select {
	case c.out <- b:
	case <-c.done:
	default:
		c.close(websocket.StatusPolicyViolation, "too slow")
	}
}

func (c *conn) close(code websocket.StatusCode, why string) {
	c.once.Do(func() {
		close(c.done)
		c.ws.Close(code, why)
	})
}

func (c *conn) writeLoop(ctx context.Context) {
	for {
		select {
		case b := <-c.out:
			wctx, cancel := context.WithTimeout(ctx, sendTimeout)
			err := c.ws.Write(wctx, websocket.MessageText, b)
			cancel()
			if err != nil {
				c.close(websocket.StatusGoingAway, "write failed")
				return
			}
		case <-c.done:
			return
		case <-ctx.Done():
			return
		}
	}
}

type room struct {
	code   string
	host   *conn
	mu     sync.Mutex
	guests map[int]*conn
	next   int
}

type relay struct {
	mu    sync.Mutex
	rooms map[string]*room
}

func newRelay() *relay { return &relay{rooms: map[string]*room{}} }

func (r *relay) newRoom(host *conn) (*room, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(r.rooms) >= maxRooms {
		return nil, fmt.Errorf("server full")
	}
	for {
		code := make([]byte, 4)
		for i := range code {
			n, err := rand.Int(rand.Reader, big.NewInt(int64(len(codeAlphabet))))
			if err != nil {
				return nil, err
			}
			code[i] = codeAlphabet[n.Int64()]
		}
		if _, taken := r.rooms[string(code)]; !taken {
			rm := &room{code: string(code), host: host, guests: map[int]*conn{}, next: 1}
			r.rooms[rm.code] = rm
			return rm, nil
		}
	}
}

func (r *relay) room(code string) *room {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.rooms[code]
}

func (r *relay) drop(rm *room) {
	r.mu.Lock()
	delete(r.rooms, rm.code)
	r.mu.Unlock()
}

func mustJSON(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return b
}

func (r *relay) serveWS(w http.ResponseWriter, req *http.Request) {
	ws, err := websocket.Accept(w, req, &websocket.AcceptOptions{
		// The game is served from anywhere (web build, native apps).
		InsecureSkipVerify: true,
	})
	if err != nil {
		return
	}
	ws.SetReadLimit(maxMessage)
	c := newConn(ws)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go c.writeLoop(ctx)

	q := req.URL.Query()
	if q.Get("create") != "" {
		r.host(ctx, c)
	} else {
		r.guest(ctx, c, q.Get("room"))
	}
	// Let queued frames (an ERROR, a CLOSED) go out before closing.
	time.Sleep(100 * time.Millisecond)
	c.close(websocket.StatusNormalClosure, "")
}

func (r *relay) host(ctx context.Context, c *conn) {
	rm, err := r.newRoom(c)
	if err != nil {
		c.send(mustJSON(map[string]any{"op": "ERROR", "error": err.Error()}))
		return
	}
	log.Printf("room %s opened", rm.code)
	c.send(mustJSON(map[string]any{"op": "ROOM", "code": rm.code}))
	defer func() {
		r.drop(rm)
		rm.mu.Lock()
		for _, g := range rm.guests {
			g.send([]byte(`{"op":"CLOSED"}`))
		}
		rm.mu.Unlock()
		log.Printf("room %s closed", rm.code)
	}()
	for {
		_, b, err := c.ws.Read(ctx)
		if err != nil {
			return
		}
		var m struct {
			To  int             `json:"to"`
			Msg json.RawMessage `json:"msg"`
		}
		if json.Unmarshal(b, &m) != nil || len(m.Msg) == 0 {
			continue
		}
		rm.mu.Lock()
		if m.To < 0 {
			for _, g := range rm.guests {
				g.send(m.Msg)
			}
		} else if g := rm.guests[m.To]; g != nil {
			g.send(m.Msg)
		}
		rm.mu.Unlock()
	}
}

func (r *relay) guest(ctx context.Context, c *conn, code string) {
	rm := r.room(code)
	if rm == nil {
		c.send(mustJSON(map[string]any{"op": "ERROR", "error": "no match with code " + code}))
		return
	}
	rm.mu.Lock()
	if len(rm.guests) >= maxGuests {
		rm.mu.Unlock()
		c.send(mustJSON(map[string]any{"op": "ERROR", "error": "that match is full"}))
		return
	}
	id := rm.next
	rm.next++
	rm.guests[id] = c
	rm.mu.Unlock()
	c.send(mustJSON(map[string]any{"op": "JOINED", "peer": id}))
	rm.host.send(mustJSON(map[string]any{"op": "PEER", "peer": id}))
	defer func() {
		rm.mu.Lock()
		delete(rm.guests, id)
		rm.mu.Unlock()
		rm.host.send(mustJSON(map[string]any{"op": "LEFT", "peer": id}))
	}()
	prefix := []byte(fmt.Sprintf(`{"op":"FROM","peer":%d,"msg":`, id))
	for {
		_, b, err := c.ws.Read(ctx)
		if err != nil {
			return
		}
		select {
		case <-rm.host.done:
			c.send([]byte(`{"op":"CLOSED"}`))
			return
		default:
		}
		if !json.Valid(b) {
			continue
		}
		frame := make([]byte, 0, len(prefix)+len(b)+1)
		frame = append(append(append(frame, prefix...), b...), '}')
		rm.host.send(frame)
	}
}

func main() {
	addr := flag.String("addr", "", "listen address (default :$PORT or :8787)")
	flag.Parse()
	if *addr == "" {
		port := os.Getenv("PORT")
		if port == "" {
			port = "8787"
		}
		*addr = ":" + port
	}
	r := newRelay()
	mux := http.NewServeMux()
	mux.HandleFunc("/ws", r.serveWS)
	mux.HandleFunc("/healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Write([]byte("ok"))
	})
	log.Printf("rts_game relay listening on %s", *addr)
	log.Fatal(http.ListenAndServe(*addr, mux))
}
