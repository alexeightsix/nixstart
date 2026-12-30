// mkicons builds the provider marks the menu bar shows, as template images (black on transparent,
// which macOS draws in the menu bar's own colour): icons/<name>@1x.png, @2x.png and @3x.png.
// Standard library only, no network: run it again to rebuild after changing a source or a size.
//
//	go run ./tools/mkicons -src DIR -out icons [-preview sheet.png] [-check-gemini official32.png]
//
// Sources, all marks the user already has on this Mac (see icons/SOURCES.md):
//
//	claude-3x.png      Claude.app  Resources/TrayIconTemplate@3x.png   Anthropic's own menu bar mark
//	codex-dark.png     ChatGPT.app Resources/icon-codex-dark-color.png the Codex app icon; the cloud with its
//	                   >_ cut out is taken from it
//	gemini-vec-1024.png the Gemini sparkle, rendered from its vector path, checked against Google's
//	                   gemini.icns with -check-gemini
package main

import (
	"crypto/sha256"
	"flag"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"log"
	"math"
	"os"
	"path/filepath"
)

type mask struct {
	w, h int
	a    []float32
}

func newMask(w, h int) mask { return mask{w, h, make([]float32, w*h)} }

func readPNG(path string) *image.NRGBA {
	f, err := os.Open(path)
	if err != nil {
		log.Fatal(err)
	}
	defer f.Close()
	img, err := png.Decode(f)
	if err != nil {
		log.Fatalf("%s: %v", path, err)
	}
	b := img.Bounds()
	out := image.NewNRGBA(image.Rect(0, 0, b.Dx(), b.Dy()))
	for y := 0; y < b.Dy(); y++ {
		for x := 0; x < b.Dx(); x++ {
			out.Set(x, y, color.NRGBAModel.Convert(img.At(b.Min.X+x, b.Min.Y+y)))
		}
	}
	return out
}

func alphaOf(img *image.NRGBA) mask {
	b := img.Bounds()
	m := newMask(b.Dx(), b.Dy())
	for y := 0; y < m.h; y++ {
		for x := 0; x < m.w; x++ {
			m.a[y*m.w+x] = float32(img.NRGBAAt(x, y).A) / 255
		}
	}
	return m
}

func (m mask) bbox(th float32) (x0, y0, x1, y1 int) {
	x0, y0, x1, y1 = m.w, m.h, 0, 0
	for y := 0; y < m.h; y++ {
		for x := 0; x < m.w; x++ {
			if m.a[y*m.w+x] > th {
				x0, y0 = min(x0, x), min(y0, y)
				x1, y1 = max(x1, x+1), max(y1, y+1)
			}
		}
	}
	return
}

func (m mask) crop(x0, y0, x1, y1 int) mask {
	c := newMask(x1-x0, y1-y0)
	for y := 0; y < c.h; y++ {
		copy(c.a[y*c.w:(y+1)*c.w], m.a[(y0+y)*m.w+x0:(y0+y)*m.w+x1])
	}
	return c
}

func lanczos3(x float64) float64 {
	if x == 0 {
		return 1
	}
	if x <= -3 || x >= 3 {
		return 0
	}
	p := math.Pi * x
	return 3 * math.Sin(p) * math.Sin(p/3) / (p * p)
}

// resizeAxis resamples one axis with a Lanczos filter widened for shrinking, so edges stay clean
// (no aliasing) when a 1024 px source becomes a 16 px mark.
func resizeAxis(src mask, n int, horizontal bool) mask {
	sw, sh := src.w, src.h
	var dst mask
	srcN := sh
	if horizontal {
		srcN = sw
		dst = newMask(n, sh)
	} else {
		dst = newMask(sw, n)
	}
	ratio := float64(srcN) / float64(n)
	scale := math.Max(1, ratio)
	support := 3 * scale
	for d := 0; d < n; d++ {
		center := (float64(d) + 0.5) * ratio
		lo, hi := int(math.Floor(center-support)), int(math.Ceil(center+support))
		var weights []float64
		sum := 0.0
		for i := lo; i <= hi; i++ {
			w := lanczos3((float64(i) + 0.5 - center) / scale)
			weights = append(weights, w)
			sum += w
		}
		lines := sh
		if !horizontal {
			lines = sw
		}
		for l := 0; l < lines; l++ {
			v := 0.0
			for k, i := range makeRange(lo, hi) {
				j := min(max(i, 0), srcN-1)
				if horizontal {
					v += weights[k] * float64(src.a[l*sw+j])
				} else {
					v += weights[k] * float64(src.a[j*sw+l])
				}
			}
			v /= sum
			v = math.Max(0, math.Min(1, v))
			if horizontal {
				dst.a[l*n+d] = float32(v)
			} else {
				dst.a[d*sw+l] = float32(v)
			}
		}
	}
	return dst
}

func makeRange(lo, hi int) []int {
	r := make([]int, 0, hi-lo+1)
	for i := lo; i <= hi; i++ {
		r = append(r, i)
	}
	return r
}

func resize(src mask, dw, dh int) mask {
	return resizeAxis(resizeAxis(src, dw, true), dh, false)
}

// codexMark takes the cloud, with the >_ cut out of it, from the Codex app icon art. In that art the
// cloud is blue (blue well above red), the plate around it is grey, and the >_ is near white and
// fully inside the cloud.
func codexMark(img *image.NRGBA) mask {
	w, h := img.Bounds().Dx(), img.Bounds().Dy()
	core := make([]bool, w*h)
	bright := make([]bool, w*h)
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			c := img.NRGBAAt(x, y)
			// blue well above red: the cloud, its pale rim included; the grey plate and its shadow are not
			core[y*w+x] = int(c.B)-int(c.R) >= 24 && c.A > 128
			bright[y*w+x] = min(int(c.R), min(int(c.G), int(c.B))) >= 165 && c.A > 128
		}
	}
	// What the outside can reach without crossing the cloud: everything else is cloud or glyph.
	reach := make([]bool, w*h)
	var stack []int
	push := func(i int) {
		if !reach[i] && !core[i] {
			reach[i] = true
			stack = append(stack, i)
		}
	}
	for x := 0; x < w; x++ {
		push(x)
		push((h-1)*w + x)
	}
	for y := 0; y < h; y++ {
		push(y * w)
		push(y*w + w - 1)
	}
	for len(stack) > 0 {
		i := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		x, y := i%w, i/w
		if x > 0 {
			push(i - 1)
		}
		if x < w-1 {
			push(i + 1)
		}
		if y > 0 {
			push(i - w)
		}
		if y < h-1 {
			push(i + w)
		}
	}
	// The >_ is the pale part well inside the cloud: far from its edge, where the pale rim is.
	near := dilateSquare(reach, w, h, 70)
	glyph := make([]bool, w*h)
	for i := range glyph {
		x, y := i%w, i/w // the prompt sits in the middle band of the art: the cloud's pale highlights are not it
		glyph[i] = !near[i] && bright[i] && x >= 330 && x <= 700 && y >= 385 && y <= 645
	}
	// At menu bar size the strokes must still read: cut the prompt out bolder than the art draws it.
	glyph = dilate(glyph, w, h, 16)
	// A cloud edge without the pixel-level ragged bits the art's glow leaves: round the silhouette off.
	sil := make([]bool, w*h)
	for i := range sil {
		sil[i] = !reach[i]
	}
	sil = erodeSquare(dilateSquare(sil, w, h, 6), w, h, 6)
	m := newMask(w, h)
	for i := range m.a {
		if sil[i] && !glyph[i] {
			m.a[i] = 1
		}
	}
	return m
}

// dilateSquare grows a mask by r pixels in a square, in linear time (prefix counts along each axis).
func dilateSquare(b []bool, w, h, r int) []bool {
	pass := func(in []bool, rows, cols int, at func(line, i int) int) []bool {
		out := make([]bool, len(in))
		for l := 0; l < rows; l++ {
			prefix := make([]int, cols+1)
			for i := 0; i < cols; i++ {
				prefix[i+1] = prefix[i]
				if in[at(l, i)] {
					prefix[i+1]++
				}
			}
			for i := 0; i < cols; i++ {
				lo, hi := max(0, i-r), min(cols, i+r+1)
				out[at(l, i)] = prefix[hi]-prefix[lo] > 0
			}
		}
		return out
	}
	hor := pass(b, h, w, func(l, i int) int { return l*w + i })
	return pass(hor, w, h, func(l, i int) int { return i*w + l })
}

func erodeSquare(b []bool, w, h, r int) []bool {
	inv := make([]bool, len(b))
	for i := range b {
		inv[i] = !b[i]
	}
	grown := dilateSquare(inv, w, h, r)
	out := make([]bool, len(b))
	for i := range b {
		out[i] = !grown[i]
	}
	return out
}

func dilate(b []bool, w, h, r int) []bool {
	out := make([]bool, len(b))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			if !b[y*w+x] {
				continue
			}
			for dy := -r; dy <= r; dy++ {
				for dx := -r; dx <= r; dx++ {
					nx, ny := x+dx, y+dy
					if nx >= 0 && ny >= 0 && nx < w && ny < h && dx*dx+dy*dy <= r*r {
						out[ny*w+nx] = true
					}
				}
			}
		}
	}
	return out
}

// A mark: its mask, the canvas it sits in and the box (in points) the drawing may fill. Optical
// sizes differ on purpose: a thin-pointed star needs more height than a round blossom to weigh the same.
type mark struct {
	name             string
	src              mask
	canvasW, canvasH int
	boxW, boxH       float64
}

func (mk mark) render(scale int) mask {
	x0, y0, x1, y1 := mk.src.bbox(0.02)
	c := mk.src.crop(x0, y0, x1, y1)
	fit := math.Min(mk.boxW/float64(c.w), mk.boxH/float64(c.h)) // points per source pixel
	tw, th := int(math.Round(float64(c.w)*fit*float64(scale))), int(math.Round(float64(c.h)*fit*float64(scale)))
	out := newMask(mk.canvasW*scale, mk.canvasH*scale)
	// A mark centres exactly on the pixel grid only if the space around it splits evenly.
	if (out.w-tw)%2 != 0 {
		tw--
	}
	if (out.h-th)%2 != 0 {
		th--
	}
	r := resize(c, tw, th)
	ox, oy := (out.w-tw)/2, (out.h-th)/2
	for y := 0; y < th; y++ {
		for x := 0; x < tw; x++ {
			out.a[(oy+y)*out.w+ox+x] = r.a[y*tw+x]
		}
	}
	return out
}

func writeMask(path string, m mask) {
	img := image.NewNRGBA(image.Rect(0, 0, m.w, m.h))
	for y := 0; y < m.h; y++ {
		for x := 0; x < m.w; x++ {
			img.SetNRGBA(x, y, color.NRGBA{0, 0, 0, uint8(math.Round(float64(m.a[y*m.w+x]) * 255))})
		}
	}
	f, err := os.Create(path)
	if err != nil {
		log.Fatal(err)
	}
	defer f.Close()
	if err := png.Encode(f, img); err != nil {
		log.Fatal(err)
	}
}

func sum(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		log.Fatal(err)
	}
	return fmt.Sprintf("%x", sha256.Sum256(b))[:16]
}

// preview: every mark at 2x, drawn black on a light menu bar and white on a dark one, enlarged 6x.
func preview(path string, marks []mark) {
	const zoom, pad = 6, 6
	cellW := 0
	for _, mk := range marks {
		cellW += mk.canvasW*2 + pad
	}
	h := 16*2 + 2*pad
	img := image.NewNRGBA(image.Rect(0, 0, (cellW+pad)*zoom, (h*2)*zoom))
	for band, bg := range []color.NRGBA{{236, 236, 236, 255}, {38, 38, 38, 255}} {
		fg := []uint8{0, 255}[band]
		for y := 0; y < h*zoom; y++ {
			for x := 0; x < img.Bounds().Dx(); x++ {
				img.SetNRGBA(x, band*h*zoom+y, bg)
			}
		}
		x := pad
		for _, mk := range marks {
			m := mk.render(2)
			for y := 0; y < m.h; y++ {
				for px := 0; px < m.w; px++ {
					a := float64(m.a[y*m.w+px])
					for zy := 0; zy < zoom; zy++ {
						for zx := 0; zx < zoom; zx++ {
							dx, dy := (x+px)*zoom+zx, (band*h+pad+y)*zoom+zy
							b := img.NRGBAAt(dx, dy)
							img.SetNRGBA(dx, dy, color.NRGBA{
								uint8(float64(b.R)*(1-a) + float64(fg)*a), uint8(float64(b.G)*(1-a) + float64(fg)*a), uint8(float64(b.B)*(1-a) + float64(fg)*a), 255})
						}
					}
				}
			}
			x += mk.canvasW*2 + pad
		}
	}
	f, _ := os.Create(path)
	defer f.Close()
	png.Encode(f, img)
}

// iou: how much two marks overlap once both are cropped to their own bounds and brought to the
// same size: 1 is identical.
func iou(a, b mask) float64 {
	norm := func(m mask) mask {
		x0, y0, x1, y1 := m.bbox(0.05)
		return resize(m.crop(x0, y0, x1, y1), 64, 64)
	}
	na, nb := norm(a), norm(b)
	inter, union := 0.0, 0.0
	for i := range na.a {
		x, y := na.a[i] > 0.5, nb.a[i] > 0.5
		if x && y {
			inter++
		}
		if x || y {
			union++
		}
	}
	return inter / union
}

func main() {
	src := flag.String("src", ".", "directory with the source images")
	out := flag.String("out", "icons", "directory for the marks")
	prev := flag.String("preview", "", "write a preview sheet to this file")
	gem := flag.String("check-gemini", "", "compare the Gemini mark with this official PNG and print the overlap")
	fit := flag.String("fit-gemini", "", "fit the Gemini star's curvature to this official PNG and print it")
	gemP := flag.Float64("gemini-p", 0, "build the Gemini mark as a star with this curvature instead of from gemini-vec-1024.png")
	flag.Parse()
	in := func(n string) string { return filepath.Join(*src, n) }

	claude := alphaOf(readPNG(in("claude-3x.png")))
	codex := codexMark(readPNG(in("codex-dark.png")))
	var gemini mask
	if *gemP > 0 {
		gemini = star(*gemP, 1024)
	} else {
		gemini = alphaOf(readPNG(in("gemini-vec-1024.png")))
	}
	if *fit != "" {
		official := officialGemini(*fit)
		best, bestP := 0.0, 0.0
		for p := 0.30; p <= 1.001; p += 0.01 {
			if v := iou(star(p, 256), official); v > best {
				best, bestP = v, p
			}
		}
		fmt.Printf("best star curvature p=%.2f, overlap with Google's icon %.3f\n", bestP, best)
	}
	marks := []mark{
		{"claude", claude, 16, 16, 14.5, 14.5},
		{"codex", codex, 20, 16, 18, 13.5},
		{"neon", gemini, 16, 16, 14.5, 14.5},
	}
	if *gem != "" {
		// Google's bitmap sits on an opaque white plate: its mark is the coloured, non-white part.
		img := readPNG(*gem)
		official := newMask(img.Bounds().Dx(), img.Bounds().Dy())
		for y := 0; y < official.h; y++ {
			for x := 0; x < official.w; x++ {
				c := img.NRGBAAt(x, y)
				if c.A > 128 && min(int(c.R), min(int(c.G), int(c.B))) < 225 { // not white
					official.a[y*official.w+x] = 1
				}
			}
		}
		fmt.Printf("Gemini vector vs Google's own icon: overlap %.3f (1 = identical)\n", iou(gemini, official))
	}
	if err := os.MkdirAll(*out, 0o755); err != nil {
		log.Fatal(err)
	}
	for _, mk := range marks {
		for s := 1; s <= 3; s++ {
			writeMask(filepath.Join(*out, fmt.Sprintf("%s@%dx.png", mk.name, s)), mk.render(s))
		}
	}
	for _, n := range []string{"claude-3x.png", "codex-dark.png", "gemini-vec-1024.png"} {
		fmt.Printf("source %-20s sha256 %s\n", n, sum(in(n)))
	}
	if *prev != "" {
		preview(*prev, marks)
	}
}

// star is a four-point star, |x|^p + |y|^p <= 1: concave for p < 1, with the points on the axes.
// The Gemini sparkle is this family; p is fitted to Google's own bitmap (-fit-gemini), because the
// vector path found elsewhere is a thinner star than the one Google ships.
func star(p float64, n int) mask {
	const ss = 4
	m := newMask(n, n)
	for y := 0; y < n; y++ {
		for x := 0; x < n; x++ {
			in := 0
			for sy := 0; sy < ss; sy++ {
				for sx := 0; sx < ss; sx++ {
					u := (float64(x)+(float64(sx)+0.5)/ss)/float64(n)*2 - 1
					v := (float64(y)+(float64(sy)+0.5)/ss)/float64(n)*2 - 1
					if math.Pow(math.Abs(u), p)+math.Pow(math.Abs(v), p) <= 1 {
						in++
					}
				}
			}
			m.a[y*n+x] = float32(in) / (ss * ss)
		}
	}
	return m
}

func officialGemini(path string) mask {
	// Google's bitmap sits on an opaque white plate: its mark is the non-white part.
	img := readPNG(path)
	m := newMask(img.Bounds().Dx(), img.Bounds().Dy())
	for y := 0; y < m.h; y++ {
		for x := 0; x < m.w; x++ {
			c := img.NRGBAAt(x, y)
			if c.A > 128 && min(int(c.R), min(int(c.G), int(c.B))) < 225 {
				m.a[y*m.w+x] = 1
			}
		}
	}
	return m
}
