// Package webhook is the Fareline engine's own adapter: the webhook event bus.
// Each event and notification of the model is a POST to the analytics
// service address in the CloudEvents 1.0 format (HTTP, binary mode): the
// attributes are ce-* headers, the body is the arguments in canonical JSON.
// The engine build plugs it in (cmd/fareline-engine):
//
//	events: audit
//	bus: { type: webhook, url: http://analytics:8091/events, timeout: 5s }
package webhook

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/reasonr-lang/reasonr-engine/port"
	"github.com/reasonr-lang/reasonr-engine/port/registry"
)

func init() {
	registry.RegisterPublisher("webhook", func(n *port.Node, _ registry.Deps) (port.Publisher, error) {
		if err := n.Only("type", "url", "timeout", "notifications"); err != nil {
			return nil, err
		}
		url, err := n.String("url", "")
		if err != nil || url == "" {
			return nil, fmt.Errorf("bus webhook: set url")
		}
		timeout, err := n.Duration("timeout", 5*time.Second)
		if err != nil {
			return nil, err
		}
		return &Publisher{URL: url, Client: &http.Client{Timeout: timeout}}, nil
	})
}

// Publisher sends bus messages one by one, in order: this keeps the order
// of one entity's events. A non-2xx answer repeats the whole portion (the
// recipient drops repeats by ce-id).
type Publisher struct {
	URL    string
	Client *http.Client
}

var _ port.Publisher = (*Publisher)(nil)

func (p *Publisher) Publish(ctx context.Context, msgs []port.Message) error {
	for i := range msgs {
		if err := p.send(ctx, &msgs[i]); err != nil {
			return err
		}
	}
	return nil
}

func (p *Publisher) send(ctx context.Context, m *port.Message) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, p.URL, bytes.NewReader(m.Data))
	if err != nil {
		return fmt.Errorf("%w: %v", port.ErrPermanent, err)
	}
	for _, a := range m.Headers("ce-") {
		req.Header.Set(a.Name, a.Value)
	}
	resp, err := p.Client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return fmt.Errorf("webhook %s: %d %s", p.URL, resp.StatusCode, strings.TrimSpace(string(body)))
	}
	return nil
}
