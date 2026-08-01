package app

import (
	"image"
	"image/color"
	"math"
	"sync"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/driver/desktop"
	"fyne.io/fyne/v2/theme"
	"fyne.io/fyne/v2/widget"
)

// FancyStyle 美化按钮视觉样式（仅用 Fyne 原生 canvas，无第三方 UI 库）。
type FancyStyle int

const (
	// FancyPrimary 主操作（高对比渐变）
	FancyPrimary FancyStyle = iota
	// FancySecondary 次要操作
	FancySecondary
)

// FancyButton 圆角渐变按钮：hover 变色、按压缩放、自定义边框、文字阴影。
type FancyButton struct {
	widget.BaseWidget
	Text     string
	Style    FancyStyle
	OnTapped func()

	mu      sync.Mutex
	hovered bool
	pressed bool
	scale   float32
	anim    *fyne.Animation
}

var (
	_ fyne.Tappable      = (*FancyButton)(nil)
	_ desktop.Hoverable  = (*FancyButton)(nil)
	_ desktop.Mouseable  = (*FancyButton)(nil)
	_ desktop.Cursorable = (*FancyButton)(nil)
)

// NewFancyButton 创建次要样式美化按钮。
func NewFancyButton(text string, tapped func()) *FancyButton {
	return newFancyButton(text, FancySecondary, tapped)
}

// NewPrimaryFancyButton 创建主样式美化按钮。
func NewPrimaryFancyButton(text string, tapped func()) *FancyButton {
	return newFancyButton(text, FancyPrimary, tapped)
}

func newFancyButton(text string, style FancyStyle, tapped func()) *FancyButton {
	b := &FancyButton{
		Text:     text,
		Style:    style,
		OnTapped: tapped,
		scale:    1,
	}
	b.ExtendBaseWidget(b)
	return b
}

// SetText 更新按钮文案。
func (b *FancyButton) SetText(text string) {
	b.Text = text
	b.Refresh()
}

// CreateRenderer 实现 fyne.Widget。
func (b *FancyButton) CreateRenderer() fyne.WidgetRenderer {
	b.ExtendBaseWidget(b)
	if b.scale == 0 {
		b.scale = 1
	}

	fill := canvas.NewRaster(func(w, h int) image.Image {
		return b.renderFill(w, h)
	})
	border := canvas.NewRectangle(color.Transparent)
	border.CornerRadius = fancyCornerRadius
	border.StrokeWidth = fancyBorderWidth

	shadow := canvas.NewText(b.Text, color.NRGBA{R: 15, G: 23, B: 42, A: 28})
	shadow.TextStyle = fyne.TextStyle{Bold: true}
	shadow.Alignment = fyne.TextAlignCenter

	label := canvas.NewText(b.Text, rgb(30, 41, 59))
	label.TextStyle = fyne.TextStyle{Bold: true}
	label.Alignment = fyne.TextAlignCenter

	r := &fancyButtonRenderer{
		btn:    b,
		fill:   fill,
		border: border,
		shadow: shadow,
		label:  label,
		objects: []fyne.CanvasObject{
			fill, border, shadow, label,
		},
	}
	r.applyColors()
	return r
}

func (b *FancyButton) Tapped(*fyne.PointEvent) {
	if b.OnTapped != nil {
		b.OnTapped()
	}
}

func (b *FancyButton) TappedSecondary(*fyne.PointEvent) {}

// Cursor 悬停时显示手型光标。
func (b *FancyButton) Cursor() desktop.Cursor {
	return desktop.PointerCursor
}

func (b *FancyButton) MouseIn(*desktop.MouseEvent) {
	b.mu.Lock()
	b.hovered = true
	b.mu.Unlock()
	b.Refresh()
}

func (b *FancyButton) MouseOut() {
	b.mu.Lock()
	b.hovered = false
	b.pressed = false
	b.mu.Unlock()
	b.animateScale(1)
	b.Refresh()
}

func (b *FancyButton) MouseMoved(*desktop.MouseEvent) {}

func (b *FancyButton) MouseDown(*desktop.MouseEvent) {
	b.mu.Lock()
	b.pressed = true
	b.mu.Unlock()
	b.animateScale(0.94)
	b.Refresh()
}

func (b *FancyButton) MouseUp(*desktop.MouseEvent) {
	b.mu.Lock()
	b.pressed = false
	hovered := b.hovered
	b.mu.Unlock()
	if hovered {
		b.animateScale(1)
	}
	b.Refresh()
}

func (b *FancyButton) animateScale(to float32) {
	b.mu.Lock()
	if b.anim != nil {
		b.anim.Stop()
		b.anim = nil
	}
	from := b.scale
	b.mu.Unlock()
	if from == to {
		return
	}
	anim := fyne.NewAnimation(120*time.Millisecond, func(f float32) {
		b.mu.Lock()
		b.scale = from + (to-from)*f
		b.mu.Unlock()
		b.Refresh()
	})
	b.mu.Lock()
	b.anim = anim
	b.mu.Unlock()
	anim.Start()
}

func (b *FancyButton) stateColors() (c1, c2, border, text color.Color) {
	b.mu.Lock()
	hovered := b.hovered
	pressed := b.pressed
	b.mu.Unlock()

	// 浅色系：简洁浅底 + 深色字
	text = rgb(30, 41, 59)
	switch b.Style {
	case FancyPrimary:
		if pressed {
			return rgb(186, 230, 253), rgb(165, 243, 252), rgba(14, 116, 144, 140), text
		}
		if hovered {
			return rgb(224, 242, 254), rgb(207, 250, 254), rgba(14, 116, 144, 120), text
		}
		return rgb(240, 249, 255), rgb(236, 254, 255), rgba(125, 211, 252, 180), text
	default:
		if pressed {
			return rgb(226, 232, 240), rgb(203, 213, 225), rgba(100, 116, 139, 140), text
		}
		if hovered {
			return rgb(248, 250, 252), rgb(241, 245, 249), rgba(148, 163, 184, 160), text
		}
		return rgb(255, 255, 255), rgb(248, 250, 252), rgba(203, 213, 225, 220), text
	}
}

func (b *FancyButton) renderFill(w, h int) image.Image {
	if w < 1 {
		w = 1
	}
	if h < 1 {
		h = 1
	}
	c1, c2, _, _ := b.stateColors()
	r1, g1, b1, a1 := toRGBA(c1)
	r2, g2, b2, a2 := toRGBA(c2)

	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	radius := math.Min(float64(minInt(w, h))*0.28, 16)
	if radius < 6 {
		radius = 6
	}
	if radius*2 > float64(h) {
		radius = float64(h) / 2
	}
	if radius*2 > float64(w) {
		radius = float64(w) / 2
	}

	for y := 0; y < h; y++ {
		t := float64(y) / float64(maxInt(h-1, 1))
		cr := uint8(float64(r1)*(1-t) + float64(r2)*t)
		cg := uint8(float64(g1)*(1-t) + float64(g2)*t)
		cb := uint8(float64(b1)*(1-t) + float64(b2)*t)
		ca := uint8(float64(a1)*(1-t) + float64(a2)*t)
		for x := 0; x < w; x++ {
			if inRoundedRect(float64(x)+0.5, float64(y)+0.5, float64(w), float64(h), radius) {
				img.SetNRGBA(x, y, color.NRGBA{R: cr, G: cg, B: cb, A: ca})
			}
		}
	}
	return img
}

const (
	fancyCornerRadius = float32(10)
	fancyBorderWidth  = float32(1.5)
	fancyPadH         = float32(16)
	fancyPadV         = float32(8)
)

type fancyButtonRenderer struct {
	btn     *FancyButton
	fill    *canvas.Raster
	border  *canvas.Rectangle
	shadow  *canvas.Text
	label   *canvas.Text
	objects []fyne.CanvasObject
}

func (r *fancyButtonRenderer) Destroy() {}

func (r *fancyButtonRenderer) Objects() []fyne.CanvasObject { return r.objects }

func (r *fancyButtonRenderer) MinSize() fyne.Size {
	textSize := fyne.MeasureText(r.btn.Text, theme.TextSize(), fyne.TextStyle{Bold: true})
	return fyne.NewSize(textSize.Width+fancyPadH*2, textSize.Height+fancyPadV*2)
}

func (r *fancyButtonRenderer) Layout(size fyne.Size) {
	r.btn.mu.Lock()
	scale := r.btn.scale
	r.btn.mu.Unlock()
	if scale <= 0 {
		scale = 1
	}

	w := size.Width * scale
	h := size.Height * scale
	x := (size.Width - w) / 2
	y := (size.Height - h) / 2
	pos := fyne.NewPos(x, y)
	box := fyne.NewSize(w, h)

	r.fill.Move(pos)
	r.fill.Resize(box)
	r.border.Move(pos)
	r.border.Resize(box)

	textSize := float32(theme.TextSize())
	r.label.TextSize = textSize
	r.shadow.TextSize = textSize
	r.label.Text = r.btn.Text
	r.shadow.Text = r.btn.Text

	labelSize := fyne.MeasureText(r.btn.Text, textSize, fyne.TextStyle{Bold: true})
	lx := x + (w-labelSize.Width)/2
	ly := y + (h-labelSize.Height)/2
	r.shadow.Move(fyne.NewPos(lx+1.2, ly+1.2))
	r.shadow.Resize(labelSize)
	r.label.Move(fyne.NewPos(lx, ly))
	r.label.Resize(labelSize)
}

func (r *fancyButtonRenderer) Refresh() {
	r.label.Text = r.btn.Text
	r.shadow.Text = r.btn.Text
	r.applyColors()
	r.fill.Refresh()
	canvas.Refresh(r.btn)
}

func (r *fancyButtonRenderer) applyColors() {
	_, _, borderCol, textCol := r.btn.stateColors()
	r.border.FillColor = color.Transparent
	r.border.StrokeColor = borderCol
	r.border.CornerRadius = fancyCornerRadius
	r.border.StrokeWidth = fancyBorderWidth
	r.label.Color = textCol
	// 浅色底用极淡阴影，保持层次但不脏
	r.shadow.Color = color.NRGBA{R: 15, G: 23, B: 42, A: 28}
	r.border.Refresh()
	r.label.Refresh()
	r.shadow.Refresh()
}

func rgb(r, g, b uint8) color.Color {
	return color.NRGBA{R: r, G: g, B: b, A: 255}
}

func rgba(r, g, b, a uint8) color.Color {
	return color.NRGBA{R: r, G: g, B: b, A: a}
}

func toRGBA(c color.Color) (r, g, b, a uint8) {
	rr, gg, bb, aa := c.RGBA()
	return uint8(rr >> 8), uint8(gg >> 8), uint8(bb >> 8), uint8(aa >> 8)
}

func inRoundedRect(px, py, w, h, radius float64) bool {
	if px < 0 || py < 0 || px >= w || py >= h {
		return false
	}
	// 内部矩形区域
	if px >= radius && px < w-radius {
		return true
	}
	if py >= radius && py < h-radius {
		return true
	}
	// 四角圆弧
	cx, cy := px, py
	switch {
	case px < radius && py < radius:
		cx, cy = radius, radius
	case px >= w-radius && py < radius:
		cx, cy = w-radius, radius
	case px < radius && py >= h-radius:
		cx, cy = radius, h-radius
	case px >= w-radius && py >= h-radius:
		cx, cy = w-radius, h-radius
	default:
		return true
	}
	dx, dy := px-cx, py-cy
	return dx*dx+dy*dy <= radius*radius
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}
