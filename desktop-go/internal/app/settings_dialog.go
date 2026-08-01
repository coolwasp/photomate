package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"

	"github.com/photomate/desktop-go/internal/i18n"
)

func (a *Application) showSettingsDialog() {
	installBtn := NewPrimaryFancyButton(i18n.T("btn.install_app"), func() {
		a.showInstallDialog()
	})
	logBtn := NewFancyButton(i18n.T("btn.log"), func() {
		a.showLogDialog()
	})
	aboutBtn := NewFancyButton(i18n.T("btn.about"), func() {
		a.showAboutMenuDialog()
	})

	langLabel := widget.NewLabel(i18n.T("label.language"))
	var langSelect *widget.Select
	langSelect = widget.NewSelect(i18n.Labels(), func(label string) {
		tag := i18n.TagForLabel(label)
		if tag == i18n.PreferenceTag() {
			return
		}
		a.setLanguage(tag)
		langSelect.SetSelected(i18n.SelectedLabel())
	})
	langSelect.SetSelected(i18n.SelectedLabel())
	langRow := container.NewBorder(nil, nil, langLabel, nil, langSelect)

	body := container.NewVBox(
		widget.NewLabel(i18n.T("dialog.settings.intro")),
		widget.NewSeparator(),
		installBtn,
		logBtn,
		aboutBtn,
		widget.NewSeparator(),
		langRow,
	)
	d := dialog.NewCustom(i18n.T("dialog.settings.title"), i18n.T("btn.close"), body, a.window)
	d.Resize(fyne.NewSize(420, 340))
	d.Show()
}
