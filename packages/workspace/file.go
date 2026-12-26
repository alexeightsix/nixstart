package main

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"go.yaml.in/yaml/v3"
)

// File is a workspace.yaml.
type File struct {
	Name     string             `yaml:"name"`   // default: the name of the folder
	Driver   string             `yaml:"driver"` // default: rex
	Hosts    map[string]string  `yaml:"hosts"`  // name: address
	Services map[string]Service `yaml:"services"`

	hosts, services []string // the names, in the order of the file
	folder          string   // where the file is
}

// Service is a tab, or with Split a pane beside the first of DependsOn.
type Service struct {
	Name       string  `yaml:"-"`
	Command    Command `yaml:"command"` // none is a shell
	WorkingDir string  `yaml:"working_dir"`
	Env        Env     `yaml:"environment"`
	DependsOn  Names   `yaml:"depends_on"`
	Host       string  `yaml:"host"`
	Split      string  `yaml:"split"`
	Size       Percent `yaml:"size"`
}

// Command is run as it is if it is a list. A line goes through a shell, as Compose does it.
type Command []string

func (c *Command) UnmarshalYAML(n *yaml.Node) error {
	if n.Kind != yaml.ScalarNode {
		return n.Decode((*[]string)(c))
	}
	if n.Tag != "!!null" {
		*c = Command{"sh", "-c", n.Value}
	}
	return nil
}

// Names is one name, a list, or the names of a map.
type Names []string

func (l *Names) UnmarshalYAML(n *yaml.Node) error {
	switch n.Kind {
	case yaml.ScalarNode:
		*l = Names{n.Value}
	case yaml.MappingNode:
		*l = keys(n)
	default:
		return n.Decode((*[]string)(l))
	}
	return nil
}

// Env holds KEY=VALUE, from a list or a map.
type Env []string

func (e *Env) UnmarshalYAML(n *yaml.Node) error {
	if n.Kind != yaml.MappingNode {
		return n.Decode((*[]string)(e))
	}
	for i := 0; i+1 < len(n.Content); i += 2 {
		*e = append(*e, n.Content[i].Value+"="+n.Content[i+1].Value)
	}
	return nil
}

// Percent is 30 or "30%".
type Percent int

func (p *Percent) UnmarshalYAML(n *yaml.Node) error {
	if _, err := fmt.Sscanf(strings.TrimSuffix(n.Value, "%"), "%d", (*int)(p)); err != nil || *p < 1 || *p > 99 {
		return fmt.Errorf("line %d: size is a percentage from 1 to 99", n.Line)
	}
	return nil
}

func keys(n *yaml.Node) (names []string) {
	for i := 0; i+1 < len(n.Content); i += 2 {
		names = append(names, n.Content[i].Value)
	}
	return names
}

// Load reads a workspace.yaml and finds what is wrong with it before anything opens.
func Load(path string) (*File, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	folder, err := filepath.Abs(filepath.Dir(path))
	if err != nil {
		return nil, err
	}
	f, err := parse(data, folder)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	return f, nil
}

func parse(data []byte, folder string) (*File, error) {
	f := &File{Name: filepath.Base(folder), Driver: "rex", folder: folder}
	d := yaml.NewDecoder(bytes.NewReader(data))
	d.KnownFields(true)
	if err := d.Decode(f); err != nil {
		return nil, err
	}
	// A Go map has no order.
	var order struct{ Hosts, Services yaml.Node }
	if err := yaml.Unmarshal(data, &order); err != nil {
		return nil, err
	}
	f.hosts, f.services = keys(&order.Hosts), keys(&order.Services)
	if len(f.hosts)+len(f.services) == 0 {
		return nil, errors.New("it has no hosts and no services")
	}
	for _, name := range f.services {
		s := f.Services[name]
		s.Name = name
		for _, d := range s.DependsOn {
			if _, ok := f.Services[d]; !ok {
				return nil, fmt.Errorf("%s: depends_on names no service: %s", name, d)
			}
		}
		if s.Split != "" && !slices.Contains([]string{"right", "left", "above", "below"}, s.Split) {
			return nil, fmt.Errorf("%s: split is right, left, above or below", name)
		}
		if s.Split != "" && len(s.DependsOn) == 0 {
			return nil, fmt.Errorf("%s: split needs depends_on, the pane to split", name)
		}
		s.WorkingDir = place(s.WorkingDir, s.Host, folder)
		f.Services[name] = s
	}
	return f, nil
}

// place makes a folder absolute. One on another machine is for that machine to find.
func place(dir, host, folder string) string {
	if host != "" {
		return dir
	}
	if dir == "~" || strings.HasPrefix(dir, "~/") {
		home, _ := os.UserHomeDir()
		return filepath.Join(home, dir[1:])
	}
	if filepath.IsAbs(dir) {
		return dir
	}
	return filepath.Join(folder, dir)
}

// Order is the services with those names, or all, each after what it depends on.
func (f *File) Order(only []string) ([]Service, error) {
	if len(only) == 0 {
		only = f.services
	}
	var out []Service
	done, doing := map[string]bool{}, map[string]bool{}
	var visit func(string) error
	visit = func(name string) error {
		s, ok := f.Services[name]
		switch {
		case !ok:
			return fmt.Errorf("no service %s", name)
		case done[name]:
			return nil
		case doing[name]:
			return fmt.Errorf("%s depends on itself", name)
		}
		doing[name] = true
		for _, d := range s.DependsOn {
			if err := visit(d); err != nil {
				return err
			}
		}
		done[name] = true
		out = append(out, s)
		return nil
	}
	for _, name := range only {
		if err := visit(name); err != nil {
			return nil, err
		}
	}
	return out, nil
}
