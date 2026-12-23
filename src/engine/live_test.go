package engine_test

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

// TestLiveBoard: a load test of live screens on the Fareline engine — the
// dispatch board's subscribers. A hundred dispatchers keep the board open
// (a live query, text/event-stream) while rides are booked five a second;
// every subscriber sees every ride, and the time from a booking's answer
// to its row on the boards is reported (p50, p95, max). The engine is
// FARELINE_ENGINE (a built engine or reasonrd), else built from the
// manifest (make tools); the model is pilot-model (make deps, or
// PILOT_MODEL); with REASONR_TEST_POSTGRES the engine runs on PostgreSQL,
// with FARELINE_CONFIG on the engine and stores of that file (an engine
// kind the binary has).
func TestLiveBoard(t *testing.T) {
	if testing.Short() {
		t.Skip("a load test")
	}
	const subscribers, rides, perSecond = 100, 50, 5
	model := filepath.Join(dep(t, "PILOT_MODEL", "pilot-model"), "src")
	dir := t.TempDir()
	bin := os.Getenv("FARELINE_ENGINE")
	if bin == "" {
		bin = filepath.Join(dir, "fareline-engine")
		if out, err := exec.Command("reasonr-build", "-f", "components.yaml", "-o", bin).CombinedOutput(); err != nil {
			t.Fatalf("reasonr-build (make tools): %v\n%s", err, out)
		}
	}
	addr := freeAddr(t)
	stores := "stores:\n  main: { type: memory }\n"
	if path := os.Getenv("FARELINE_CONFIG"); path != "" {
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		stores = strings.TrimRight(string(data), "\n") + "\n"
	} else if dsn := os.Getenv("REASONR_TEST_POSTGRES"); dsn != "" {
		t.Setenv("REASONR_DSN", pgSchema(t, dsn))
		stores = "engine: stateless\nstores:\n  main: { type: postgres, dsn_env: REASONR_DSN, tenancy: rls }\nanalytics: main\n"
	}
	cfg := filepath.Join(dir, "engine.live.yaml")
	if err := os.WriteFile(cfg, []byte(stores+fmt.Sprintf("state: main\ningress:\n  - { type: http, listen: %q }\n", addr)), 0o644); err != nil {
		t.Fatal(err)
	}
	var log strings.Builder
	cmd := exec.Command(bin, "--config", cfg, "--model", model, "--test")
	cmd.Stdout, cmd.Stderr = &log, &log
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		_ = cmd.Process.Signal(os.Interrupt)
		_ = cmd.Wait()
		if t.Failed() {
			t.Logf("the engine:\n%s", log.String())
		}
	}()
	base := "http://" + addr
	for deadline := time.Now().Add(20 * time.Second); ; time.Sleep(50 * time.Millisecond) {
		if status, _ := send(base, http.MethodPost, "/api/Pricing.RateCard/economy/Set",
			`{"baseFare":"3","perMile":"1.5","perMinute":"0.3","minimumFare":"8"}`); status == http.StatusOK {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the engine did not start")
		}
	}

	// The boards: each subscriber notes when a ride first shows on it.
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	type sighting struct {
		sub  int
		ride string
		at   time.Time
	}
	var mu sync.Mutex
	var seen []sighting
	var ready sync.WaitGroup
	ready.Add(subscribers)
	ids := make([]string, rides)
	for i := range ids {
		ids[i] = fmt.Sprintf("7a1b2c3d-0000-4000-8000-%012d", i+1)
	}
	for s := range subscribers {
		go func() {
			req, _ := http.NewRequestWithContext(ctx, http.MethodGet, base+"/api/Dispatch.Job/Board?size=100", nil)
			req.Header.Set("Authorization", "Test role=admin")
			req.Header.Set("Accept", "text/event-stream")
			resp, err := http.DefaultClient.Do(req)
			if err != nil {
				ready.Done()
				return
			}
			defer resp.Body.Close()
			got := map[string]bool{}
			first := true
			sc := bufio.NewScanner(resp.Body)
			sc.Buffer(make([]byte, 1<<20), 16<<20)
			for sc.Scan() {
				data, ok := strings.CutPrefix(sc.Text(), "data:")
				if !ok {
					continue
				}
				if first {
					first = false
					ready.Done()
				}
				now := time.Now()
				for _, id := range ids {
					if !got[id] && strings.Contains(data, id) {
						got[id] = true
						mu.Lock()
						seen = append(seen, sighting{s, id, now})
						mu.Unlock()
					}
				}
			}
		}()
	}
	ready.Wait()

	// The bookings, five a second.
	booked := map[string]time.Time{}
	tick := time.NewTicker(time.Second / perSecond)
	defer tick.Stop()
	for i, id := range ids {
		<-tick.C
		status, body := send(base, http.MethodPost, "/api/Booking.Ride/"+id+"/Book", fmt.Sprintf(
			`{"riderName":"Rider %d","riderPhone":"+1512555%04d","pickupAddress":"Capitol","dropoffAddress":"Airport","vehicleClass":"economy"}`, i, i))
		if status != http.StatusOK {
			t.Fatalf("Book %d: %d %s", i, status, body)
		}
		booked[id] = time.Now()
	}

	want := subscribers * rides
	deadline := time.Now().Add(30 * time.Second)
	for {
		mu.Lock()
		n := len(seen)
		mu.Unlock()
		if n == want {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("%d of %d rides shown on the boards in 30 s", n, want)
		}
		time.Sleep(100 * time.Millisecond)
	}
	var lat []time.Duration
	for _, s := range seen {
		lat = append(lat, max(s.at.Sub(booked[s.ride]), 0))
	}
	slices.Sort(lat)
	p := func(q float64) time.Duration { return lat[int(q*float64(len(lat)-1))] }
	t.Logf("%d subscribers, %d rides at %d/s: a ride on the boards after p50 %s, p95 %s, max %s",
		subscribers, rides, perSecond, p(0.5).Round(time.Millisecond), p(0.95).Round(time.Millisecond), lat[len(lat)-1].Round(time.Millisecond))
	if p(0.95) > 3*time.Second {
		t.Errorf("p95 %s: a booking reaches the boards in 3 s at most", p(0.95))
	}
}

// send calls the engine's API as an administrator.
func send(base, method, path, body string) (int, string) {
	req, _ := http.NewRequest(method, base+path, strings.NewReader(body))
	req.Header.Set("Authorization", "Test role=admin")
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return 0, err.Error()
	}
	defer resp.Body.Close()
	out, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(out)
}
