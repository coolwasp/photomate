package firewall

const (
	KindOK          = "ok"
	KindPartial     = "partial"
	KindFailed      = "failed"
	KindNoPath      = "no_path"
	KindNonWindows  = "non_windows"
)

// Status 防火墙配置结果（面向 UI，不含命令行原始输出）
type Status struct {
	OK         bool
	Brief      string
	Detail     string
	Kind       string
	RulesOK    int
	RulesTotal int
	NeedAdmin  bool
}

func (s Status) SummaryLine() string {
	if s.Brief != "" {
		return s.Brief
	}
	if s.OK {
		return "防火墙已配置"
	}
	return "防火墙待配置"
}
