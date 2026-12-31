package bar

import (
	"image"
	"image/png"
	"os"
	"path/filepath"
	"testing"
)

// The marks are template images, so they must be what macOS needs to tint them: black on
// transparent, the right size at each scale, centred in their canvas, and about equal in weight so
// no provider looks heavier than another. These read the files that main.go embeds.
func TestProviderMarksAreCleanTemplatesAtEveryScale(t *testing.T) {
	canvas := map[string][2]int{"claude": {16, 16}, "codex": {20, 16}, "neon": {16, 16}}
	weight := map[string]float64{}
	for name, size := range canvas {
		for scale := 1; scale <= 3; scale++ {
			path := filepath.Join("..", "icons", name+"@"+string(rune('0'+scale))+"x.png")
			f, err := os.Open(path)
			if err != nil {
				t.Fatalf("%s: %v", path, err)
			}
			img, err := png.Decode(f)
			f.Close()
			if err != nil {
				t.Fatalf("%s: %v", path, err)
			}
			b := img.Bounds()
			if b.Dx() != size[0]*scale || b.Dy() != size[1]*scale {
				t.Errorf("%s is %dx%d px, want %dx%d", path, b.Dx(), b.Dy(), size[0]*scale, size[1]*scale)
			}
			sum, minX, minY, maxX, maxY := 0.0, b.Dx(), b.Dy(), 0, 0
			for y := 0; y < b.Dy(); y++ {
				for x := 0; x < b.Dx(); x++ {
					r, g, bl, a := img.At(x, y).RGBA()
					if a > 0 && (r != 0 || g != 0 || bl != 0) {
						t.Fatalf("%s has a coloured pixel at %d,%d: a template is black and transparent", path, x, y)
					}
					if a > 0x2000 {
						minX, minY, maxX, maxY = min(minX, x), min(minY, y), max(maxX, x+1), max(maxY, y+1)
					}
					sum += float64(a) / 65535
				}
			}
			if sum == 0 {
				t.Fatalf("%s is empty", path)
			}
			// Centred, with a little air on every side (a mark touching the edge is clipped by the bar).
			left, right := minX, b.Dx()-maxX
			top, bottom := minY, b.Dy()-maxY
			if abs(left-right) > scale+1 || abs(top-bottom) > scale+1 {
				t.Errorf("%s is off centre: margins l%d r%d t%d b%d", path, left, right, top, bottom)
			}
			if left < 1 || top < 1 {
				t.Errorf("%s touches its canvas edge", path)
			}
			if scale == 2 {
				weight[name] = sum / float64(b.Dx()*b.Dy())
			}
		}
	}
	// Optical balance: ink per mark within a factor of 2.2 of each other.
	lo, hi := 2.0, 0.0
	for _, w := range weight {
		lo, hi = min(lo, w), max(hi, w)
	}
	if hi/lo > 2.2 {
		t.Errorf("marks differ too much in weight: %v", weight)
	}
}

func abs(v int) int {
	if v < 0 {
		return -v
	}
	return v
}

var _ image.Image // image is used through png.Decode
