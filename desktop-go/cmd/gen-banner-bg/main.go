// 从 photomate_banner.png 左右/顶部背景区域采样，生成 photomate_banner_bg.png
package main

import (
	"bytes"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
)

func main() {
	root := filepath.Join("..", "..")
	bannerPath := filepath.Join(root, "internal", "app", "assets", "photomate_banner.png")
	outPath := filepath.Join(root, "internal", "app", "assets", "photomate_banner_bg.png")

	data, err := os.ReadFile(bannerPath)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	src, _, err := image.Decode(bytes.NewReader(data))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}

	bg := buildBackgroundFromBanner(src)
	bg = boxBlur(bg, 2)
	f, err := os.Create(outPath)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer f.Close()
	if err := png.Encode(f, bg); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	b := bg.Bounds()
	fmt.Printf("wrote %s (%dx%d)\n", outPath, b.Dx(), b.Dy())
}

func buildBackgroundFromBanner(src image.Image) *image.RGBA {
	b := src.Bounds()
	w, h := b.Dx(), b.Dy()
	out := image.NewRGBA(image.Rect(0, 0, w, h))

	stripW := w / 20
	if stripW < 12 {
		stripW = 12
	}
	topH := h / 5
	if topH < 8 {
		topH = 8
	}
	// 顶部采样仅取左右角，避开中间人物
	cornerW := w / 4

	leftCol := make([]color.NRGBA, h)
	rightCol := make([]color.NRGBA, h)
	topLeft := avgRect(src, b.Min.X, b.Min.Y, cornerW, topH)
	topRight := avgRect(src, b.Max.X-cornerW, b.Min.Y, cornerW, topH)

	for y := 0; y < h; y++ {
		leftCol[y] = avgRect(src, b.Min.X, b.Min.Y+y, stripW, 1)
		rightCol[y] = avgRect(src, b.Max.X-stripW, b.Min.Y+y, stripW, 1)
	}

	for y := 0; y < h; y++ {
		vertT := float64(y) / float64(h-1)
		for x := 0; x < w; x++ {
			horizT := float64(x) / float64(w-1)
			row := lerpNRGBA(leftCol[y], rightCol[y], horizT)
			top := lerpNRGBA(topLeft, topRight, horizT)
			// 顶部天空色影响上半部分，下半部分以左右边缘为主
			skyW := 1.0 - vertT*vertT
			c := lerpNRGBA(row, top, skyW*0.45)
			out.Set(x, y, c)
		}
	}
	return out
}

func boxBlur(src *image.RGBA, radius int) *image.RGBA {
	b := src.Bounds()
	w, h := b.Dx(), b.Dy()
	dst := image.NewRGBA(b)
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			var r, g, bl, n uint32
			for dy := -radius; dy <= radius; dy++ {
				for dx := -radius; dx <= radius; dx++ {
					px, py := x+dx, y+dy
					if px < 0 || px >= w || py < 0 || py >= h {
						continue
					}
					c := src.RGBAAt(px, py)
					r += uint32(c.R)
					g += uint32(c.G)
					bl += uint32(c.B)
					n++
				}
			}
			dst.SetRGBA(x, y, color.RGBA{
				R: uint8(r / n),
				G: uint8(g / n),
				B: uint8(bl / n),
				A: 255,
			})
		}
	}
	return dst
}

func avgRect(img image.Image, x, y, rw, rh int) color.NRGBA {
	b := img.Bounds()
	var r, g, bl, n uint32
	for dy := 0; dy < rh; dy++ {
		for dx := 0; dx < rw; dx++ {
			px, py := x+dx, y+dy
			if px < b.Min.X || px >= b.Max.X || py < b.Min.Y || py >= b.Max.Y {
				continue
			}
			c := img.At(px, py)
			cr, cg, cb, _ := c.RGBA()
			r += cr >> 8
			g += cg >> 8
			bl += cb >> 8
			n++
		}
	}
	if n == 0 {
		return color.NRGBA{R: 26, G: 39, B: 68, A: 255}
	}
	return color.NRGBA{
		R: uint8(r / n),
		G: uint8(g / n),
		B: uint8(bl / n),
		A: 255,
	}
}

func lerpNRGBA(a, b color.NRGBA, t float64) color.NRGBA {
	if t < 0 {
		t = 0
	}
	if t > 1 {
		t = 1
	}
	lf := 1 - t
	return color.NRGBA{
		R: uint8(float64(a.R)*lf + float64(b.R)*t),
		G: uint8(float64(a.G)*lf + float64(b.G)*t),
		B: uint8(float64(a.B)*lf + float64(b.B)*t),
		A: 255,
	}
}
