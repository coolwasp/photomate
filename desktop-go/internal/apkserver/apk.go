package apkserver

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"

	"github.com/photomate/desktop-go/internal/logx"
)

type Service struct {
	server  *http.Server
	apkPath string
}

func Start(port int, apkPath string) *Service {
	if apkPath == "" {
		apkPath = ResolveApkPath()
	}
	if apkPath == "" {
		return nil
	}
	mux := http.NewServeMux()
	serve := func(w http.ResponseWriter, r *http.Request) {
		if _, err := os.Stat(apkPath); err != nil {
			http.Error(w, "APK not found", http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Type", "application/vnd.android.package-archive")
		w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, ApkFileName))
		http.ServeFile(w, r, apkPath)
	}
	mux.HandleFunc("/", serve)
	mux.HandleFunc("/"+ApkFileName, serve)

	s := &http.Server{Addr: fmt.Sprintf(":%d", port), Handler: mux}
	go func() {
		if err := s.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			logx.WarnKey("APK", "log.apk.server_error", map[string]any{"Error": err.Error()})
		}
	}()
	logx.InfoKey("APK", "log.apk.serving", map[string]any{
		"Name": filepath.Base(apkPath), "Port": port,
	})
	return &Service{server: s, apkPath: apkPath}
}

func (s *Service) Stop() {
	if s.server != nil {
		_ = s.server.Close()
	}
}

func (s *Service) Path() string {
	if s == nil {
		return ""
	}
	return s.apkPath
}
