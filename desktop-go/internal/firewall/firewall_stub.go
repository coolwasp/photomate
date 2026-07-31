//go:build !windows

package firewall

func EnsurePhotoMateRules(programPath string) Status {
	return Status{
		OK:    true,
		Kind:  KindNonWindows,
		Brief: "非 Windows 平台",
		Detail: "当前系统非 Windows，已跳过防火墙规则配置。",
	}
}
