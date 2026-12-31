package bar

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// A synthetic snapshot in the shape of burn's /api/snapshot: Claude (weekly, partial), Codex (one
// weekly bucket) and Neon (the shared Gemini limits). No real account data.
const snapshotJSON = `{
  "schemaVersion": 1, "generatedAt": "2026-12-27T16:50:00Z",
  "summary": {"ok": 2, "partial": 1, "error": 0},
  "agents": [
    {"id": "claude", "name": "Claude", "status": "partial",
     "limits": [
       {"name": "weekly_all", "group": "weekly", "scope": null, "usedPercent": 2, "remainingPercent": 98.0, "resetsAt": "2027-01-03T10:00:00+00:00", "active": true, "severity": "normal"},
       {"name": "weekly_scoped", "group": "weekly", "scope": "Fable", "usedPercent": 0, "remainingPercent": 100.0, "resetsAt": "2027-01-03T10:00:00+00:00", "active": false, "severity": "normal"}],
     "errors": [], "warnings": ["Claude local usage statistics are unavailable"], "source": {"freshAt": null}},
    {"id": "codex", "name": "Codex", "status": "ok",
     "limits": [{"name": "codex", "group": "primary", "scope": "codex", "usedPercent": 24, "remainingPercent": 76.0, "windowMinutes": 10080, "resetsAt": "2027-01-02T22:28:55Z", "active": true, "severity": "normal"}],
     "errors": [], "warnings": [], "source": {"freshAt": "2026-12-27T16:49:30Z"}},
    {"id": "neon", "name": "Gemini Neon", "status": "ok",
     "limits": [
       {"name": "weekly_gemini_models", "group": "weekly", "scope": "Shared Gemini limits", "usedPercent": 0, "remainingPercent": 100.0, "windowMinutes": 10080, "resetsAt": "2027-01-03T16:40:47Z", "active": true, "severity": "normal"},
       {"name": "5h_gemini_models", "group": "5h", "scope": "Shared Gemini limits", "usedPercent": 0, "remainingPercent": 100.0, "windowMinutes": 300, "resetsAt": null, "active": true, "severity": "normal"}],
     "errors": [], "warnings": [], "source": {"freshAt": "2026-12-27T16:48:38Z"}}
  ]}`

var now = time.Date(2026, 12, 27, 16, 51, 0, 0, time.UTC)

func load(t *testing.T) *Snapshot {
	t.Helper()
	var s Snapshot
	if err := json.Unmarshal([]byte(snapshotJSON), &s); err != nil {
		t.Fatal(err)
	}
	return &s
}

func texts(m Model) []string {
	var out []string
	for _, i := range m.Items {
		out = append(out, i.Text)
	}
	return out
}

func has(t *testing.T, m Model, want string) {
	t.Helper()
	for _, s := range texts(m) {
		if strings.Contains(s, want) {
			return
		}
	}
	t.Errorf("no menu line contains %q in:\n%s", want, strings.Join(texts(m), "\n"))
}

func lacks(t *testing.T, m Model, bad string) {
	t.Helper()
	for _, s := range texts(m) {
		if strings.Contains(s, bad) {
			t.Errorf("menu line %q should not contain %q", s, bad)
		}
	}
}

func TestFreshSnapshotTitleAndEveryLimitInTheMenu(t *testing.T) {
	m := Build(load(t), nil, now, now)
	if m.Title != "N 100 · C 98 · X 76" {
		t.Errorf("title = %q", m.Title)
	}
	for _, want := range []string{
		"Updated 4:50 PM",
		"Claude — partial",
		"Weekly All — 98% left · resets in 6d 17h",
		"Fable — 100% left · resets in 6d 17h", // inactive, but still listed: every limit is in the menu
		"Codex · 7d — 76% left · resets in 6d 5h",
		"Gemini Neon — ok",
		"Shared Gemini Limits · 7d — 100% left · resets in 6d 23h",
		"Shared Gemini Limits · 5h — 100% left · no reset window",
		"⚠ Claude local usage statistics are unavailable",
		"Open dashboard", "Refresh now",
	} {
		has(t, m, want)
	}
	lacks(t, m, "old")
}

func TestInactiveLimitDoesNotCountTowardTheTitle(t *testing.T) {
	s := load(t)
	s.Agents[0].Limits[1].RemainingPercent = f(3) // the inactive one is low, the live one is not
	if got := Build(s, nil, now, now).Title; !strings.Contains(got, "C 98 ") {
		t.Errorf("title = %q", got)
	}
}

func f(v float64) *float64 { return &v }

func TestLowestLiveLimitWinsAndBlockedIsMarked(t *testing.T) {
	s := load(t)
	s.Agents[2].Limits[1].RemainingPercent = f(0)
	s.Agents[2].Limits[1].Severity = "blocked"
	m := Build(s, nil, now, now)
	if !strings.Contains(m.Title, "N 0!") {
		t.Errorf("title = %q", m.Title)
	}
	has(t, m, "Shared Gemini Limits · 5h — 0% left · no reset window · blocked")
}

func TestFiguresRoundDownAndTinyShowsAsUnderOne(t *testing.T) {
	for in, want := range map[float64]string{100: "100", 99.6: "99", 76.0: "76", 0.4: "<1", 0: "0"} {
		if got := percent(in); got != want {
			t.Errorf("percent(%v) = %q, want %q", in, got, want)
		}
	}
}

func TestAgentThatFailedShowsBangAndItsReason(t *testing.T) {
	s := load(t)
	s.Agents[2].Status = "error"
	s.Agents[2].Limits = nil
	s.Agents[2].Errors = []string{"no quota file from studio: is its collector running, and is agy signed in there?"}
	m := Build(s, nil, now, now)
	if !strings.Contains(m.Title, "N !") {
		t.Errorf("title = %q", m.Title)
	}
	has(t, m, "Gemini Neon — unavailable")
	has(t, m, "No limits reported")
	has(t, m, "✕ no quota file from studio")
}

func TestAgentWithoutAFigureShowsDashNotZero(t *testing.T) {
	s := load(t)
	s.Agents[1].Limits[0].RemainingPercent, s.Agents[1].Limits[0].UsedPercent = nil, nil
	m := Build(s, nil, now, now)
	if !strings.Contains(m.Title, "X —") || strings.Contains(m.Title, "X 0") {
		t.Errorf("title = %q", m.Title)
	}
	has(t, m, "Codex · 7d — no figure")
}

func TestOldSnapshotMarksEveryFigureAndSaysSo(t *testing.T) {
	later := now.Add(20 * time.Minute)
	m := Build(load(t), nil, later, later)
	if m.Title != "N 100? · C 98? · X 76?" {
		t.Errorf("title = %q", m.Title)
	}
	has(t, m, "Old data: updated 4:50 PM, 21 min ago")
	has(t, m, "Weekly All — 98% left · resets in 6d 16h · old")
}

func TestOneAgentsOldDataMarksOnlyThatAgent(t *testing.T) {
	s := load(t)
	s.Agents[2].Source.FreshAt = "2026-12-27T15:50:00Z" // Neon's file is an hour old, burn's snapshot is fresh
	m := Build(s, nil, now, now)
	if m.Title != "N 100? · C 98 · X 76" {
		t.Errorf("title = %q", m.Title)
	}
	has(t, m, "⚠ Gemini Neon's data is 1 h 1 min old")
}

func TestLimitPastItsResetIsNotShownAsCurrent(t *testing.T) {
	s := load(t)
	s.Agents[1].Limits[0].ResetsAt = "2026-12-27T16:00:00Z"
	m := Build(s, nil, now, now)
	if !strings.Contains(m.Title, "X —?") {
		t.Errorf("title = %q", m.Title)
	}
	has(t, m, "Codex · 7d — 76% left · reset passed, awaiting refresh")
}

func TestUnreachableBurnShowsNoFigures(t *testing.T) {
	m := Build(nil, errors.New("Get \"http://server:8888/api/snapshot\": dial tcp: i/o timeout"), now.Add(-12*time.Minute), now)
	if m.Title != "burn ⚠" {
		t.Errorf("title = %q", m.Title)
	}
	has(t, m, "burn is unreachable: Get")
	has(t, m, "Last snapshot 12 min ago: its figures are hidden because they are old")
	lacks(t, m, "% left")
	if m.Items[len(m.Items)-1].Action != "refresh" {
		t.Errorf("last item: %+v", m.Items[len(m.Items)-1])
	}
	first := Build(nil, errors.New("refused"), time.Time{}, now)
	has(t, first, "No snapshot has arrived yet")
}

func TestUnreadableTimeIsOld(t *testing.T) {
	s := load(t)
	s.GeneratedAt = "yesterday"
	m := Build(s, nil, now, now)
	has(t, m, "Old data: the snapshot has no readable time")
	if !strings.Contains(m.Title, "C 98?") {
		t.Errorf("title = %q", m.Title)
	}
}

func TestNoAgentsAtAll(t *testing.T) {
	if got := Build(&Snapshot{GeneratedAt: "2026-12-27T16:50:00Z"}, nil, now, now).Title; got != "burn —" {
		t.Errorf("title = %q", got)
	}
}

func TestUntilAndWindowLabels(t *testing.T) {
	cases := map[time.Duration]string{-time.Minute: "now", 30 * time.Second: "1m", 12 * time.Minute: "12m", 4*time.Hour + 59*time.Minute: "4h 59m", 6*24*time.Hour + 17*time.Hour: "6d 17h"}
	for d, want := range cases {
		if got := until(now.Add(d), now); got != want {
			t.Errorf("until(+%v) = %q, want %q", d, got, want)
		}
	}
	for m, want := range map[float64]string{300: "5h", 10080: "7d", 45: "45m"} {
		if got := windowLabel(m); got != want {
			t.Errorf("windowLabel(%v) = %q, want %q", m, got, want)
		}
	}
}

func TestClientReadsSnapshotAndExplainsFailures(t *testing.T) {
	var refreshOrigin, refreshHost string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/api/snapshot" && r.Header.Get("X-Fail") == "":
			w.Write([]byte(snapshotJSON))
		case r.URL.Path == "/api/refresh" && r.Method == http.MethodPost:
			refreshOrigin, refreshHost = r.Header.Get("Origin"), r.Host
			w.WriteHeader(http.StatusOK)
			w.Write([]byte(`{}`))
		default:
			w.WriteHeader(http.StatusForbidden)
			w.Write([]byte(`{"error": "Invalid Host"}`))
		}
	}))
	defer srv.Close()
	c := NewClient(srv.URL + "/")
	snap, err := c.Snapshot(context.Background())
	if err != nil || len(snap.Agents) != 3 {
		t.Fatalf("snapshot: %v %+v", err, snap)
	}
	if err := c.Refresh(context.Background()); err != nil {
		t.Fatal(err)
	}
	if refreshOrigin != "http://"+refreshHost {
		t.Errorf("Origin %q does not match Host %q", refreshOrigin, refreshHost)
	}
	bad := NewClient(srv.URL + "/nothing")
	if _, err := bad.Snapshot(context.Background()); err == nil || !strings.Contains(err.Error(), "403") {
		t.Errorf("want a 403 explained, got %v", err)
	}
	broken := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("<html>")) }))
	defer broken.Close()
	if _, err := NewClient(broken.URL).Snapshot(context.Background()); err == nil || !strings.Contains(err.Error(), "not readable") {
		t.Errorf("want unreadable, got %v", err)
	}
	if _, err := NewClient("http://127.0.0.1:1").Snapshot(context.Background()); err == nil {
		t.Error("an unreachable burn must be an error")
	}
}

func TestNeedsRefresh(t *testing.T) {
	fresh, stale := load(t), load(t)
	stale.GeneratedAt = "2026-12-27T16:30:00Z"
	long := now.Add(-time.Hour)
	for name, c := range map[string]struct {
		snap *Snapshot
		ask  time.Time
		want bool
	}{
		"fresh snapshot":                {fresh, long, false},
		"old snapshot, never asked":     {stale, time.Time{}, true},
		"old snapshot, asked a min ago": {stale, now.Add(-time.Minute), false},
		"old snapshot, asked 6 min ago": {stale, now.Add(-6 * time.Minute), true},
		"nothing read, nothing to ask":  {nil, long, false},
		"unreadable time counts as old": {&Snapshot{GeneratedAt: "?"}, long, true},
	} {
		if got := NeedsRefresh(c.snap, c.ask, now); got != c.want {
			t.Errorf("%s: got %v, want %v", name, got, c.want)
		}
	}
}
