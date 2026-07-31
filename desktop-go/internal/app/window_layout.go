package app



import (

	"fyne.io/fyne/v2"

)



const (

	windowPrefWidth        float32 = 880

	windowPrefHeight       float32 = 640

	windowScreenFrac       float32 = 0.90

	windowChromePhysicalPx float32 = 56 // 标题栏+边框（物理像素）

	compactHeightThreshold float32 = 700 // 可用内容高度低于此值启用紧凑布局

)



// cappedHeightLayout 限制上报的 MinSize 高度，避免 Fyne 按内容最小高度把窗口撑出屏幕。

// maxHeight 为固定值（构建时缓存），禁止在 MinSize 热路径做系统调用。

type cappedHeightLayout struct {

	maxHeight float32

}



func newCappedHeightLayout(maxHeight float32) *cappedHeightLayout {

	return &cappedHeightLayout{maxHeight: maxHeight}

}



func (l *cappedHeightLayout) MinSize(objects []fyne.CanvasObject) fyne.Size {

	if len(objects) == 0 {

		return fyne.NewSize(0, 0)

	}

	s := objects[0].MinSize()

	if l.maxHeight > 0 && s.Height > l.maxHeight {

		s.Height = l.maxHeight

	}

	return s

}



func (l *cappedHeightLayout) Layout(objects []fyne.CanvasObject, size fyne.Size) {

	if len(objects) == 0 {

		return

	}

	objects[0].Resize(size)

	objects[0].Move(fyne.NewPos(0, 0))

}



func contentHeightLimit(screenHeightPx int, scale float32) float32 {

	if scale <= 0 {

		scale = 1

	}

	if screenHeightPx <= 0 {

		return windowPrefHeight

	}

	usablePx := float32(screenHeightPx) - windowChromePhysicalPx

	if usablePx < 200 {

		usablePx = 200

	}

	return usablePx / scale * windowScreenFrac

}



func needsCompactLayout() bool {

	_, sh := primaryScreenPixels()

	scale := screenContentScale()

	if scale <= 0 {

		scale = 1

	}

	return contentHeightLimit(sh, scale) < compactHeightThreshold

}



// cachedMaxContentHeight 启动时算一次；勿在 Layout/MinSize 中反复探测屏幕。

func (a *Application) cachedMaxContentHeight() float32 {

	scale := screenContentScale()

	if scale <= 0 {

		scale = 1

	}

	_, sh := primaryScreenPixels()

	h := contentHeightLimit(sh, scale)

	if h < 240 {

		h = 240

	}

	return h

}



func (a *Application) windowContentScale() float32 {

	// 运行期（含最大化布局）勿调用 SystemScaleForWindow，易与 GLFW 事件重入卡死

	if s := screenContentScale(); s > 0 {

		return s

	}

	return 1

}



func (a *Application) fitWindowToScreen() {

	if a.window == nil || a.rootContent == nil {

		return

	}



	scale := a.windowContentScale()

	min := a.rootContent.MinSize()

	sw, _ := primaryScreenPixels()



	maxW := float32(sw) / scale * windowScreenFrac

	maxH := a.cachedMaxContentHeight()

	if maxW < 320 {

		maxW = 320

	}

	if maxH < 240 {

		maxH = 240

	}



	prefW := windowPrefWidth

	if a.compactUI {

		prefW = fyne.Min(windowPrefWidth, maxW)

	}

	w := fyne.Min(fyne.Max(min.Width, prefW), maxW)

	h := fyne.Min(fyne.Max(fyne.Min(windowPrefHeight, maxH), min.Height), maxH)



	a.window.SetFixedSize(false)

	a.window.Resize(fyne.NewSize(w, h))

	a.window.CenterOnScreen()

	// 故意不 Refresh：Resize 已触发布局；再 Refresh 易在恢复/最大化时卡死

}


