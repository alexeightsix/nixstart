package main

import (
	"bytes"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"runtime"
	"strconv"
	"strings"
)

// Rex opens a workspace as a session of Rex, through the rex command on PATH.
type Rex struct {
	dry     bool
	session string            // its ID, once it is there
	blocks  map[string]string // the block of each service that is open
	hosts   map[string]bool   // those that rex knows
}

// ask runs rex and reads its JSON answer.
func ask(answer any, args ...string) error {
	out, err := output(exec.Command("rex", args...))
	if err != nil || answer == nil {
		return err
	}
	return json.Unmarshal(out, answer)
}

func output(c *exec.Cmd) ([]byte, error) {
	var said bytes.Buffer
	c.Stderr = &said
	out, err := c.Output()
	if text := strings.TrimSpace(strings.TrimPrefix(said.String(), "Error: ")); err != nil && text != "" {
		return nil, errors.New(text)
	}
	return out, err
}

// change is ask, or with --dry-run only prints it.
func (r *Rex) change(answer any, args ...string) error {
	if !r.dry {
		return ask(answer, args...)
	}
	for i, a := range args {
		if strings.ContainsAny(a, " \"$&;|") {
			args[i] = "'" + strings.ReplaceAll(a, "'", `'\''`) + "'"
		}
	}
	fmt.Println("rex", strings.Join(args, " "))
	return nil
}

func (r *Rex) Connect(name, address string) (string, error) {
	if r.hosts == nil {
		var saved struct {
			Hosts []struct{ Host struct{ Label string } }
		}
		if err := ask(&saved, "hosts", "--json"); err != nil {
			return "", err
		}
		r.hosts = map[string]bool{}
		for _, h := range saved.Hosts {
			r.hosts[h.Host.Label] = true
		}
	}
	var did []string
	if !r.hosts[name] {
		if err := r.change(nil, "hosts", "add", name, address); err != nil {
			return "", err
		}
		did = append(did, "added")
	}
	if !r.dry && runtime.GOOS == "darwin" {
		if added, err := sidebar(name, address); err != nil {
			return "", fmt.Errorf("the sidebar of Rex: %w", err)
		} else if added {
			did = append(did, "in the sidebar when Rex opens again")
		}
	}
	if r.dry {
		return "", nil
	}
	return strings.Join(did, ", "), nil
}

const (
	app = "com.superlogical.rex"
	key = "RexSync.servers"
)

// sidebar adds a host to the Mac app, which has a list of its own and reads it when it starts.
func sidebar(name, address string) (bool, error) {
	settings, err := output(exec.Command("/usr/bin/defaults", "export", app, "-"))
	if err != nil {
		return false, err
	}
	extract := exec.Command("/usr/bin/plutil", "-extract", strings.ReplaceAll(key, ".", `\.`), "raw", "-o", "-", "-")
	extract.Stdin = bytes.NewReader(settings)
	out, err := output(extract)
	if err != nil {
		return false, nil // no app, or it never ran
	}
	now, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(out)))
	if err != nil {
		return false, err
	}
	id, err := output(exec.Command("/usr/bin/uuidgen"))
	if err != nil {
		return false, err
	}
	list, err := withHost(now, name, address, strings.TrimSpace(string(id)))
	if err != nil || list == nil {
		return false, err
	}
	_, err = output(exec.Command("/usr/bin/defaults", "write", app, key, "-data", hex.EncodeToString(list)))
	return err == nil, err
}

// withHost is the app's list with a host more, or nil if it is there.
func withHost(now []byte, name, address, id string) ([]byte, error) {
	var list struct {
		FormatVersion int               `json:"formatVersion"`
		Records       []json.RawMessage `json:"records"`
	}
	if err := json.Unmarshal(now, &list); err != nil {
		return nil, err
	}
	if list.FormatVersion != 1 {
		return nil, fmt.Errorf("its list of hosts has the unknown format %d", list.FormatVersion)
	}
	for _, record := range list.Records {
		var r struct {
			Name     string
			Locators []string
		}
		if err := json.Unmarshal(record, &r); err != nil {
			return nil, err
		}
		if r.Name == name {
			return nil, nil
		}
		for _, l := range r.Locators {
			if l == address {
				return nil, nil
			}
		}
	}
	record, err := json.Marshal(map[string]any{
		"acceptsAnonymousClients": false, "icon": "globe", "id": id, "locators": []string{address}, "name": name,
	})
	if err != nil {
		return nil, err
	}
	list.Records = append(list.Records, record)
	return json.Marshal(list)
}

func (r *Rex) Opened(workspace string) (map[string]bool, error) {
	r.blocks = map[string]string{}
	var list struct {
		Sessions []struct {
			Label string
			ID    string `json:"session_id"`
		}
	}
	if err := ask(&list, "session", "list", "--json"); err != nil {
		return nil, err
	}
	for _, s := range list.Sessions {
		if s.Label == workspace {
			r.session = s.ID
			break
		}
	}
	open := map[string]bool{}
	if r.session == "" {
		return open, nil
	}
	var in struct {
		Blocks []struct {
			Label string
			ID    string `json:"block_id"`
		}
	}
	if err := ask(&in, "api", "call", "session.list_blocks", object("session_id", r.session)); err != nil {
		return nil, err
	}
	for _, b := range in.Blocks {
		r.blocks[b.Label], open[b.Label] = b.ID, true
	}
	return open, nil
}

func (r *Rex) Open(workspace string, s Service) error {
	args, err := r.command(workspace, s)
	if err != nil {
		return err
	}
	var made struct {
		Session string   `json:"session_id"`
		Blocks  []string `json:"block_ids"`
		Windows []struct {
			Blocks []string `json:"block_ids"`
		} `json:"initial_windows"`
	}
	if err := r.change(&made, args...); err != nil {
		return err
	}
	if r.dry {
		made.Session, made.Blocks = "NEW", []string{s.Name}
	} else if len(made.Blocks) == 0 && len(made.Windows) > 0 {
		made.Blocks = made.Windows[0].Blocks
	}
	if r.session == "" {
		r.session = made.Session
	}
	if len(made.Blocks) == 0 {
		return errors.New("rex didn't say which pane it opened")
	}
	r.blocks[s.Name] = made.Blocks[0]
	if s.Split != "" || r.dry {
		return nil
	}
	// Panes are found again by their label, which a tab's doesn't get by itself.
	return ask(nil, "api", "call", "session.set_block_label",
		object("session_id", r.session, "block_id", made.Blocks[0], "label", s.Name))
}

// command is the rex command that opens a service.
func (r *Rex) command(workspace string, s Service) ([]string, error) {
	var args []string
	switch {
	case s.Split != "":
		beside := r.blocks[s.DependsOn[0]]
		if beside == "" {
			return nil, fmt.Errorf("%s isn't open", s.DependsOn[0])
		}
		size := s.Size
		if size == 0 {
			size = 50
		}
		args = []string{"split", "-s", r.session, "-b", beside, "--split", s.Split,
			"--ratio", strconv.Itoa(int(size)), "--label", s.Name, "--focus=false"}
	case r.session == "":
		args = []string{"new", workspace, "--window", s.Name}
	default:
		args = []string{"window", "new", s.Name, "-s", r.session, "--focus=false"}
	}
	args = append(args, "--json")
	dir, run := s.WorkingDir, []string(s.Command)
	if s.Host != "" {
		args = append(args, "--host", s.Host)
		// Only a shell over there knows its home.
		if rest, ok := strings.CutPrefix(dir, "~/"); ok {
			if len(run) == 0 {
				run = []string{"sh", "-c", `exec "$SHELL" -l`}
			}
			enter := `cd ~/'` + strings.ReplaceAll(rest, "'", `'\''`) + `' && exec "$@"`
			dir, run = "", append([]string{"sh", "-c", enter, "sh"}, run...)
		} else if dir == "~" {
			dir = ""
		}
	}
	if dir != "" {
		args = append(args, "--cwd", dir)
	}
	for _, e := range s.Env {
		args = append(args, "--env", e)
	}
	if len(run) > 0 {
		args = append(append(args, "--"), run...)
	}
	return args, nil
}

func object(pairs ...string) string {
	m := map[string]string{}
	for i := 0; i+1 < len(pairs); i += 2 {
		m[pairs[i]] = pairs[i+1]
	}
	out, err := json.Marshal(m)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
	}
	return string(out)
}
