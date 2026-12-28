package bar

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func sectionNames(m Model) []string {
	var names []string
	for _, i := range m.Items {
		if i.Kind == "header" && strings.Contains(i.Text, " — ") {
			names = append(names, strings.SplitN(i.Text, " — ", 2)[0])
		}
	}
	return names
}

func TestAgentsAreOrderedByMostRemainingFirstInTitleAndMenu(t *testing.T) {
	s := load(t)
	s.Agents[1].Limits[0].RemainingPercent = f(69) // Codex, as it is today
	m := Build(s, nil, now, now)
	if m.Title != "N 100 · C 98 · X 69" {
		t.Errorf("title = %q", m.Title)
	}
	got := strings.Join(sectionNames(m), ", ")
	if got != "Gemini Neon, Claude, Codex" {
		t.Errorf("menu sections = %q, want the same order as the title", got)
	}
}

func TestAnAgentIsPlacedByItsMostConstrainedLimit(t *testing.T) {
	s := load(t)
	s.Agents[2].Limits[0].RemainingPercent = f(30) // Neon: one low bucket, one full
	m := Build(s, nil, now, now)
	if m.Title != "C 98 · X 76 · N 30" {
		t.Errorf("title = %q", m.Title)
	}
}

func TestAgentsWithoutAFigureGoLastInTheOrderBurnGaveThem(t *testing.T) {
	s := load(t)
	failed := Agent{ID: "grok", Name: "Grok", Status: "error", Errors: []string{"grok is not on PATH"}}
	noFigure := Agent{ID: "zed", Name: "Zed", Status: "ok"}
	passed := load(t).Agents[1]
	passed.ID, passed.Name = "old", "Old"
	passed.Limits[0].ResetsAt = "2026-12-27T16:00:00Z" // reset since burn looked
	s.Agents = append([]Agent{failed, noFigure, passed}, s.Agents...)
	m := Build(s, nil, now, now)
	if m.Title != "N 100 · C 98 · X 76 · G ! · Z — · O —?" {
		t.Errorf("title = %q", m.Title)
	}
	if got := strings.Join(sectionNames(m), ", "); got != "Gemini Neon, Claude, Codex, Grok, Zed, Old" {
		t.Errorf("menu sections = %q", got)
	}
}

func TestABlockedAgentIsLastOfThoseWithAFigure(t *testing.T) {
	s := load(t)
	s.Agents[2].Limits[1].RemainingPercent = f(0)
	s.Agents[2].Limits[1].Severity = "blocked"
	s.Agents = append(s.Agents, Agent{ID: "grok", Name: "Grok", Status: "error"})
	if got := Build(s, nil, now, now).Title; got != "C 98 · X 76 · N 0! · G !" {
		t.Errorf("title = %q", got)
	}
}

func TestEqualFiguresKeepTheOrderBurnGave(t *testing.T) {
	s := load(t)
	s.Agents[0].Limits[0].RemainingPercent = f(50)
	s.Agents[1].Limits[0].RemainingPercent = f(50)
	s.Agents[2].Limits[0].RemainingPercent = f(50)
	s.Agents[2].Limits[1].RemainingPercent = f(50)
	if got := Build(s, nil, now, now).Title; got != "C 50 · X 50 · N 50" {
		t.Errorf("title = %q", got)
	}
}

func TestOldDataKeepsTheOrderOfTheFigures(t *testing.T) {
	later := now.Add(20 * 60e9)
	s := load(t)
	s.Agents[1].Limits[0].RemainingPercent = f(69)
	if got := Build(s, nil, later, later).Title; got != "N 100? · C 98? · X 69?" {
		t.Errorf("title = %q", got)
	}
}

func TestSegmentsCarryTheMarkTheFigureAndTheSpokenForm(t *testing.T) {
	s := load(t)
	s.Agents[1].Limits[0].RemainingPercent = f(69)
	m := Build(s, nil, now, now)
	var got []string
	for _, g := range m.Segments {
		got = append(got, g.Provider+"|"+g.Text+"|"+g.Spoken)
	}
	want := []string{
		"neon|100|Gemini Neon has 100 percent left",
		"claude|98|Claude has 98 percent left",
		"codex|69|Codex has 69 percent left",
	}
	if strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Errorf("segments:\n%s\nwant:\n%s", strings.Join(got, "\n"), strings.Join(want, "\n"))
	}
	if m.Spoken != "Gemini Neon has 100 percent left. Claude has 98 percent left. Codex has 69 percent left" {
		t.Errorf("spoken = %q", m.Spoken)
	}
}

func TestSpokenFormsOfEveryState(t *testing.T) {
	a := Agent{ID: "codex", Name: "Codex"}
	for text, want := range map[string]string{
		"71":   "Codex has 71 percent left",
		"71?":  "Codex has 71 percent left, may be out of date",
		"0!":   "Codex has 0 percent left, limit reached",
		"<1":   "Codex has under 1 percent left",
		"!":    "Codex is unavailable",
		"—":    "Codex has no figure",
		"—?":   "Codex has no figure, may be out of date",
		"12!?": "Codex has 12 percent left, limit reached, may be out of date",
	} {
		if got := a.speak(text); got != want {
			t.Errorf("speak(%q) = %q, want %q", text, got, want)
		}
	}
}

func TestAProviderWithoutAMarkKeepsItsLetterAndTheOrder(t *testing.T) {
	s := load(t)
	s.Agents = append(s.Agents, Agent{ID: "grok", Name: "Grok", Status: "error"})
	m := Build(s, nil, now, now)
	last := m.Segments[len(m.Segments)-1]
	if last.Provider != "" || last.Letter != "G" || last.Text != "!" || last.Spoken != "Grok is unavailable" {
		t.Errorf("last segment = %+v", last)
	}
}

func TestStatesWithoutFiguresHaveNoSegmentsButAreSpoken(t *testing.T) {
	m := Build(nil, errors.New("refused"), time.Time{}, now)
	if len(m.Segments) != 0 || m.Title != "burn ⚠" || !strings.Contains(m.Spoken, "unreachable") {
		t.Errorf("unreachable model = %+v", m)
	}
	if got := Build(&Snapshot{GeneratedAt: "2026-12-27T16:50:00Z"}, nil, now, now); got.Spoken != "burn reports no providers" {
		t.Errorf("no providers spoken = %q", got.Spoken)
	}
	old := Build(load(t), nil, now.Add(20*60e9), now.Add(20*60e9))
	if !strings.HasSuffix(old.Spoken, "The data is old") || !strings.Contains(old.Spoken, "may be out of date") {
		t.Errorf("old spoken = %q", old.Spoken)
	}
}
