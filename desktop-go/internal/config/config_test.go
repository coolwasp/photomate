package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadSaveArchivePath(t *testing.T) {
	dir := t.TempDir()
	s, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if s.path == "" {
		t.Fatal("expected config path to be set")
	}

	custom := filepath.Join(dir, "my-backup")
	s.SetArchivePath(custom)
	if err := s.Save(); err != nil {
		t.Fatal(err)
	}

	loaded, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if loaded.ArchivePath != custom {
		t.Fatalf("archive path = %q, want %q", loaded.ArchivePath, custom)
	}
}

func TestNormalizePathWindowsURI(t *testing.T) {
	got := normalizePath("/D:/Photos/backup")
	want := filepath.Clean(`D:\Photos\backup`)
	if got != want {
		t.Fatalf("normalizePath = %q, want %q", got, want)
	}
}

func TestLoadMissingConfigFile(t *testing.T) {
	dir := t.TempDir()
	s, err := Load(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, "config.json")); !os.IsNotExist(err) {
		t.Fatalf("expected no config file yet, stat err=%v", err)
	}
	s.SetArchivePath(filepath.Join(dir, "saved"))
	if err := s.Save(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, "config.json")); err != nil {
		t.Fatalf("config file not created: %v", err)
	}
}
