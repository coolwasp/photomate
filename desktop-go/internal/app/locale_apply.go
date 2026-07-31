package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/widget"

	"github.com/photomate/desktop-go/internal/i18n"
)

type uiRefs struct {
	transferCard, archiveCard *widget.Card
	headerBox                 *fyne.Container
	headerBannerBg            *canvas.Image
	headerBanner              *canvas.Image
	hintTransfer              *widget.Label
	footerCopyright           *widget.Label
	footerContact             *widget.Label
	footerTagline             *widget.Label
	langLabel                 *widget.Label
	networkBtn                *widget.Button
	logBtn                    *widget.Button
	openBtn                   *widget.Button
	changeBtn                 *widget.Button
	retransferCheck           *widget.Check
	retransferHint            *widget.Label
	installBtn                *widget.Button
	logBtnFooter              *widget.Button
	aboutBtn                  *widget.Button
}

type progressSnap struct {
	phase            string
	filesTotal       int
	filesCompleted   int
	transferredBytes int64
	totalBytes       int64
	currentFile      string
	completeCount    int
	completeBytes    int64
}

func (a *Application) applyLocale() {
	a.window.SetTitle(windowTitle())

	if a.refs.transferCard != nil {
		a.refs.transferCard.SetTitle(i18n.T("section.transfer"))
	}
	if a.refs.archiveCard != nil {
		a.refs.archiveCard.SetTitle(i18n.T("section.archive"))
	}
	if a.refs.hintTransfer != nil {
		a.refs.hintTransfer.SetText(i18n.T("hint.transfer"))
	}
	if a.refs.footerCopyright != nil {
		a.refs.footerCopyright.SetText(i18n.T("footer.copyright"))
	}
	if a.refs.footerContact != nil {
		a.refs.footerContact.SetText(i18n.T("footer.contact"))
	}
	if a.refs.footerTagline != nil {
		a.refs.footerTagline.SetText(i18n.T("footer.tagline"))
		if a.compactUI {
			a.refs.footerTagline.Hide()
		}
	}
	if a.refs.langLabel != nil {
		a.refs.langLabel.SetText(i18n.T("label.language"))
	}

	setBtn := func(b *widget.Button, key string) {
		if b != nil {
			b.SetText(i18n.T(key))
		}
	}
	setBtn(a.refs.networkBtn, "btn.network")
	setBtn(a.refs.logBtn, "btn.log")
	setBtn(a.refs.openBtn, "btn.open_folder")
	setBtn(a.refs.changeBtn, "btn.change_path")
	setBtn(a.refs.installBtn, "btn.install_app")
	setBtn(a.refs.logBtnFooter, "btn.log")
	setBtn(a.refs.aboutBtn, "btn.about")
	if a.refs.retransferCheck != nil {
		a.refs.retransferCheck.Text = i18n.T("setting.retransfer_if_deleted")
		a.refs.retransferCheck.Refresh()
	}
	if a.refs.retransferHint != nil {
		a.refs.retransferHint.SetText(i18n.T("setting.retransfer_if_deleted_hint"))
	}

	if a.langSelect != nil {
		a.langSelect.Options = i18n.Labels()
		a.langSelect.SetSelected(i18n.SelectedLabel())
		a.langSelect.Refresh()
	}

	a.ui.status = ""
	a.ui.adb = ""
	a.ui.networkSummary = ""
	a.ui.archiveMeta = ""
	a.ui.progressTxt = ""
	a.ui.fileCount = ""

	a.updateStatus()
	a.refreshProgressLabels()
	a.refreshArchiveMeta()
	a.setLabelText(a.adbLabel, formatAdbShort(a.lastAdb), &a.ui.adb)
	a.refreshNetworkSummary()
	a.refreshTrayMenu()
}

func (a *Application) refreshProgressLabels() {
	if !a.isTransferring {
		return
	}
	switch a.ui.snap.phase {
	case "start":
		a.setLabelText(a.statusLabel, i18n.T("status.receiving"), &a.ui.status)
		a.setLabelText(a.progressLabel, formatProgressStart(a.ui.snap.filesTotal), &a.ui.progressTxt)
		a.setLabelText(a.fileCountLabel, formatProgressWaiting(a.ui.snap.filesTotal), &a.ui.fileCount)
	case "progress":
		a.setLabelText(a.statusLabel, i18n.T("status.receiving"), &a.ui.status)
		pct := 0
		if a.ui.snap.totalBytes > 0 {
			pct = int(float64(a.ui.snap.transferredBytes) / float64(a.ui.snap.totalBytes) * 100)
		}
		a.setLabelText(a.progressLabel, formatProgressPercent(
			pct,
			formatSize(a.ui.snap.transferredBytes),
			formatSize(a.ui.snap.totalBytes),
		), &a.ui.progressTxt)
		a.setLabelText(a.fileCountLabel, formatProgressFile(
			a.ui.snap.filesCompleted, a.ui.snap.filesTotal, a.ui.snap.currentFile,
		), &a.ui.fileCount)
	case "complete":
		a.setLabelText(a.statusLabel, formatTransferComplete(a.ui.snap.completeCount), &a.ui.status)
		a.setLabelText(a.progressLabel, formatSize(a.ui.snap.completeBytes), &a.ui.progressTxt)
	}
}
