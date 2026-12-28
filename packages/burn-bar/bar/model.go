// Package bar turns burn's usage snapshot into what the menu bar shows. It has no cgo, so it is
// tested on any machine; main.go in the parent directory is the thin macOS shell around it.
//
// The rule behind every choice here: a number is shown only when it is current. Anything that is
// missing, failed, old or already past its reset says so instead of showing a figure.
package bar

import (
	"fmt"
	"math"
	"sort"
	"strings"
	"time"
	"unicode"
)

const (
	// SnapshotStale: burn's snapshot older than this carries a "?" on every figure.
	SnapshotStale = 5 * time.Minute
	// AgentStale: one agent's own data (Neon's quota file from Studio, say) older than this does too.
	AgentStale = 30 * time.Minute
)

// Limit is one entry of an agent's "limits" in burn's /api/snapshot. Numbers are pointers so a
// missing figure stays missing instead of becoming 0.
type Limit struct {
	Name             string   `json:"name"`
	Group            string   `json:"group"`
	Scope            string   `json:"scope"`
	WindowMinutes    *float64 `json:"windowMinutes"`
	UsedPercent      *float64 `json:"usedPercent"`
	RemainingPercent *float64 `json:"remainingPercent"`
	ResetsAt         string   `json:"resetsAt"`
	Active           *bool    `json:"active"`
	Severity         string   `json:"severity"`
}

// Agent is one coding agent: claude, codex, neon.
type Agent struct {
	ID       string   `json:"id"`
	Name     string   `json:"name"`
	Status   string   `json:"status"`
	Limits   []Limit  `json:"limits"`
	Errors   []string `json:"errors"`
	Warnings []string `json:"warnings"`
	Source   struct {
		FreshAt string `json:"freshAt"`
	} `json:"source"`
}

// Snapshot is /api/snapshot.
type Snapshot struct {
	GeneratedAt string  `json:"generatedAt"`
	Agents      []Agent `json:"agents"`
}

// Item is one line of the menu. Kind is header, row, note, separator or action.
type Item struct {
	Kind   string `json:"kind"`
	Text   string `json:"text"`
	Action string `json:"action,omitempty"`
}

// Model is what the menu bar shows: the title next to the clock and the menu under it.
type Model struct {
	// Title is the plain text version (N 100 · C 98): what -print shows, and what the bar falls back to.
	Title string `json:"title"`
	// Segments are the same figures, one per provider, for the bar to draw with each provider's mark.
	Segments []Segment `json:"segments"`
	// Spoken is what a screen reader says for the whole bar.
	Spoken string `json:"spoken"`
	Items  []Item `json:"items"`
}

// Segment is one provider's part of the bar: its mark, its figure, and how it is read aloud.
type Segment struct {
	Provider string `json:"provider"` // claude, codex or neon: the marks there are; "" has none
	Letter   string `json:"letter"`   // drawn instead of a mark for a provider without one
	Text     string `json:"text"`     // 98, 0!, —, !, 71? as in the title
	Spoken   string `json:"spoken"`
}

// markFor is the provider whose mark is drawn for an agent. Anything else gets its letter.
func markFor(id string) string {
	switch id {
	case "claude", "codex", "neon":
		return id
	}
	return ""
}

// speak is the figure as a screen reader should say it, from the text the bar shows.
func (a Agent) speak(text string) string {
	name := a.Name
	if name == "" {
		name = a.ID
	}
	figure := strings.TrimSuffix(text, "?")
	s := ""
	switch {
	case figure == "!":
		s = name + " is unavailable"
	case figure == "—":
		s = name + " has no figure"
	case figure == "<1!":
		s = name + " has under 1 percent left, limit reached"
	case figure == "<1":
		s = name + " has under 1 percent left"
	case strings.HasSuffix(figure, "!"):
		s = fmt.Sprintf("%s has %s percent left, limit reached", name, strings.TrimSuffix(figure, "!"))
	default:
		s = fmt.Sprintf("%s has %s percent left", name, figure)
	}
	if strings.HasSuffix(text, "?") {
		s += ", may be out of date"
	}
	return s
}

func parseTime(s string) (time.Time, bool) {
	t, err := time.Parse(time.RFC3339, s)
	return t, err == nil
}

func clamp(v float64) float64 { return math.Max(0, math.Min(100, v)) }

// remaining is the percent left, from either figure burn gives.
func remaining(l Limit) (float64, bool) {
	switch {
	case l.RemainingPercent != nil:
		return clamp(*l.RemainingPercent), true
	case l.UsedPercent != nil:
		return clamp(100 - *l.UsedPercent), true
	}
	return 0, false
}

func (l Limit) expired(now time.Time) bool {
	t, ok := parseTime(l.ResetsAt)
	return ok && !t.After(now)
}

func (l Limit) blocked(left float64, known bool) bool {
	return l.Severity == "blocked" || (known && left <= 0)
}

// percent rounds down, so the menu never promises more than is left.
func percent(v float64) string {
	if v > 0 && v < 1 {
		return "<1"
	}
	return fmt.Sprintf("%d", int(math.Floor(v)))
}

func pretty(s string) string {
	words := strings.Fields(strings.ReplaceAll(s, "_", " "))
	for i, w := range words {
		r := []rune(w)
		r[0] = unicode.ToUpper(r[0])
		words[i] = string(r)
	}
	return strings.Join(words, " ")
}

func windowLabel(minutes float64) string {
	m := int(minutes)
	switch {
	case m >= 1440 && m%1440 == 0:
		return fmt.Sprintf("%dd", m/1440)
	case m >= 60 && m%60 == 0:
		return fmt.Sprintf("%dh", m/60)
	}
	return fmt.Sprintf("%dm", m)
}

// label names a limit the way burn's own dashboard does.
func (l Limit) label() string {
	name := l.Scope
	if name == "" {
		name = l.Name
	}
	base := pretty(name)
	switch {
	case l.WindowMinutes != nil:
		return base + " · " + windowLabel(*l.WindowMinutes)
	case l.Group == "primary" || l.Group == "secondary":
		return base + " · " + pretty(l.Group)
	}
	return base
}

// until is the time left to t: "6d 17h", "4h 59m", "12m", "now".
func until(t, now time.Time) string {
	d := t.Sub(now)
	switch {
	case d <= 0:
		return "now"
	case d >= 24*time.Hour:
		return fmt.Sprintf("%dd %dh", int(d.Hours())/24, int(d.Hours())%24)
	case d >= time.Hour:
		return fmt.Sprintf("%dh %dm", int(d.Hours()), int(d.Minutes())%60)
	}
	return fmt.Sprintf("%dm", int(math.Ceil(d.Minutes())))
}

func ago(t, now time.Time) string {
	d := now.Sub(t)
	switch {
	case d < time.Minute:
		return "under a minute"
	case d < time.Hour:
		return fmt.Sprintf("%d min", int(d.Minutes()))
	case d < 48*time.Hour:
		return fmt.Sprintf("%d h %d min", int(d.Hours()), int(d.Minutes())%60)
	}
	return fmt.Sprintf("%d days", int(d.Hours())/24)
}

func trim(s string, n int) string {
	s = strings.Join(strings.Fields(s), " ")
	if r := []rune(s); len(r) > n {
		return string(r[:n-1]) + "…"
	}
	return s
}

func (a Agent) short() string {
	switch a.ID {
	case "claude":
		return "C"
	case "codex":
		return "X"
	case "neon":
		return "N"
	}
	name := a.Name
	if name == "" {
		name = a.ID
	}
	if name == "" {
		return "?"
	}
	return strings.ToUpper(string([]rune(name)[:1]))
}

// old reports the agent's own data as old, whatever the snapshot's age.
func (a Agent) old(now time.Time) bool {
	t, ok := parseTime(a.Source.FreshAt)
	return ok && now.Sub(t) > AgentStale
}

func statusWord(s string) string {
	switch s {
	case "ok":
		return "ok"
	case "partial":
		return "partial"
	case "error":
		return "unavailable"
	case "":
		return "unknown"
	}
	return s
}

// titleText is the figure in the menu bar for one agent: the lowest percent left among its live
// limits. "!" is an agent that failed, "—" has no figure, a trailing "!" is a blocked limit and a
// trailing "?" means the figure may no longer be true. It also returns the number the text is
// made from, and whether there is one: that is what the agents are put in order by.
func (a Agent) titleText(now time.Time, snapOld bool) (text string, value float64, known bool) {
	best, have, blocked := 0.0, false, false
	uncertain := snapOld || a.old(now)
	for _, l := range a.Limits {
		if l.Active != nil && !*l.Active {
			continue
		}
		v, ok := remaining(l)
		if !ok {
			continue
		}
		if l.expired(now) { // it has reset since burn looked: the old figure is not the truth
			uncertain = true
			continue
		}
		if l.blocked(v, ok) {
			blocked = true
		}
		if !have || v < best {
			best, have = v, true
		}
	}
	switch {
	case !have && a.Status == "error":
		text = "!"
	case !have:
		text = "—"
	default:
		text = percent(best)
		if blocked {
			text += "!"
		}
	}
	if uncertain {
		text += "?"
	}
	return text, best, have
}

// byRemaining puts the agents with the most left first, the way the dashboard does. An agent with
// no figure ("!" or "—") goes after all the others, and equal figures keep the order burn gave.
func byRemaining(agents []Agent, now time.Time, snapOld bool) []Agent {
	type entry struct {
		agent Agent
		value float64
		known bool
	}
	entries := make([]entry, len(agents))
	for i, a := range agents {
		_, v, known := a.titleText(now, snapOld)
		entries[i] = entry{a, v, known}
	}
	sort.SliceStable(entries, func(i, j int) bool {
		if entries[i].known != entries[j].known {
			return entries[i].known
		}
		return entries[i].known && entries[i].value > entries[j].value
	})
	out := make([]Agent, len(entries))
	for i, e := range entries {
		out[i] = e.agent
	}
	return out
}

func (l Limit) row(now time.Time, old bool) string {
	parts := []string{}
	v, known := remaining(l)
	if known {
		parts = append(parts, percent(v)+"% left")
	} else {
		parts = append(parts, "no figure")
	}
	switch {
	case l.ResetsAt == "":
		parts = append(parts, "no reset window")
	case l.expired(now):
		parts = append(parts, "reset passed, awaiting refresh")
	default:
		if t, ok := parseTime(l.ResetsAt); ok {
			parts = append(parts, "resets in "+until(t, now))
		} else {
			parts = append(parts, "reset time unreadable")
		}
	}
	if l.blocked(v, known) {
		parts = append(parts, "blocked")
	}
	if old {
		parts = append(parts, "old")
	}
	return l.label() + " — " + strings.Join(parts, " · ")
}

func actions() []Item {
	return []Item{
		{Kind: "separator"},
		{Kind: "action", Text: "Open dashboard", Action: "open"},
		{Kind: "action", Text: "Refresh now", Action: "refresh"},
	}
}

// Build makes the menu bar model. snap is nil, with fetchErr set, when burn could not be read;
// lastGood is when a snapshot last arrived (zero if never).
func Build(snap *Snapshot, fetchErr error, lastGood, now time.Time) Model {
	if snap == nil || fetchErr != nil {
		m := Model{Title: "burn ⚠", Spoken: "burn is unreachable, so there are no figures"}
		why := "burn is unreachable"
		if fetchErr != nil {
			why += ": " + trim(fetchErr.Error(), 100)
		}
		m.Items = append(m.Items, Item{Kind: "header", Text: why})
		if lastGood.IsZero() {
			m.Items = append(m.Items, Item{Kind: "note", Text: "No snapshot has arrived yet"})
		} else {
			m.Items = append(m.Items, Item{Kind: "note", Text: fmt.Sprintf("Last snapshot %s ago: its figures are hidden because they are old", ago(lastGood, now))})
		}
		m.Items = append(m.Items, actions()...)
		return m
	}

	gen, ok := parseTime(snap.GeneratedAt)
	old := !ok || now.Sub(gen) > SnapshotStale
	header := "Updated " + gen.In(now.Location()).Format("3:04 PM")
	switch {
	case !ok:
		header = "Old data: the snapshot has no readable time"
	case old:
		header = fmt.Sprintf("Old data: updated %s, %s ago", gen.In(now.Location()).Format("3:04 PM"), ago(gen, now))
	}

	m := Model{Items: []Item{{Kind: "header", Text: header}}}
	var titles, spoken []string
	for _, a := range byRemaining(snap.Agents, now, old) {
		text, _, _ := a.titleText(now, old)
		titles = append(titles, a.short()+" "+text)
		m.Segments = append(m.Segments, Segment{Provider: markFor(a.ID), Letter: a.short(), Text: text, Spoken: a.speak(text)})
		spoken = append(spoken, a.speak(text))
		agentOld := old || a.old(now)
		name := a.Name
		if name == "" {
			name = a.ID
		}
		m.Items = append(m.Items, Item{Kind: "separator"}, Item{Kind: "header", Text: name + " — " + statusWord(a.Status)})
		if len(a.Limits) == 0 {
			m.Items = append(m.Items, Item{Kind: "row", Text: "No limits reported"})
		}
		for _, l := range a.Limits {
			m.Items = append(m.Items, Item{Kind: "row", Text: l.row(now, agentOld)})
		}
		if a.old(now) && !old {
			if t, ok := parseTime(a.Source.FreshAt); ok {
				m.Items = append(m.Items, Item{Kind: "note", Text: "⚠ " + name + "'s data is " + ago(t, now) + " old"})
			}
		}
		for _, e := range a.Errors {
			m.Items = append(m.Items, Item{Kind: "note", Text: "✕ " + trim(e, 110)})
		}
		for _, w := range a.Warnings {
			m.Items = append(m.Items, Item{Kind: "note", Text: "⚠ " + trim(w, 110)})
		}
	}
	m.Title = strings.Join(titles, " · ")
	m.Spoken = strings.Join(spoken, ". ")
	if old {
		m.Spoken += ". The data is old"
	}
	if m.Title == "" {
		m.Title, m.Spoken = "burn —", "burn reports no providers"
	}
	m.Items = append(m.Items, actions()...)
	return m
}
