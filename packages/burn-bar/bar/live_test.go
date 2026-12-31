package bar

import (
	"encoding/json"
	"os"
	"strings"
	"testing"
	"time"
)

// testdata/live-snapshot.json is /api/snapshot from burn on 2026-12-27, cut down to the fields the
// bar reads (no account data): the three providers as they really come.
func TestLiveSnapshotShowsAllThreeProviders(t *testing.T) {
	data, err := os.ReadFile("testdata/live-snapshot.json")
	if err != nil {
		t.Fatal(err)
	}
	var snap Snapshot
	if err := json.Unmarshal(data, &snap); err != nil {
		t.Fatal(err)
	}
	gen, _ := parseTime(snap.GeneratedAt)
	at := gen.Add(30 * time.Second)

	m := Build(&snap, nil, at, at)
	if m.Title != "N 100 · C 98 · X 70" {
		t.Errorf("title = %q", m.Title)
	}
	for _, want := range []string{
		"Claude — partial", "Codex — ok", "Gemini Neon — ok",
		"Weekly All — 98% left · resets in 6d 16h",
		"Fable — 100% left",
		"Codex · 7d — 70% left · resets in 6d 5h",
		"Shared Gemini Limits · 7d — 100% left · resets in 6d 23h",
		"Shared Gemini Limits · 5h — 100% left · resets in 4h 58m",
		"⚠ Claude local usage statistics are unavailable",
	} {
		found := false
		for _, s := range texts(m) {
			found = found || strings.Contains(s, want)
		}
		if !found {
			t.Errorf("menu lacks %q in:\n%s", want, strings.Join(texts(m), "\n"))
		}
	}
	rows := 0
	for _, i := range m.Items {
		if i.Kind == "row" {
			rows++
		}
	}
	if rows != 5 { // every limit of every provider: 2 + 1 + 2
		t.Errorf("%d limit rows, want 5", rows)
	}

	// The same file, read much later, must not pass for current.
	late := gen.Add(2 * time.Hour)
	if got := Build(&snap, nil, late, late).Title; got != "N 100? · C 98? · X 70?" {
		t.Errorf("old title = %q", got)
	}
}
