package app

import (
	"fyne.io/fyne/v2"
)

const bannerFixedHeight float32 = 168

func bannerForegroundFixedSize() fyne.Size {
	pw, ph := bannerPixelSize()
	return fixedSizeAtHeight(pw, ph, bannerFixedHeight)
}

// bannerLayout 横幅高度固定 268；背景横向平铺，前景图固定尺寸居中。
type bannerLayout struct {
	fgSize fyne.Size
}

func (b bannerLayout) MinSize(objects []fyne.CanvasObject) fyne.Size {
	return fyne.NewSize(0, bannerFixedHeight)
}

func centerIn(area, fixed fyne.Size) fyne.Position {
	x := (area.Width - fixed.Width) / 2
	y := (area.Height - fixed.Height) / 2
	return fyne.NewPos(x, y)
}

func (b bannerLayout) Layout(objects []fyne.CanvasObject, size fyne.Size) {
	if len(objects) == 0 || size.Width <= 0 || size.Height <= 0 {
		return
	}

	area := fyne.NewSize(size.Width, bannerFixedHeight)

	// 背景：横向铺满横幅区域（高度 268）
	objects[0].Resize(area)
	objects[0].Move(fyne.NewPos(0, 0))

	if len(objects) >= 2 {
		objects[1].Resize(b.fgSize)
		objects[1].Move(centerIn(area, b.fgSize))
	}
}
