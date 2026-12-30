package bar

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// RefreshEvery: burn collects only when asked, so the bar asks, but at most this often.
const RefreshEvery = 5 * time.Minute

// Client reads burn's API. Base is like http://server.tailc159c9.ts.net:8888, the name burn lets in.
type Client struct {
	Base string
	HTTP *http.Client
}

func NewClient(base string) *Client {
	return &Client{Base: strings.TrimRight(base, "/"), HTTP: &http.Client{}}
}

func (c *Client) do(ctx context.Context, method, path string, headers map[string]string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, c.Base+path, nil)
	if err != nil {
		return nil, err
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	return c.HTTP.Do(req)
}

func httpError(resp *http.Response) error {
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 300))
	return fmt.Errorf("burn answered %s %s", resp.Status, strings.TrimSpace(string(body)))
}

// Snapshot reads /api/snapshot.
func (c *Client) Snapshot(ctx context.Context) (*Snapshot, error) {
	resp, err := c.do(ctx, http.MethodGet, "/api/snapshot", nil)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, httpError(resp)
	}
	var snap Snapshot
	if err := json.NewDecoder(io.LimitReader(resp.Body, 4<<20)).Decode(&snap); err != nil {
		return nil, fmt.Errorf("burn's snapshot is not readable: %w", err)
	}
	return &snap, nil
}

// Refresh asks burn to collect again. burn wants an Origin that matches its Host.
func (c *Client) Refresh(ctx context.Context) error {
	u, err := url.Parse(c.Base)
	if err != nil {
		return err
	}
	resp, err := c.do(ctx, http.MethodPost, "/api/refresh", map[string]string{"Origin": u.Scheme + "://" + u.Host})
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return httpError(resp) // "A refresh is already running" is one of these, and harmless
	}
	io.Copy(io.Discard, io.LimitReader(resp.Body, 4<<20))
	return nil
}

// NeedsRefresh says whether the bar should ask burn to collect: the snapshot is old, and the last
// ask was more than RefreshEvery ago. With nothing read there is nothing to ask.
func NeedsRefresh(snap *Snapshot, lastAsk, now time.Time) bool {
	if snap == nil || now.Sub(lastAsk) < RefreshEvery {
		return false
	}
	gen, ok := parseTime(snap.GeneratedAt)
	return !ok || now.Sub(gen) > SnapshotStale
}
