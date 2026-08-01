package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver/desktop"

	"github.com/photomate/desktop-go/internal/i18n"
)

func (a *Application) setupTray() {
	desk, ok := a.fyneApp.(desktop.App)
	if !ok {
		return
	}
	a.traySupported = true
	desk.SetSystemTrayIcon(appIconResource())
	a.refreshTrayMenu()
}

func (a *Application) refreshTrayMenu() {
	if !a.traySupported {
		return
	}
	desk, ok := a.fyneApp.(desktop.App)
	if !ok {
		return
	}
	quit := fyne.NewMenuItem(i18n.T("tray.quit"), func() {
		a.quitApp()
	})
	quit.IsQuit = true

	menu := fyne.NewMenu("PhotoMate",
		fyne.NewMenuItem(i18n.T("tray.show_window"), func() {
			a.showMainWindow()
		}),
		fyne.NewMenuItem(i18n.T("tray.about"), func() {
			fyne.Do(func() {
				a.showMainWindow()
				a.showAboutMenuDialog()
			})
		}),
		fyne.NewMenuItemSeparator(),
		quit,
	)
	desk.SetSystemTrayMenu(menu)
}

func (a *Application) showMainWindow() {
	fyne.Do(func() {
		a.window.Show()
		a.window.SetIcon(appIconResource())
		a.window.RequestFocus()
		// 勿 Resize/Center：与任务栏恢复后立即最大化冲突会卡死
		a.applyNativeWindowIcon()
	})
}

func (a *Application) hideToTray() {
	fyne.Do(func() {
		a.window.Hide()
	})
}

func (a *Application) quitApp() {
	a.cancel()
	a.shutdown()
	fyne.Do(func() {
		a.fyneApp.Quit()
	})
}
