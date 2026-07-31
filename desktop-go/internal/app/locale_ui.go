package app

import (
	"strings"

	"github.com/photomate/desktop-go/internal/adb"
	"github.com/photomate/desktop-go/internal/apkserver"
	"github.com/photomate/desktop-go/internal/firewall"
	"github.com/photomate/desktop-go/internal/i18n"
	proto "github.com/photomate/protocol-go"
)

func formatAdbShort(d adb.Diagnostics) string {
	switch d.State {
	case adb.StateReverseReady:
		return i18n.T("adb.short.reverse_ready", map[string]any{"Count": d.DeviceCount})
	case adb.StateNoADB:
		return i18n.T("adb.short.no_adb")
	case adb.StateUnauthorized:
		return i18n.T("adb.short.unauthorized")
	case adb.StateOffline:
		return i18n.T("adb.short.offline")
	case adb.StateNoDevice:
		return i18n.T("adb.short.no_phone")
	case adb.StateExecFailed:
		return i18n.T("adb.short.exec_failed")
	case adb.StateReverseFailed:
		return i18n.T("adb.short.reverse_failed")
	case adb.StatePortsNotReady:
		return i18n.T("adb.short.not_ready")
	default:
		if !d.SignalReady || !d.DataReady {
			if d.ReverseActive {
				return i18n.T("adb.short.not_ready")
			}
		}
		return i18n.T("adb.short.standby")
	}
}

func formatAdbDetail(d adb.Diagnostics) string {
	if d.State == "" && d.Message == "" && d.Hint == "" {
		return i18n.T("adb.detail.not_checked")
	}

	var b strings.Builder
	switch d.State {
	case adb.StateNoADB:
		b.WriteString(i18n.T("adb.detail.no_adb"))
	case adb.StateExecFailed:
		b.WriteString(i18n.T("adb.detail.exec_failed"))
	case adb.StateReverseReady:
		b.WriteString(i18n.T("adb.detail.reverse_ready", map[string]any{"Count": d.DeviceCount}))
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.reverse_ready_hint"))
	case adb.StateReverseFailed:
		b.WriteString(i18n.T("adb.detail.reverse_failed", map[string]any{"Count": d.DeviceCount}))
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.reverse_failed_hint"))
	case adb.StatePortsNotReady:
		b.WriteString(i18n.T("adb.detail.ports_not_ready", map[string]any{"Count": d.DeviceCount}))
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.ports_not_ready_hint"))
	case adb.StateUnauthorized:
		b.WriteString(i18n.T("adb.detail.unauthorized"))
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.unauthorized_hint"))
	case adb.StateOffline:
		b.WriteString(i18n.T("adb.detail.offline"))
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.offline_hint"))
	case adb.StateNoDevice:
		b.WriteString(i18n.T("adb.detail.no_device"))
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.no_device_hint"))
	default:
		if d.Message != "" {
			b.WriteString(d.Message)
		}
		if d.Hint != "" {
			if b.Len() > 0 {
				b.WriteString("\n")
			}
			b.WriteString(d.Hint)
		}
	}

	if d.Path != "" {
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.path_prefix"))
		b.WriteString(d.Path)
	}
	if d.DevicesRaw != "" {
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.devices_prefix"))
		b.WriteString(strings.ReplaceAll(d.DevicesRaw, "\n", " · "))
	}
	if d.ReverseList != "" {
		b.WriteString("\n")
		b.WriteString(i18n.T("adb.detail.reverse_prefix"))
		b.WriteString(strings.ReplaceAll(d.ReverseList, "\n", " · "))
	}
	if d.ReverseActive {
		b.WriteString("\n")
		if d.SignalReady && d.DataReady {
			b.WriteString(i18n.T("adb.detail.ports_listening"))
		} else {
			b.WriteString(i18n.T("adb.detail.ports_not_listening"))
		}
	}
	return b.String()
}

func formatFirewallDetail(s firewall.Status) string {
	switch s.Kind {
	case firewall.KindOK:
		return i18n.T("firewall.detail.ok")
	case firewall.KindPartial:
		msg := i18n.T("firewall.detail.partial")
		if s.NeedAdmin {
			msg += "\n" + i18n.T("firewall.detail.need_admin")
		}
		return msg
	case firewall.KindNoPath:
		return i18n.T("firewall.detail.no_path")
	case firewall.KindNonWindows:
		return i18n.T("firewall.detail.non_windows")
	case firewall.KindFailed:
		msg := i18n.T("firewall.detail.failed")
		if s.NeedAdmin {
			msg += "\n" + i18n.T("firewall.detail.need_admin")
		}
		return msg
	default:
		if s.Detail != "" {
			return s.Detail
		}
		return i18n.T("firewall.not_checked")
	}
}

func installInfoMessage(info apkserver.InstallInfo) string {
	if info.Available {
		return i18n.T("dialog.install.available_msg")
	}
	if info.Reason == "read_error" {
		return i18n.T("dialog.install.read_failed")
	}
	return i18n.T("dialog.install.missing_apk", map[string]any{
		"Name": apkserver.ApkFileName,
		"Dir":  info.APKDir,
	})
}

func networkPortsText() string {
	return i18n.T("network.ports", map[string]any{
		"Discovery": proto.DiscoveryPort,
		"Signal":    proto.SignalPort,
		"Data":      proto.DataPort,
		"Apk":       proto.ApkHTTPPort,
	})
}

func archiveMetaText(count int, size string, index int) string {
	return i18n.T("archive.meta", map[string]any{
		"Count": count,
		"Size":  size,
		"Index": index,
	})
}

func defaultPhoneName() string {
	return i18n.T("device.phone")
}

func checkingUSBText() string {
	return i18n.T("usb.checking")
}

func windowTitle() string {
	return i18n.T("app.window_title")
}

func formatProgressStart(total int) string {
	return i18n.T("progress.files_total", map[string]any{"Count": total})
}

func formatProgressWaiting(total int) string {
	return i18n.T("progress.files_waiting", map[string]any{"Total": total})
}

func formatProgressPercent(pct int, done, total string) string {
	return i18n.T("progress.percent", map[string]any{
		"Pct":   pct,
		"Done":  done,
		"Total": total,
	})
}

func formatProgressFile(done, total int, name string) string {
	return i18n.T("progress.file_current", map[string]any{
		"Done":  done,
		"Total": total,
		"Name":  name,
	})
}

func formatTransferComplete(count int) string {
	return i18n.T("status.complete", map[string]any{"Count": count})
}

func formatNetworkSummary(ip, usbShort string, fwPending bool) string {
	text := i18n.T("network.summary", map[string]any{"IP": ip, "USB": usbShort})
	if fwPending {
		text += i18n.T("network.firewall_pending")
	}
	return text
}

func formatInstallSize(size, url string) string {
	return i18n.T("dialog.install.size", map[string]any{"Size": size, "URL": url})
}

func logReadFailed(err error) string {
	return i18n.T("log.read_failed", map[string]any{"Err": err.Error()})
}
