package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"

	qrcode "github.com/skip2/go-qrcode"

	"github.com/photomate/desktop-go/internal/apkserver"
	"github.com/photomate/desktop-go/internal/device"
	"github.com/photomate/desktop-go/internal/i18n"
	proto "github.com/photomate/protocol-go"
)

func (a *Application) showInstallDialog() {
	a.ensureApkServer()

	ip := device.LocalIPv4()
	info := apkserver.BuildInstallInfo(ip, proto.ApkHTTPPort)

	var lead string
	var body fyne.CanvasObject
	if info.Available {
		lead = i18n.T("dialog.install.scan_qr")
		body = a.buildInstallDialogContent(info)
	} else {
		lead = i18n.T("dialog.install.no_apk")
		body = container.NewVBox(
			widget.NewLabel(installInfoMessage(info)),
			widget.NewLabel(i18n.T("dialog.install.manual_copy")),
		)
	}

	actions := NewPrimaryFancyButton(i18n.T("btn.open_apk_dir"), func() {
		a.openFolder(info.APKDir)
	})

	content := container.NewVBox(
		widget.NewLabel(lead),
		body,
		actions,
	)

	d := dialog.NewCustom(i18n.T("dialog.install.title"), i18n.T("btn.got_it"), content, a.window)
	h := float32(280)
	if info.Available {
		h = 560
	}
	d.Resize(fyne.NewSize(440, h))
	d.Show()
}

func (a *Application) ensureApkServer() {
	if a.apk != nil {
		return
	}
	if path := apkserver.ResolveApkPath(); path != "" {
		a.apk = apkserver.Start(proto.ApkHTTPPort, path)
	}
}

func (a *Application) buildInstallDialogContent(info apkserver.InstallInfo) fyne.CanvasObject {
	qr := a.qrCodeImage(info.DownloadURL, 280)

	steps := widget.NewLabel(i18n.T("dialog.install.steps"))
	steps.Wrapping = fyne.TextWrapWord

	meta := widget.NewLabel(formatInstallSize(info.FileSizeLabel, info.DownloadURL))
	meta.Wrapping = fyne.TextWrapWord

	return container.NewVBox(
		container.NewCenter(qr),
		widget.NewLabel(installInfoMessage(info)),
		steps,
		meta,
	)
}

func (a *Application) qrCodeImage(content string, size int) fyne.CanvasObject {
	png, err := qrcode.Encode(content, qrcode.Medium, size)
	if err != nil {
		return widget.NewLabel(i18n.T("dialog.install.qr_failed"))
	}
	img := canvas.NewImageFromResource(fyne.NewStaticResource("qrcode.png", png))
	img.FillMode = canvas.ImageFillContain
	img.SetMinSize(fyne.NewSize(float32(size), float32(size)))
	return img
}
