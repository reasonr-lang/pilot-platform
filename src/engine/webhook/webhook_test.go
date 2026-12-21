package webhook

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/reasonr-lang/reasonr-engine/port"
	"github.com/reasonr-lang/reasonr-engine/port/porttest"
)

// receiver is an analytics service: it keeps what it got.
type receiver struct {
	mu     sync.Mutex
	got    []porttest.Received
	status int
}

func (rc *receiver) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	b, _ := io.ReadAll(r.Body)
	m := porttest.Received{Attributes: map[string]string{}, ContentType: r.Header.Get("Content-Type"), Data: b}
	for name, vs := range r.Header {
		if attr, ok := strings.CutPrefix(strings.ToLower(name), "ce-"); ok {
			m.Attributes[attr] = vs[0]
		}
	}
	m.Key = m.Attributes["subject"] // HTTP has no key: the order goes by the subject
	rc.mu.Lock()
	rc.got = append(rc.got, m)
	status := rc.status
	rc.mu.Unlock()
	w.WriteHeader(status)
}

func (rc *receiver) read(t *testing.T, n int) []porttest.Received {
	deadline := time.Now().Add(5 * time.Second)
	for {
		rc.mu.Lock()
		if len(rc.got) >= n {
			out := rc.got[:n]
			rc.got = rc.got[n:]
			rc.mu.Unlock()
			return out
		}
		rc.mu.Unlock()
		if time.Now().After(deadline) {
			t.Fatalf("got fewer than %d messages", n)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// TestPublish: the bus suite of the contract — messages go in order, the
// CloudEvents attributes are ce-* headers, the body is the data.
func TestPublish(t *testing.T) {
	porttest.RunPublisher(t, func(t *testing.T) (port.Publisher, func(*testing.T, int) []porttest.Received) {
		rc := &receiver{status: http.StatusAccepted}
		srv := httptest.NewServer(rc)
		t.Cleanup(srv.Close)
		return &Publisher{URL: srv.URL, Client: srv.Client()}, rc.read
	})
}

// TestUnavailable: a non-2xx answer is an error (the engine repeats the
// portion).
func TestUnavailable(t *testing.T) {
	srv := httptest.NewServer(&receiver{status: http.StatusServiceUnavailable})
	defer srv.Close()
	p := &Publisher{URL: srv.URL, Client: srv.Client()}
	msg := port.Message{Kind: port.MessageEvent, Tenant: "default", Type: "Order", Name: "placed", Data: []byte(`{}`),
		Attributes: []port.Attribute{{Name: "id", Value: "default/7/0"}}}
	if err := p.Publish(context.Background(), []port.Message{msg}); err == nil {
		t.Fatal("503 is not an error")
	}
}
