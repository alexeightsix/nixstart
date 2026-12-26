// Command workspace opens a workspace: hosts, tabs and panes, in the style of Docker Compose.
package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

const usage = `Usage:
  workspace up [NAME] [SERVICE...]   open it all, or only those and what they depend on
  workspace ls                       the workspaces there are

  -f, --file FILE    this file, in place of a NAME
  -n, --dry-run      only print what it would run

A workspace is a folder in ~/dev/nixstart/shared/rex-workspaces with a workspace.yaml. Without NAME it is the
one in this folder. What is open already stays as it is.`

// Driver is the program that a workspace opens in.
type Driver interface {
	// Connect makes a machine known. It says what it did, or nothing if there was nothing to do.
	Connect(name, address string) (string, error)
	// Opened has the names of the services that a workspace has open.
	Opened(workspace string) (map[string]bool, error)
	// Open opens a service, after those that it depends on.
	Open(workspace string, s Service) error
}

func driver(name string, dry bool) (Driver, error) {
	switch name {
	case "rex":
		return &Rex{dry: dry}, nil
	}
	return nil, fmt.Errorf("no driver %s; there is rex", name)
}

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "workspace:", err)
		os.Exit(1)
	}
}

func run(args []string) error {
	if len(args) == 0 {
		fmt.Println(usage)
		return nil
	}
	command, file, dry := args[0], "", false
	var names []string
	for args = args[1:]; len(args) > 0; args = args[1:] {
		switch a := args[0]; {
		case a == "-h" || a == "--help":
			command = a
		case a == "-n" || a == "--dry-run":
			dry = true
		case a == "-f" || a == "--file":
			if len(args) < 2 {
				return errors.New("-f needs a file")
			}
			file, args = args[1], args[1:]
		case strings.HasPrefix(a, "-"):
			return fmt.Errorf("no option %s", a)
		default:
			names = append(names, a)
		}
	}
	switch command {
	case "up":
		return up(file, names, dry)
	case "ls":
		for _, w := range workspaces() {
			fmt.Println(w)
		}
		return nil
	case "help", "-h", "--help":
		fmt.Println(usage)
		return nil
	}
	return fmt.Errorf("no command %s\n%s", command, usage)
}

func root() string {
	if dir := os.Getenv("WORKSPACES"); dir != "" {
		return dir
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "dev", "nixstart", "shared", "rex-workspaces")
}

func workspaces() (names []string) {
	files, _ := filepath.Glob(filepath.Join(root(), "*", "workspace.yaml"))
	for _, f := range files {
		names = append(names, filepath.Base(filepath.Dir(f)))
	}
	return names
}

func up(file string, only []string, dry bool) error {
	if file == "" {
		file = "workspace.yaml"
		if _, err := os.Stat(file); err != nil {
			if len(only) == 0 {
				return fmt.Errorf("which one? %s", strings.Join(workspaces(), " "))
			}
			file, only = filepath.Join(root(), only[0], file), only[1:]
		}
	}
	f, err := Load(file)
	if err != nil {
		return err
	}
	services, err := f.Order(only)
	if err != nil {
		return err
	}
	d, err := driver(f.Driver, dry)
	if err != nil {
		return err
	}
	self, _ := os.Hostname()
	self, _, _ = strings.Cut(self, ".")
	return start(d, f, services, self, dry)
}

// start goes on after a failure: one machine that is off doesn't keep the rest closed.
func start(d Driver, f *File, services []Service, self string, dry bool) error {
	var failed []error
	for _, name := range f.hosts {
		if name == self {
			continue
		}
		did, err := d.Connect(name, f.Hosts[name])
		if err != nil {
			failed = append(failed, fmt.Errorf("%s: %w", name, err))
		} else if did != "" {
			fmt.Printf("%s: %s\n", name, did)
		}
	}
	open, err := d.Opened(f.Name)
	if err != nil {
		return errors.Join(append(failed, err)...)
	}
	for _, s := range services {
		if s.Host == self { // this machine is no host to itself
			s.Host, s.WorkingDir = "", place(s.WorkingDir, "", f.folder)
		}
		if open[s.Name] {
			fmt.Printf("%s: open\n", s.Name)
			continue
		}
		if err := d.Open(f.Name, s); err != nil {
			failed = append(failed, fmt.Errorf("%s: %w", s.Name, err))
			continue
		}
		if !dry { // the driver printed what it would do
			fmt.Printf("%s: opened\n", s.Name)
		}
	}
	return errors.Join(failed...)
}
