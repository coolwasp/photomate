package app

import (
	"bytes"
	_ "embed"
	"image"
	"image/draw"
	_ "image/png"

	"fyne.io/fyne/v2"
)

//go:embed assets/app_icon.png
var appIconPNG []byte

//go:embed assets/app_icon.ico
var appIconICO []byte

//go:embed assets/photomate_banner.png
var bannerPNG []byte

//go:embed assets/photomate_banner_bg.png
var bannerBgPNG []byte

var cachedAppIcon fyne.Resource

func appIconResource() fyne.Resource {
	if cachedAppIcon != nil {
		return cachedAppIcon
	}
	// 确保为 RGBA，避免索引色 PNG 导致 Windows/GLFW 任务栏图标异常
	img, _, err := image.Decode(bytes.NewReader(appIconPNG))
	if err == nil {
		bounds := img.Bounds()
		rgba := image.NewNRGBA(bounds)
		draw.Draw(rgba, bounds, img, bounds.Min, draw.Src)
		var buf bytes.Buffer
		if err := encodePNG(&buf, rgba); err == nil {
			cachedAppIcon = fyne.NewStaticResource("app_icon.png", buf.Bytes())
			return cachedAppIcon
		}
	}
	cachedAppIcon = fyne.NewStaticResource("app_icon.png", appIconPNG)
	return cachedAppIcon
}

func bannerResource() fyne.Resource {
	return fyne.NewStaticResource("photomate_banner.png", bannerPNG)
}

func bannerBackgroundResource() fyne.Resource {
	return fyne.NewStaticResource("photomate_banner_bg.png", bannerBgPNG)
}

func bannerPixelSize() (int, int) {
	cfg, _, err := image.DecodeConfig(bytes.NewReader(bannerPNG))
	if err != nil {
		return 1536, 620
	}
	return cfg.Width, cfg.Height
}

func bannerBackgroundPixelSize() (int, int) {
	cfg, _, err := image.DecodeConfig(bytes.NewReader(bannerBgPNG))
	if err != nil {
		return 1536, 620
	}
	return cfg.Width, cfg.Height
}

func fixedSizeAtHeight(widthPx, heightPx int, h float32) fyne.Size {
	if heightPx <= 0 {
		return fyne.NewSize(h*2.47, h)
	}
	w := h * float32(widthPx) / float32(heightPx)
	return fyne.NewSize(w, h)
}
