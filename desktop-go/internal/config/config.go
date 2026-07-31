package config

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
)

type Store struct {
	path        string
	ArchivePath string `json:"archivePath"`
	Language    string `json:"language"`
	// ReTransferIfDeleted 为 true 时：备份目录中已删除的文件可再次接收；默认 false（仍按索引秒传跳过）。
	ReTransferIfDeleted bool `json:"reTransferIfDeleted"`
}

func DefaultArchivePath() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Pictures", "影伴备份")
}

func normalizePath(p string) string {
	p = strings.TrimSpace(p)
	if p == "" {
		return p
	}
	// Fyne 在 Windows 上可能返回 /C:/path 形式
	if len(p) >= 3 && p[0] == '/' && p[2] == ':' {
		p = p[1:]
	}
	return filepath.Clean(filepath.FromSlash(p))
}

func Load(dir string) (*Store, error) {
	path := filepath.Join(dir, "config.json")
	s := &Store{
		path:        path,
		ArchivePath: DefaultArchivePath(),
	}
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return s, nil
		}
		return nil, err
	}
	if err := json.Unmarshal(data, s); err != nil {
		return s, err
	}
	if s.ArchivePath == "" {
		s.ArchivePath = DefaultArchivePath()
	} else {
		s.ArchivePath = normalizePath(s.ArchivePath)
	}
	s.path = path
	return s, nil
}

func (s *Store) Save() error {
	if s.path == "" {
		return nil
	}
	data, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(s.path, data, 0o644)
}

func (s *Store) SetArchivePath(p string) {
	s.ArchivePath = normalizePath(p)
}