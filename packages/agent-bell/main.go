// agent-bell shows what waits for you in Rex, such as a permission prompt of Claude: in the
// menu bar as long as it waits, and once as a notification. macOS holds notifications back in
// Do Not Disturb; in a Zoom call there are none. A click on either goes to the pane.
package main

/*
#cgo CFLAGS: -x objective-c -fobjc-arc
#cgo LDFLAGS: -framework Cocoa
#include <stdlib.h>
void bell_run(void);
void bell_menu(const char *json);
int bell_rex_in_front(void);
*/
import "C"

import (
	"bufio"
	"bytes"
	_ "embed"
	"encoding/json"
	"errors"
	"log"
	"os"
	"os/exec"
	"os/signal"
	"runtime"
	"slices"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"
)

//go:embed waiting.lua
var script string

// Waiting is a pane whose program can't go on without you.
type Waiting struct {
	Block   string `json:"block"`
	Session string `json:"session"`
	Window  string `json:"window"`
	Tab     string `json:"tab"`
	Kind    string `json:"kind"`
	App     string `json:"app"`
	Msg     string `json:"msg"`
	Since   string `json:"since"`
	Title   string `json:"title"` // of the terminal: what the agent is doing
	Pane    string `json:"pane"`
	Cwd     string `json:"cwd"`
	PID     int    `json:"pid"`
	Host    string `json:"-"` // empty is this Mac
}

// ID is another one for each question.
func (w Waiting) ID() string { return w.Host + "|" + w.Block + "|" + w.Since + "|" + w.Msg }

func (w Waiting) title() string {
	if w.Host != "" {
		return w.Tab + " on " + w.Host
	}
	return w.Tab
}

func (w Waiting) text() string {
	if w.Msg != "" {
		return w.Msg
	}
	switch w.Kind {
	case "permission":
		return "Needs your permission"
	case "auth":
		return "Needs you to log in"
	}
	return "Has a question"
}

// Bell knows what waits, on every host.
type Bell struct {
	mu     sync.Mutex
	hosts  map[string][]Waiting
	told   map[string]bool // by ID
	grace  time.Duration   // with Rex in front: you may be answering already
	quiet  func() bool     // in a call
	front  func() bool
	menu   func([]Waiting)
	notify func(Waiting)
}

func (b *Bell) all() []Waiting {
	var out []Waiting
	for _, list := range b.hosts {
		out = append(out, list...)
	}
	slices.SortFunc(out, func(a, b Waiting) int { return strings.Compare(a.Since+a.ID(), b.Since+b.ID()) })
	return out
}

// Set takes what waits on a host now.
func (b *Bell) Set(host string, list []Waiting) {
	b.mu.Lock()
	defer b.mu.Unlock()
	for i := range list {
		list[i].Host = host
	}
	b.hosts[host] = list
	all, now := b.all(), map[string]bool{}
	for _, w := range all {
		now[w.ID()] = true
	}
	for id := range b.told {
		if !now[id] {
			delete(b.told, id)
		}
	}
	b.menu(all)
	for _, w := range all {
		if b.told[w.ID()] {
			continue
		}
		log.Printf("waiting: %s: %s", w.title(), w.text())
		b.told[w.ID()] = true
		if b.quiet() {
			continue
		}
		if !b.front() {
			b.notify(w)
			continue
		}
		time.AfterFunc(b.grace, func() {
			b.mu.Lock()
			defer b.mu.Unlock()
			if b.told[w.ID()] && !b.quiet() {
				b.notify(w)
			}
		})
	}
}

// find is the one with that ID, if it still waits.
func (b *Bell) find(id string) (Waiting, bool) {
	b.mu.Lock()
	defer b.mu.Unlock()
	for _, w := range b.all() {
		if w.ID() == id {
			return w, true
		}
	}
	return Waiting{}, false
}

func rex() string {
	if r := os.Getenv("REX"); r != "" {
		return r
	}
	return "rex"
}

var children sync.Map // the running scripts, by *os.Process

// stop ends the scripts too: they would go on without a reader.
func stop() {
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGTERM, syscall.SIGINT)
	<-signals
	children.Range(func(p, _ any) bool { p.(*os.Process).Kill(); return true })
	os.Exit(0)
}

// follow keeps the script running on a host. While it can't be reached nothing waits there.
func (b *Bell) follow(host string) {
	for {
		args := []string{"--autostart=false"}
		if host != "" {
			args = append(args, "-S", host)
		}
		c := exec.Command(rex(), append(args, "do", "-", "--all")...)
		c.Stdin = strings.NewReader(script)
		out, err := c.StdoutPipe()
		if err == nil {
			err = c.Start()
		}
		if err == nil {
			children.Store(c.Process, true)
			lines := bufio.NewScanner(out)
			lines.Buffer(nil, 1<<20)
			for lines.Scan() {
				var list []Waiting
				if json.Unmarshal(lines.Bytes(), &list) == nil {
					b.Set(host, list)
				}
			}
			err = c.Wait()
			children.Delete(c.Process)
		}
		if err != nil && !errors.As(err, new(*exec.ExitError)) {
			log.Print(err)
		}
		b.Set(host, nil)
		time.Sleep(10 * time.Second)
	}
}

// hosts are Rex's hosts.
func hosts() []Host {
	out, err := exec.Command(rex(), "--autostart=false", "hosts", "--json").Output()
	if err != nil {
		return nil
	}
	return parseHosts(out)
}

type Host struct{ Label, SSH string } // SSH is user@machine

func parseHosts(data []byte) []Host {
	var saved struct {
		Hosts []struct {
			Host struct {
				Label     string
				Endpoints []string
			}
		}
	}
	if json.Unmarshal(data, &saved) != nil {
		return nil
	}
	var out []Host
	seen := map[string]bool{} // one machine can be there under two names
	for _, h := range saved.Hosts {
		where := strings.Join(h.Host.Endpoints, " ")
		if !seen[where] {
			seen[where] = true
			one := Host{Label: h.Host.Label}
			for _, e := range h.Host.Endpoints {
				if to, ok := strings.CutPrefix(e, "ssh://"); ok && one.SSH == "" {
					one.SSH = to
				}
			}
			out = append(out, one)
		}
	}
	return out
}

var bell *Bell

//export bellClicked
func bellClicked(id *C.char) {
	w, ok := bell.find(C.GoString(id))
	go func() {
		exec.Command("/usr/bin/open", "-b", "com.superlogical.rex").Run()
		if !ok {
			return
		}
		var why bytes.Buffer
		args := []string{"--autostart=false"}
		if w.Host != "" { // the app knows a session by the server that asks
			args = append(args, "-S", w.Host)
		}
		c := exec.Command(rex(), append(args, "do", "session.select", "session_id="+w.Session, "window_id="+w.Window)...)
		c.Stderr = &why
		if err := c.Run(); err != nil {
			log.Printf("%s: %v %s", w.title(), err, why.String())
		}
	}()
}

func main() {
	runtime.LockOSThread() // AppKit wants the first thread
	log.SetFlags(0)
	bell = &Bell{
		hosts: map[string][]Waiting{},
		told:  map[string]bool{},
		grace: 5 * time.Second,
		quiet: func() bool { return exec.Command("/usr/bin/pgrep", "-xq", "CptHost").Run() == nil }, // Zoom's, during a call
		front: func() bool { return C.bell_rex_in_front() != 0 },
		menu: func(all []Waiting) {
			items := []map[string]string{}
			for _, w := range all {
				items = append(items, map[string]string{"id": w.ID(), "title": w.title(), "text": w.text()})
			}
			data, _ := json.Marshal(items)
			text := C.CString(string(data))
			C.bell_menu(text)
			C.free(unsafe.Pointer(text))
		},
		notify: func(w Waiting) { go w.notify() },
	}
	go stop()
	go bell.follow("")
	go func() {
		known := map[string]bool{}
		for ; ; time.Sleep(time.Minute) {
			for _, h := range hosts() {
				reach.Store(h.Label, h.SSH)
				if !known[h.Label] {
					known[h.Label] = true
					go bell.follow(h.Label)
				}
			}
		}
	}()
	C.bell_run()
}
