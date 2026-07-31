package app

import (
	"fmt"
	"os/exec"
	"runtime"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"

	"github.com/photomate/desktop-go/internal/i18n"
)

// 与手机端版本号口径对齐（展示用）
const appDisplayVersion = "1.0.1"

const (
	aboutGitHubOrg = "https://github.com/coolwasp"
	aboutHomepage  = "https://www.huangfeng.org.cn"
	aboutEmail     = "coolwasp@163.com"
)

func (a *Application) showAboutMenuDialog() {
	photomateBtn := widget.NewButton(i18n.T("settings.about_photomate"), func() {
		a.showAboutPhotoMateDialog()
	})
	photomateBtn.Importance = widget.HighImportance
	authorBtn := widget.NewButton(i18n.T("settings.about_author"), func() {
		a.showAboutAuthorDialog()
	})
	body := container.NewVBox(
		widget.NewLabel(i18n.T("dialog.about.intro")),
		widget.NewSeparator(),
		photomateBtn,
		authorBtn,
	)
	d := dialog.NewCustom(i18n.T("btn.about"), i18n.T("btn.close"), body, a.window)
	d.Resize(fyne.NewSize(420, 220))
	d.Show()
}

func (a *Application) showAboutPhotoMateDialog() {
	title := widget.NewLabel(i18n.T("app.name"))
	title.TextStyle = fyne.TextStyle{Bold: true}
	title.Alignment = fyne.TextAlignCenter

	ver := widget.NewLabel(i18n.T("settings.version", map[string]any{"Version": appDisplayVersion}))
	ver.Alignment = fyne.TextAlignCenter

	intro := widget.NewLabel(i18n.T("about.photomate_intro"))
	intro.Wrapping = fyne.TextWrapWord

	features := widget.NewLabel(i18n.T("about.photomate_features"))
	features.Wrapping = fyne.TextWrapWord

	ossHint := widget.NewLabel(i18n.T("about.oss_summary"))
	ossHint.Wrapping = fyne.TextWrapWord

	checkUpdateBtn := widget.NewButton(i18n.T("settings.check_update"), func() {
		_ = a.openURL(aboutGitHubOrg)
		dialog.ShowInformation(
			i18n.T("settings.check_update"),
			i18n.T("settings.check_update_hint", map[string]any{"Version": appDisplayVersion}),
			a.window,
		)
	})
	ossBtn := widget.NewButton(i18n.T("settings.oss_licenses"), func() {
		a.showOpenSourceDialog()
	})

	body := container.NewVBox(
		title,
		ver,
		widget.NewSeparator(),
		intro,
		features,
		widget.NewSeparator(),
		checkUpdateBtn,
		ossBtn,
		ossHint,
		widget.NewLabel(i18n.T("about.photomate_legalese")),
	)
	scroll := container.NewVScroll(body)
	scroll.SetMinSize(fyne.NewSize(480, 420))
	d := dialog.NewCustom(i18n.T("settings.about_photomate"), i18n.T("btn.close"), scroll, a.window)
	d.Resize(fyne.NewSize(520, 500))
	d.Show()
}

func (a *Application) showAboutAuthorDialog() {
	bodyText := widget.NewLabel(i18n.T("about.author_body"))
	bodyText.Wrapping = fyne.TextWrapWord

	githubBtn := widget.NewButton(
		fmt.Sprintf("%s\n%s", i18n.T("about.github_org"), aboutGitHubOrg),
		func() { _ = a.openURL(aboutGitHubOrg) },
	)
	homeBtn := widget.NewButton(
		fmt.Sprintf("%s\n%s", i18n.T("about.homepage"), aboutHomepage),
		func() { _ = a.openURL(aboutHomepage) },
	)
	mailBtn := widget.NewButton(
		fmt.Sprintf("%s\n%s", i18n.T("about.contact"), aboutEmail),
		func() {
			if err := a.openURL("mailto:" + aboutEmail); err != nil {
				_ = a.openURL(aboutHomepage)
			}
		},
	)

	body := container.NewVBox(
		bodyText,
		widget.NewSeparator(),
		githubBtn,
		homeBtn,
		mailBtn,
	)
	scroll := container.NewVScroll(body)
	scroll.SetMinSize(fyne.NewSize(480, 360))
	d := dialog.NewCustom(i18n.T("settings.about_author"), i18n.T("btn.close"), scroll, a.window)
	d.Resize(fyne.NewSize(520, 440))
	d.Show()
}

func (a *Application) showOpenSourceDialog() {
	text := widget.NewLabel(i18n.T("about.oss_detail"))
	text.Wrapping = fyne.TextWrapWord
	scroll := container.NewVScroll(text)
	scroll.SetMinSize(fyne.NewSize(460, 320))
	d := dialog.NewCustom(i18n.T("settings.oss_licenses"), i18n.T("btn.close"), scroll, a.window)
	d.Resize(fyne.NewSize(500, 400))
	d.Show()
}

func (a *Application) openURL(raw string) error {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", raw)
	case "darwin":
		cmd = exec.Command("open", raw)
	default:
		cmd = exec.Command("xdg-open", raw)
	}
	return cmd.Start()
}
