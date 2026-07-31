//go:build windows

package firewall

import (
	"bytes"
	"errors"
	"fmt"
	"log"
	"os"
	"os/exec"
	"strings"
	"syscall"
	"unicode/utf8"

	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/transform"
)

var (
	errAdminRequired = errors.New("admin required")
	errRuleExists    = errors.New("rule exists")
)

func EnsurePhotoMateRules(programPath string) Status {
	if programPath == "" {
		var err error
		programPath, err = os.Executable()
		if err != nil {
			return Status{
				OK:     false,
				Kind:   KindNoPath,
				Brief:  "无法定位程序路径",
				Detail: "无法定位 PhotoMate 程序路径，防火墙规则未添加。",
			}
		}
	}

	rules := []struct {
		name  string
		proto string
		port  string
		desc  string
	}{
		{"PhotoMate UDP Discovery", "UDP", "52888", "UDP 52888（设备发现）"},
		{"PhotoMate TCP Signal", "TCP", "52889", "TCP 52889（传输信令）"},
		{"PhotoMate TCP Data", "TCP", "52892", "TCP 52892（传输数据）"},
	}

	var added, existed, failed []string
	needAdmin := false

	for _, r := range rules {
		switch ensureRule(r.name, r.proto, r.port, programPath) {
		case ruleAdded:
			added = append(added, r.desc)
		case ruleAlready:
			existed = append(existed, r.desc)
		case ruleNeedAdmin:
			needAdmin = true
			failed = append(failed, r.desc)
		default:
			failed = append(failed, r.desc)
		}
	}

	okCount := len(added) + len(existed)
	total := len(rules)
	if len(failed) == 0 {
		return Status{
			OK:         true,
			Kind:       KindOK,
			RulesOK:    okCount,
			RulesTotal: total,
			Brief:      fmt.Sprintf("已配置 %d 条入站规则", okCount),
			Detail:     formatSuccessDetail(added, existed),
		}
	}

	if okCount > 0 {
		return Status{
			OK:         false,
			Kind:       KindPartial,
			RulesOK:    okCount,
			RulesTotal: total,
			NeedAdmin:  needAdmin,
			Brief:      fmt.Sprintf("部分规则已添加（%d/%d）", okCount, total),
			Detail:     formatPartialDetail(added, existed, failed, needAdmin),
		}
	}

	return Status{
		OK:         false,
		Kind:       KindFailed,
		RulesTotal: total,
		NeedAdmin:  needAdmin,
		Brief:      "防火墙未自动配置",
		Detail:     formatFailureDetail(needAdmin),
	}
}

type ruleResult int

const (
	ruleAdded ruleResult = iota
	ruleAlready
	ruleNeedAdmin
	ruleFailed
)

func ensureRule(name, proto, port, program string) ruleResult {
	if ruleExists(name) || ruleExists(name+" (Port)") {
		return ruleAlready
	}
	if err := addRule(name, proto, port, program); err == nil {
		return ruleAdded
	} else if classifyRuleErr(err) == ruleNeedAdmin {
		return ruleNeedAdmin
	} else if classifyRuleErr(err) == ruleAlready {
		return ruleAlready
	}

	portRuleName := name + " (Port)"
	if err := addPortRule(portRuleName, proto, port); err == nil {
		return ruleAdded
	} else {
		return classifyRuleErr(err)
	}
}

func classifyRuleErr(err error) ruleResult {
	if err == nil {
		return ruleAdded
	}
	if errors.Is(err, errAdminRequired) {
		return ruleNeedAdmin
	}
	if errors.Is(err, errRuleExists) {
		return ruleAlready
	}
	return ruleFailed
}

func ruleExists(name string) bool {
	cmd := exec.Command("netsh", "advfirewall", "firewall", "show", "rule", "name="+name)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	out, err := cmd.CombinedOutput()
	if err != nil {
		return false
	}
	text := decodeConsoleOutput(out)
	return strings.Contains(text, name)
}

func addRule(name, proto, port, program string) error {
	args := []string{
		"advfirewall", "firewall", "add", "rule",
		"name=" + name,
		"dir=in",
		"action=allow",
		"protocol=" + proto,
		"localport=" + port,
		"program=" + program,
		"profile=private,public",
		"enable=yes",
	}
	return runNetshAdd(args, name)
}

func addPortRule(name, proto, port string) error {
	args := []string{
		"advfirewall", "firewall", "add", "rule",
		"name=" + name,
		"dir=in",
		"action=allow",
		"protocol=" + proto,
		"localport=" + port,
		"profile=private,public",
		"enable=yes",
	}
	return runNetshAdd(args, name)
}

func runNetshAdd(args []string, name string) error {
	cmd := exec.Command("netsh", args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	out, err := cmd.CombinedOutput()
	if err == nil {
		return nil
	}

	text := decodeConsoleOutput(out)
	log.Printf("[firewall] netsh add %s failed: %s", name, strings.TrimSpace(text))

	lower := strings.ToLower(text)
	switch {
	case strings.Contains(lower, "access is denied"),
		strings.Contains(text, "拒绝访问"),
		strings.Contains(text, "拒绝"):
		return errAdminRequired
	case strings.Contains(lower, "already exists"),
		strings.Contains(text, "已存在"),
		strings.Contains(lower, "duplicate"):
		return errRuleExists
	default:
		return fmt.Errorf("add rule failed")
	}
}

func decodeConsoleOutput(b []byte) string {
	b = bytes.TrimSpace(b)
	if len(b) == 0 {
		return ""
	}
	if utf8.Valid(b) {
		return string(b)
	}
	decoded, _, err := transform.Bytes(simplifiedchinese.GB18030.NewDecoder(), b)
	if err != nil {
		return string(b)
	}
	return string(decoded)
}

func formatSuccessDetail(added, existed []string) string {
	var b strings.Builder
	b.WriteString("防火墙入站规则已就绪，WiFi 传输端口已放行。\n\n")
	writeRuleList(&b, "已添加", added)
	writeRuleList(&b, "已存在", existed)
	b.WriteString("\n若手机仍无法传图，请确认电脑与手机在同一 WiFi，并在「传输日志」中查看 TCP 连接记录。")
	return b.String()
}

func formatPartialDetail(added, existed, failed []string, needAdmin bool) string {
	var b strings.Builder
	b.WriteString("部分防火墙规则未能自动添加。\n\n")
	writeRuleList(&b, "已添加", added)
	writeRuleList(&b, "已存在", existed)
	writeRuleList(&b, "未添加", failed)
	if needAdmin {
		b.WriteString("\n请以管理员身份运行 PhotoMate 后重试。")
	}
	b.WriteString("\n\n也可在 Windows 安全中心 → 防火墙 → 允许应用 中手动允许 PhotoMate。")
	return b.String()
}

func formatFailureDetail(needAdmin bool) string {
	var b strings.Builder
	b.WriteString("未能自动添加防火墙规则。\n\n")
	b.WriteString("需要放行：\n")
	b.WriteString("· UDP 52888（设备发现）\n")
	b.WriteString("· TCP 52889（传输信令）\n")
	b.WriteString("· TCP 52892（传输数据）\n")
	if needAdmin {
		b.WriteString("\n请右键 PhotoMate.exe → 以管理员身份运行，然后重启应用。")
	} else {
		b.WriteString("\n请在 Windows 防火墙中允许 PhotoMate 访问专用网络与公用网络。")
	}
	return b.String()
}

func writeRuleList(b *strings.Builder, title string, items []string) {
	if len(items) == 0 {
		return
	}
	b.WriteString(title)
	b.WriteString("：\n")
	for _, item := range items {
		b.WriteString("· ")
		b.WriteString(item)
		b.WriteString("\n")
	}
}
