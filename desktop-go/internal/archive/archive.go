package archive

import (
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/photomate/desktop-go/internal/device"
	proto "github.com/photomate/protocol-go"
)

type Service struct {
	root string
}

type Stats struct {
	TotalFiles int
	TotalSize  int64
}

func New(root string) *Service {
	_ = os.MkdirAll(root, 0o755)
	return &Service{root: root}
}

func (s *Service) Root() string { return s.root }

func (s *Service) SetRoot(root string) {
	s.root = root
	_ = os.MkdirAll(root, 0o755)
}

func (s *Service) PathFor(f proto.FileMetaV2) string {
	t := time.Now()
	if f.ModifiedAt > 0 {
		t = time.UnixMilli(f.ModifiedAt)
	}
	year := t.Format("2006")
	month := t.Format("01")
	dir := filepath.Join(s.root, year, month)
	_ = os.MkdirAll(dir, 0o755)
	safe := device.SanitizeFileName(f.Name)
	target := filepath.Join(dir, safe)
	if _, err := os.Stat(target); os.IsNotExist(err) {
		return target
	}
	ext := filepath.Ext(safe)
	base := strings.TrimSuffix(safe, ext)
	for i := 1; i < 10000; i++ {
		candidate := filepath.Join(dir, base+"_"+itoa(i)+ext)
		if _, err := os.Stat(candidate); os.IsNotExist(err) {
			return candidate
		}
	}
	return target
}

func (s *Service) Stats() Stats {
	var st Stats
	_ = filepath.Walk(s.root, func(path string, info os.FileInfo, err error) error {
		if err != nil || info.IsDir() {
			return nil
		}
		if strings.HasPrefix(filepath.Base(path), ".") {
			return nil
		}
		st.TotalFiles++
		st.TotalSize += info.Size()
		return nil
	})
	return st
}

func itoa(i int) string {
	const digits = "0123456789"
	if i == 0 {
		return "0"
	}
	var b [20]byte
	pos := len(b)
	for i > 0 {
		pos--
		b[pos] = digits[i%10]
		i /= 10
	}
	return string(b[pos:])
}
