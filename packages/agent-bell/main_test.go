package main

import (
	"slices"
	"strings"
	"testing"
	"time"
)

func TestBell(t *testing.T) {
	var told []string
	shown, call, front := 0, false, false
	b := &Bell{
		hosts: map[string][]Waiting{}, told: map[string]bool{}, grace: 20 * time.Millisecond,
		quiet:  func() bool { return call },
		front:  func() bool { return front },
		menu:   func(all []Waiting) { shown = len(all) },
		notify: func(w Waiting) { told = append(told, w.title()+": "+w.text()) },
	}
	check := func(what string, menu int, want ...string) {
		t.Helper()
		b.mu.Lock()
		defer b.mu.Unlock()
		if shown != menu || !slices.Equal(told, want) {
			t.Fatalf("%s: %d in the menu, told %q", what, shown, told)
		}
		told = nil
	}
	one := Waiting{Block: "1", Tab: "orb-a", Kind: "permission", Since: "1"}
	two := Waiting{Block: "2", Tab: "orb-b", Msg: "approve Bash: ls", Since: "2"}

	b.Set("", []Waiting{one})
	check("a prompt", 1, "orb-a: Needs your permission")
	b.Set("", []Waiting{one})
	check("the same prompt", 1)
	b.Set("server", []Waiting{two})
	check("another host", 2, "orb-b on server: approve Bash: ls")
	b.Set("", nil)
	check("answered", 1)
	call = true
	b.Set("", []Waiting{one})
	check("in a call", 2)
	call, front = false, true
	b.Set("", nil)
	b.Set("", []Waiting{one})
	check("Rex in front, at first", 2)
	time.Sleep(60 * time.Millisecond)
	check("Rex in front, not answered", 2, "orb-a: Needs your permission")
	b.Set("", nil)
	b.Set("", []Waiting{one})
	b.Set("", nil)
	time.Sleep(60 * time.Millisecond)
	check("Rex in front, answered", 1)
}

func TestLabels(t *testing.T) {
	got := parseHosts([]byte(`{"hosts":[{"host":{"label":"server","endpoints":["ssh://a"]}},{"host":{"label":"a@a","endpoints":["ssh://a"]}},{"host":{"label":"b","endpoints":["ssh://b"]}}]}`))
	if !slices.Equal(got, []Host{{"server", "a"}, {"b", "b"}}) {
		t.Fatal(got)
	}
}

func TestNotification(t *testing.T) {
	w := Waiting{Tab: "a;b", Kind: "permission", App: "claude-code", Msg: "approve Bash: echo \x1b]0;x\x07 it's\nhere",
		Title: "Fix the tests", Host: "server", PID: 7, Pane: "orb-a", Cwd: "/x"}
	if got := w.headline(); got != "a,b needs your permission" {
		t.Error(got)
	}
	if got := w.asks(); got != "Bash: echo ]0;x it's here"+separator+"Task: Fix the tests" {
		t.Errorf("%q", got)
	}
	if got := w.place("studio"); got != "Claude · on server" {
		t.Error(got)
	}
	reach.Store("server", "me@there")
	c, err := w.command("studio")
	if err != nil || c.Args[len(c.Args)-2] != "me@there" || !strings.Contains(c.Args[len(c.Args)-1], `it'\''s`) {
		t.Errorf("%v %q", err, c.Args)
	}
}
