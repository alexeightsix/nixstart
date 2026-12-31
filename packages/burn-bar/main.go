// burn-bar shows the usage limits of Claude, Codex and Neon in the Mac's menu bar, read from burn
// (the usage dashboard on the server): each provider's mark with its figure in the bar, and every
// limit in the menu. All the decisions, and so all the tests, are in package bar; this file is the
// macOS shell.
//
// `burn-bar -print` prints what the menu would show and exits, for checking without a screen.
// `burn-bar -render DIR` draws the bar over a light and a dark menu bar into DIR/bar-light.png and
// bar-dark.png (scale 2, and 6 for a close look): what to look at to judge the marks.
// `burn-bar -uitest` really builds the menu bar item, reads it back from AppKit, prints that and exits
// (run it in a graphical session): the check that the item exists, has its mark, its label and its menu.
package main

/*
#cgo CFLAGS: -x objective-c -fobjc-arc
#cgo LDFLAGS: -framework Cocoa
#include <stdlib.h>
void bar_run(void);
void bar_mark(const char *name, int scale, const void *data, int length);
void bar_set(const char *title, const char *json, const char *segmentsJson, const char *spoken);
int bar_render(const char *path, const char *title, const char *segmentsJson, int dark, int scale);
char *bar_dump(void);
*/
import "C"

import (
	"context"
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sync"
	"time"
	"unsafe"

	"github.com/alexeightsix/nixstart/packages/burn-bar/bar"
)

const defaultURL = "http://server.tailc159c9.ts.net:8888"

// The marks, from tools/mkicons: icons/<provider>@<scale>x.png.
//
//go:embed icons/*.png
var iconFiles embed.FS

var (
	client            *bar.Client
	mu                sync.Mutex // one poll at a time
	lastAsk, lastGood time.Time
)

func loadMarks() {
	for _, name := range []string{"claude", "codex", "neon"} {
		for scale := 1; scale <= 3; scale++ {
			data, err := iconFiles.ReadFile(fmt.Sprintf("icons/%s@%dx.png", name, scale))
			if err != nil {
				log.Printf("mark %s@%dx: %v", name, scale, err)
				continue
			}
			cname := C.CString(name)
			C.bar_mark(cname, C.int(scale), unsafe.Pointer(&data[0]), C.int(len(data)))
			C.free(unsafe.Pointer(cname))
		}
	}
}

func snapshot() (*bar.Snapshot, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	return client.Snapshot(ctx)
}

// poll reads burn and redraws. burn collects only when asked, so when its snapshot is old (or the
// menu's Refresh now was clicked) the bar asks, at most every few minutes.
func poll(ask bool) {
	mu.Lock()
	defer mu.Unlock()
	snap, err := snapshot()
	if err == nil && (ask || bar.NeedsRefresh(snap, lastAsk, time.Now())) {
		lastAsk = time.Now()
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
		if e := client.Refresh(ctx); e != nil {
			log.Printf("refresh: %v", e) // "a refresh is already running" lands here, and is fine
		}
		cancel()
		if s, e := snapshot(); e == nil {
			snap = s
		}
	}
	if err == nil {
		lastGood = time.Now()
	}
	show(bar.Build(snap, err, lastGood, time.Now()))
}

func show(m bar.Model) {
	items, _ := json.Marshal(m.Items)
	segments, _ := json.Marshal(m.Segments)
	title, itemsC, segC, spoken := C.CString(m.Title), C.CString(string(items)), C.CString(string(segments)), C.CString(m.Spoken)
	C.bar_set(title, itemsC, segC, spoken)
	for _, p := range []*C.char{title, itemsC, segC, spoken} {
		C.free(unsafe.Pointer(p))
	}
}

//export barClicked
func barClicked(action *C.char) {
	switch C.GoString(action) {
	case "open":
		exec.Command("/usr/bin/open", client.Base).Start()
	case "refresh":
		go poll(true)
	}
}

func render(dir string, m bar.Model) {
	segments, _ := json.Marshal(m.Segments)
	title, segC := C.CString(m.Title), C.CString(string(segments))
	defer C.free(unsafe.Pointer(title))
	defer C.free(unsafe.Pointer(segC))
	for _, shot := range []struct {
		name  string
		dark  int
		scale int
	}{{"bar-light", 0, 2}, {"bar-dark", 1, 2}, {"bar-light-zoom", 0, 6}, {"bar-dark-zoom", 1, 6}} {
		path := C.CString(filepath.Join(dir, shot.name+".png"))
		if C.bar_render(path, title, segC, C.int(shot.dark), C.int(shot.scale)) != 0 {
			log.Printf("could not write %s", shot.name)
		}
		C.free(unsafe.Pointer(path))
	}
}

func main() {
	log.SetFlags(0)
	base := os.Getenv("BURN_URL")
	if base == "" {
		base = defaultURL
	}
	url := flag.String("url", base, "burn's address, as burn lets it in")
	print := flag.Bool("print", false, "print the title and menu once, and exit")
	renderDir := flag.String("render", "", "draw the bar over a light and a dark menu bar into this directory, and exit")
	uitest := flag.Bool("uitest", false, "build the real menu bar item, print what AppKit holds, and exit")
	flag.Parse()
	client = bar.NewClient(*url)

	if *print || *renderDir != "" {
		snap, err := snapshot()
		var good time.Time
		if err == nil {
			good = time.Now()
		}
		m := bar.Build(snap, err, good, time.Now())
		if *renderDir != "" {
			loadMarks()
			render(*renderDir, m)
		}
		fmt.Println("TITLE:", m.Title)
		fmt.Println("SPOKEN:", m.Spoken)
		for _, i := range m.Items {
			switch i.Kind {
			case "separator":
				fmt.Println("  ----")
			case "header":
				fmt.Println(" ", i.Text)
			case "action":
				fmt.Println("  [" + i.Text + "]")
			default:
				fmt.Println("    ", i.Text)
			}
		}
		if err != nil {
			os.Exit(1)
		}
		return
	}

	runtime.LockOSThread() // AppKit wants the first thread
	loadMarks()
	if *uitest {
		lastAsk = time.Now() // a test only reads: never ask burn to collect
		go func() {
			poll(false)
			time.Sleep(2 * time.Second) // let AppKit lay the item out
			dump := C.bar_dump()
			fmt.Println(C.GoString(dump))
			C.free(unsafe.Pointer(dump))
			os.Exit(0)
		}()
		C.bar_run()
		return
	}
	go func() {
		for ; ; time.Sleep(time.Minute) {
			poll(false)
		}
	}()
	C.bar_run()
}
