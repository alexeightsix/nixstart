package main

import (
	"errors"
	"slices"
	"strings"
	"testing"
)

const example = `
hosts:
  studio: ssh://studio@studio
  server: ssh://server@server
services:
  logs: {command: tail -f x, depends_on: agent, split: below, size: 30%}
  agent: {command: [claude], working_dir: sub, environment: {A: 1}}
  far: {host: server, working_dir: ~/dev}
`

func load(t *testing.T, text string) *File {
	t.Helper()
	f, err := parse([]byte(text), "/w/demo")
	if err != nil {
		t.Fatal(err)
	}
	return f
}

type fake struct {
	did  []string
	last Service
}

func (f *fake) Connect(name, _ string) (string, error) {
	f.did = append(f.did, "connect "+name)
	return "", errors.New("off")
}
func (f *fake) Opened(string) (map[string]bool, error) { return map[string]bool{"agent": true}, nil }
func (f *fake) Open(w string, s Service) error {
	f.did, f.last = append(f.did, "open "+w+"/"+s.Name), s
	return nil
}

func TestStart(t *testing.T) {
	f := load(t, example)
	order, err := f.Order(nil)
	if err != nil {
		t.Fatal(err)
	}
	d := &fake{}
	// studio is this machine, agent is open, and a host that is off stops nothing.
	if err := start(d, f, order, "studio", false); err == nil || !strings.Contains(err.Error(), "server: off") {
		t.Fatal(err)
	}
	if want := []string{"connect server", "open demo/logs", "open demo/far"}; !slices.Equal(d.did, want) {
		t.Fatal(d.did)
	}
}

// On server itself, its tab is one like the others.
func TestOwnMachine(t *testing.T) {
	t.Setenv("HOME", "/home/me")
	f := load(t, example)
	order, err := f.Order([]string{"far"})
	if err != nil {
		t.Fatal(err)
	}
	d := &fake{}
	_ = start(d, f, order, "server", false)
	if d.last.Name != "far" || d.last.Host != "" || d.last.WorkingDir != "/home/me/dev" {
		t.Fatalf("%+v", d.last)
	}
}

func TestMistakes(t *testing.T) {
	for text, want := range map[string]string{
		"name: x":                                          "no hosts and no services",
		"hosts: [a]":                                       "cannot unmarshal",
		"services: {a: {comand: x}}":                       "comand",
		"services: {a: {depends_on: b}}":                   "names no service: b",
		"services: {a: {split: right}}":                    "needs depends_on",
		"services: {a: {}, b: {split: up, depends_on: a}}": "split is",
		"services: {a: {size: 200}}":                       "percentage",
	} {
		if _, err := parse([]byte(text), "/w"); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%s: %v", text, err)
		}
	}
	f := load(t, "services: {a: {depends_on: b}, b: {depends_on: [a]}}")
	if _, err := f.Order(nil); err == nil || !strings.Contains(err.Error(), "itself") {
		t.Error(err)
	}
	if _, err := f.Order([]string{"c"}); err == nil {
		t.Error("c is no service")
	}
}

func TestRexCommand(t *testing.T) {
	f := load(t, example)
	r := &Rex{blocks: map[string]string{}}
	check := func(name, want string) {
		t.Helper()
		args, err := r.command("demo", f.Services[name])
		if err != nil || strings.Join(args, " ") != want {
			t.Errorf("%q, %v", strings.Join(args, " "), err)
		}
	}
	check("agent", "new demo --window agent --json --cwd /w/demo/sub --env A=1 -- claude")
	if _, err := r.command("demo", f.Services["logs"]); err == nil {
		t.Error("nothing to split")
	}
	r.session, r.blocks["agent"] = "s", "b"
	check("logs", "split -s s -b b --split below --ratio 30 --label logs --focus=false --json --cwd /w/demo -- sh -c tail -f x")
	check("far", `window new far -s s --focus=false --json --host server -- sh -c cd ~/'dev' && exec "$@" sh sh -c exec "$SHELL" -l`)
}

func TestSidebar(t *testing.T) {
	now := `{"formatVersion":1,"records":[{"id":"A","lastHostID":"keep","locators":["ssh://a"],"name":"a"}]}`
	for _, known := range [][2]string{{"a", "ssh://other"}, {"other", "ssh://a"}} {
		if list, err := withHost([]byte(now), known[0], known[1], "B"); list != nil || err != nil {
			t.Error(string(list), err)
		}
	}
	list, err := withHost([]byte(now), "b", "ssh://b", "B")
	if err != nil || !strings.Contains(string(list), `"lastHostID":"keep"`) || !strings.Contains(string(list), `"ssh://b"`) {
		t.Error(string(list), err)
	}
	if _, err := withHost([]byte(`{"formatVersion":2}`), "b", "ssh://b", "B"); err == nil {
		t.Error("an unknown format is left alone")
	}
}
