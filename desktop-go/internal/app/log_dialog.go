package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"

	"github.com/photomate/desktop-go/internal/i18n"
	"github.com/photomate/desktop-go/internal/logx"
)

func (a *Application) showLogDialog() {
	logView := widget.NewMultiLineEntry()
	logView.Wrapping = fyne.TextWrapOff
	logView.TextStyle = fyne.TextStyle{Monospace: true}
	logView.SetMinRowsVisible(18)

	pathLabel := widget.NewLabel(logx.Path())
	pathLabel.Wrapping = fyne.TextWrapWord

	refresh := func() {
		text, err := logx.RecentLocalized(300)
		if err != nil {
			logView.SetText(logReadFailed(err))
			return
		}
		if text == "" {
			logView.SetText(i18n.T("log.empty"))
			return
		}
		logView.SetText(text)
	}

	refreshBtn := NewPrimaryFancyButton(i18n.T("btn.refresh"), refresh)
	openFileBtn := NewFancyButton(i18n.T("btn.open_file"), func() {
		if err := logx.OpenFile(); err != nil {
			dialog.ShowError(err, a.window)
		}
	})
	openFolderBtn := NewFancyButton(i18n.T("btn.open_log_dir"), func() {
		if err := logx.OpenFolder(); err != nil {
			dialog.ShowError(err, a.window)
		}
	})

	toolbar := container.NewHBox(refreshBtn, openFileBtn, openFolderBtn)
	scroll := container.NewScroll(logView)
	scroll.SetMinSize(fyne.NewSize(720, 360))

	content := container.NewBorder(
		container.NewVBox(
			widget.NewLabel(i18n.T("dialog.log.description")),
			pathLabel,
		),
		toolbar,
		nil, nil,
		scroll,
	)

	d := dialog.NewCustom(i18n.T("dialog.log.title"), i18n.T("btn.close"), content, a.window)
	d.Resize(fyne.NewSize(760, 520))
	refresh()
	d.Show()
}
