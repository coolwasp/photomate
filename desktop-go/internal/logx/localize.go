package logx

import (
	"encoding/json"
	"fmt"
	"regexp"
	"strings"

	"github.com/photomate/desktop-go/internal/i18n"
)

var structuredLine = regexp.MustCompile(`^\[([^\]]+)\] \[([^\]]+)\] \[([^\]]+)\] ([^|]+?)(?:\| (.+))?$`)

// LocalizeLine 将单行日志翻译为当前语言，保留时间戳与级别
func LocalizeLine(line string) string {
	m := structuredLine.FindStringSubmatch(strings.TrimSpace(line))
	if len(m) >= 5 {
		key := strings.TrimSpace(m[4])
		if strings.HasPrefix(key, "log.") {
			fields := map[string]any{}
			if m[5] != "" {
				_ = json.Unmarshal([]byte(m[5]), &fields)
			}
			msg := formatLocalized(key, fields)
			return fmt.Sprintf("[%s] [%s] [%s] %s", m[1], m[2], m[3], msg)
		}
	}
	if key, fields, ok := legacyMatch(line); ok {
		return formatLocalized(key, fields)
	}
	return line
}

func formatLocalized(key string, fields map[string]any) string {
	if len(fields) == 0 {
		return i18n.T(key)
	}
	return i18n.T(key, fields)
}

func legacyMatch(line string) (string, map[string]any, bool) {
	body := line
	if i := strings.LastIndex(body, "] "); i >= 0 {
		body = body[i+2:]
	}

	switch {
	case strings.Contains(body, "影伴桌面端启动"):
		return "log.init.startup", nil, true
	case strings.Contains(body, "Android 手机已连接"):
		return "log.usb.connected", nil, true
	case strings.Contains(body, "Android 手机已断开"):
		return "log.usb.disconnected", nil, true
	case strings.Contains(body, "传输完成") && strings.HasPrefix(body, "[UI]"):
		return "log.ui.transfer_complete", nil, true
	case strings.Contains(body, "USB reverse 就绪"):
		return "log.adb.reverse_ready", nil, true
	case strings.Contains(body, "长时间无设备"):
		return "log.adb.restart_idle", nil, true
	case strings.Contains(body, "devices 失败"):
		return "log.adb.devices_failed", nil, true
	case strings.Contains(body, "reverse 失败"):
		return "log.adb.reverse_failed", nil, true
	}

	if strings.HasPrefix(body, "[discovery] mobile online: ") {
		rest := strings.TrimPrefix(body, "[discovery] mobile online: ")
		name, ip := splitNameIP(rest)
		return "log.discovery.mobile_online", map[string]any{"Name": name, "IP": ip}, true
	}
	if strings.HasPrefix(body, "[discovery] mobile offline: ") {
		id := strings.TrimPrefix(body, "[discovery] mobile offline: ")
		return "log.discovery.mobile_offline", map[string]any{"ID": id}, true
	}
	if strings.HasPrefix(body, "[discovery] v2 UDP ") {
		return "log.discovery.start_legacy", nil, true
	}
	if strings.HasPrefix(body, "[transfer] ") {
		return "log.transfer.legacy_line", map[string]any{"Line": strings.TrimPrefix(body, "[transfer] ")}, true
	}
	return "", nil, false
}

func splitNameIP(rest string) (name, ip string) {
	if i := strings.LastIndex(rest, " ("); i >= 0 && strings.HasSuffix(rest, ")") {
		name = rest[:i]
		ip = rest[i+2 : len(rest)-1]
		return name, ip
	}
	return rest, ""
}
