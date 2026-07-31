package logx

import (
	"strings"
	"testing"

	"github.com/photomate/desktop-go/internal/i18n"
)

func TestLocalizeStructuredLine(t *testing.T) {
	_ = i18n.Init()
	i18n.SetLocale("zh-Hans")

	line := `[2025-01-01T00:00:00Z] [INFO] [INIT] log.init.startup | {"archive":"/tmp"}`
	got := LocalizeLine(line)
	if got == line {
		t.Fatalf("expected translation, got %q", got)
	}
	if !strings.Contains(got, "影伴桌面端启动") {
		t.Fatalf("got %q", got)
	}
}
