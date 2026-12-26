package main

import (
	_ "embed"
	"fmt"
	"log"
	"os"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

// The notification is printed by the pane that waits, in its own terminal (OSC 777). So it is
// Rex that shows it, and a click goes to that pane. An app of our own may not send any.
//
//go:embed notify.sh
var notifyScript string

var reach sync.Map // where SSH finds a host, by its label

var orbName = regexp.MustCompile(`^orb-[a-z0-9-]+$`)

// clean leaves out what a terminal would act on.
func clean(s string) string {
	s = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return ' '
		}
		return r
	}, s)
	return strings.Join(strings.Fields(s), " ")
}

func short(s string, most int) string {
	if r := []rune(clean(s)); len(r) > most {
		return string(r[:most-1]) + "…"
	}
	return clean(s)
}

func (w Waiting) headline() string {
	what := "has a question"
	switch w.Kind {
	case "permission":
		what = "needs your permission"
	case "auth":
		what = "needs you to log in"
	}
	return strings.ReplaceAll(short(w.Tab, 40), ";", ",") + " " + what // a ; would end the title
}

// asks is what it wants, and what it is working on.
func (w Waiting) asks() string {
	ask := short(strings.TrimPrefix(w.Msg, "approve "), 160)
	if ask == "" {
		ask = w.text()
	}
	if task := short(w.Title, 70); task != "" && task != clean(w.Tab) {
		ask += separator + "Task: " + task
	}
	return ask
}

const separator = "\u2028" // a new line, that Rex lets through

// place is which program, on which machine, since when. Rex itself adds the session.
func (w Waiting) place(here string) string {
	var parts []string
	switch w.App {
	case "":
	case "claude-code":
		parts = append(parts, "Claude")
	default:
		parts = append(parts, short(w.App, 20))
	}
	host := w.Host
	if host == "" {
		host = here
	}
	parts = append(parts, "on "+short(host, 30))
	if at, err := time.Parse(time.RFC3339Nano, w.Since); err == nil {
		parts = append(parts, "since "+at.Local().Format("15:04"))
	}
	return strings.Join(parts, " · ")
}

func (w Waiting) command(here string) (*exec.Cmd, error) {
	orb := ""
	if orbName.MatchString(w.Pane) {
		orb = w.Pane
	}
	args := []string{"sh", "-s", "--", strconv.Itoa(w.PID), orb, w.Cwd, w.headline(), w.asks(), separator, w.place(here)}
	if w.Host != "" {
		to, _ := reach.Load(w.Host)
		if to, _ := to.(string); to == "" || to[0] == '-' {
			return nil, fmt.Errorf("no SSH address for %s", w.Host)
		} else {
			for i, a := range args {
				args[i] = "'" + strings.ReplaceAll(a, "'", `'\''`) + "'"
			}
			args = []string{"/usr/bin/ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", to, strings.Join(args, " ")}
		}
	}
	c := exec.Command(args[0], args[1:]...)
	c.Stdin = strings.NewReader(notifyScript)
	return c, nil
}

func (w Waiting) notify() {
	here, _ := os.Hostname()
	here, _, _ = strings.Cut(here, ".")
	c, err := w.command(here)
	if err == nil {
		var out []byte
		if out, err = c.CombinedOutput(); err == nil {
			return
		}
		err = fmt.Errorf("%w %s", err, out)
	}
	log.Printf("%s: not through its pane: %v", w.title(), err)
	// Better than nothing: a click on this one leads nowhere.
	exec.Command("/usr/bin/osascript", "-e", "on run argv", "-e",
		`display notification (item 2 of argv) with title (item 1 of argv) sound name "Glass"`,
		"-e", "end run", w.headline(), w.asks()+separator+w.place(here)).Run()
}
