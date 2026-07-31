package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"

	"github.com/photomate/desktop-go/internal/adb"
	"github.com/photomate/desktop-go/internal/device"
	"github.com/photomate/desktop-go/internal/i18n"
	proto "github.com/photomate/protocol-go"
)

func (a *Application) refreshUsbNow() {
	adb.RestartServer()
	a.usb.Refresh(proto.SignalPort, proto.DataPort)
}

func (a *Application) showNetworkDialog() {
	ip := device.LocalIPv4()
	if ip == "" {
		ip = "—"
	}

	ports := widget.NewLabel(networkPortsText())
	ports.TextStyle = fyne.TextStyle{Monospace: true}

	fwTitle := i18n.T("firewall.title")
	fwBody := formatFirewallDetail(a.firewallStatus)
	if a.firewallStatus.OK {
		fwTitle = i18n.T("firewall.configured")
		if fwBody == "" {
			fwBody = i18n.T("firewall.body_ok")
		}
	}

	usbDetailLabel := wrappedLabel(formatAdbDetail(a.lastAdb))
	usbRefreshBtn := widget.NewButton(i18n.T("btn.restart_adb"), func() {
		a.refreshUsbNow()
		usbDetailLabel.SetText(formatAdbDetail(a.lastAdb))
	})

	content := container.NewVBox(
		widget.NewLabel(i18n.T("dialog.network.intro")),
		widget.NewSeparator(),
		widget.NewLabel(i18n.T("network.local_ip", map[string]any{"IP": ip})),
		ports,
		widget.NewSeparator(),
		widget.NewLabelWithStyle(fwTitle, fyne.TextAlignLeading, fyne.TextStyle{Bold: true}),
		wrappedLabel(fwBody),
		widget.NewSeparator(),
		widget.NewLabelWithStyle(i18n.T("usb.section"), fyne.TextAlignLeading, fyne.TextStyle{Bold: true}),
		usbRefreshBtn,
		usbDetailLabel,
		widget.NewLabel(i18n.T("usb.hint")),
	)

	scroll := container.NewScroll(content)
	scroll.SetMinSize(fyne.NewSize(420, 320))
	d := dialog.NewCustom(i18n.T("dialog.network.title"), i18n.T("btn.close"), scroll, a.window)
	d.Resize(fyne.NewSize(460, 400))
	d.Show()
}

func wrappedLabel(text string) *widget.Label {
	l := widget.NewLabel(text)
	l.Wrapping = fyne.TextWrapWord
	return l
}

func (a *Application) refreshNetworkSummary() {
	ip := device.LocalIPv4()
	if ip == "" {
		ip = "—"
	}
	text := formatNetworkSummary(ip, formatAdbShort(a.lastAdb), !a.firewallStatus.OK)
	a.setLabelText(a.networkSummaryLabel, text, &a.ui.networkSummary)
}
