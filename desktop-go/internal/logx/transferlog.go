package logx

import (
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

var (
	mu      sync.Mutex
	file    *os.File
	logPath string
)

func Init(dir string) (string, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	path := filepath.Join(dir, "transfer.log")
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		return "", err
	}
	mu.Lock()
	if file != nil {
		_ = file.Close()
	}
	file = f
	logPath = path
	mu.Unlock()

	log.SetOutput(&lockedWriter{w: f})
	log.SetFlags(log.Ldate | log.Ltime | log.Lmicroseconds)
	return path, nil
}

type lockedWriter struct {
	w io.Writer
}

func (lw *lockedWriter) Write(p []byte) (int, error) {
	mu.Lock()
	defer mu.Unlock()
	return lw.w.Write(p)
}

func Path() string {
	mu.Lock()
	defer mu.Unlock()
	return logPath
}

func Dir() string {
	return filepath.Dir(Path())
}

func InfoKey(tag, key string, fields map[string]any) {
	write("INFO", tag, key, fields)
}

func WarnKey(tag, key string, fields map[string]any) {
	write("WARN", tag, key, fields)
}

func ErrorKey(tag, key string, fields map[string]any) {
	write("ERROR", tag, key, fields)
}

// 兼容旧调用：msg 作为 i18n key
func Info(tag, msg string, fields map[string]any) {
	InfoKey(tag, msg, fields)
}

func Warn(tag, msg string, fields map[string]any) {
	WarnKey(tag, msg, fields)
}

func Error(tag, msg string, fields map[string]any) {
	ErrorKey(tag, msg, fields)
}

func write(level, tag, key string, fields map[string]any) {
	line := formatLine(level, tag, key, fields)
	mu.Lock()
	defer mu.Unlock()
	if file != nil {
		_, _ = file.WriteString(line + "\n")
	}
}

func formatLine(level, tag, key string, fields map[string]any) string {
	ts := time.Now().Format(time.RFC3339Nano)
	if len(fields) > 0 {
		b, _ := json.Marshal(fields)
		return fmt.Sprintf("[%s] [%s] [%s] %s | %s", ts, level, tag, key, string(b))
	}
	return fmt.Sprintf("[%s] [%s] [%s] %s", ts, level, tag, key)
}

// RecentLocalized 读取并翻译日志行
func RecentLocalized(maxLines int) (string, error) {
	raw, err := Recent(maxLines)
	if err != nil || raw == "" {
		return raw, err
	}
	lines := strings.Split(raw, "\n")
	out := make([]string, 0, len(lines))
	for _, line := range lines {
		if line == "" {
			continue
		}
		out = append(out, LocalizeLine(line))
	}
	return strings.Join(out, "\n"), nil
}

// Recent 读取日志末尾若干行（最多扫描文件尾部 512KB）
func Recent(maxLines int) (string, error) {
	if maxLines <= 0 {
		maxLines = 200
	}
	mu.Lock()
	path := logPath
	mu.Unlock()
	if path == "" {
		return "", nil
	}

	info, err := os.Stat(path)
	if err != nil {
		if os.IsNotExist(err) {
			return "", nil
		}
		return "", err
	}

	const maxRead = 512 * 1024
	readSize := info.Size()
	offset := int64(0)
	if readSize > maxRead {
		offset = readSize - maxRead
		readSize = maxRead
	}

	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()

	if offset > 0 {
		if _, err := f.Seek(offset, io.SeekStart); err != nil {
			return "", err
		}
	}
	data, err := io.ReadAll(f)
	if err != nil {
		return "", err
	}
	text := string(data)
	if offset > 0 {
		if idx := strings.Index(text, "\n"); idx >= 0 {
			text = text[idx+1:]
		}
	}
	lines := strings.Split(strings.TrimRight(text, "\n"), "\n")
	if len(lines) > maxLines {
		lines = lines[len(lines)-maxLines:]
	}
	return strings.Join(lines, "\n"), nil
}

func OpenFolder() error {
	return openPath(Dir())
}

func OpenFile() error {
	return openPath(Path())
}

func openPath(path string) error {
	if path == "" {
		return fmt.Errorf("log path not initialized")
	}
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		if fi, err := os.Stat(path); err == nil && fi.IsDir() {
			cmd = exec.Command("explorer", path)
		} else {
			cmd = exec.Command("cmd", "/c", "start", "", path)
		}
	case "darwin":
		cmd = exec.Command("open", path)
	default:
		cmd = exec.Command("xdg-open", path)
	}
	return cmd.Start()
}
