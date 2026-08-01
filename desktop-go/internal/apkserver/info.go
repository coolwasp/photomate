package apkserver

import (
	"fmt"
	"os"
	"path/filepath"
)

// ApkFileName 公开下载文件名（二维码 URL 路径与 Content-Disposition 使用此名）
const ApkFileName = "photomate.apk"

// InstallInfo 手机端 APK 安装引导信息
type InstallInfo struct {
	Available     bool
	DownloadURL   string
	APKPath       string
	APKDir        string
	FileSize      int64
	FileSizeLabel string
	LocalIP       string
	Port          int
	Message       string
	Reason        string // missing, read_error, ok
}

// ResolveApkPath 查找安装包（优先 photomate.apk，兼容旧名 app-release.apk）
func ResolveApkPath() string {
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	dir := filepath.Dir(exe)
	candidates := []string{
		filepath.Join(dir, ApkFileName),
		filepath.Join(dir, "app-release.apk"),
	}
	for _, p := range candidates {
		if st, err := os.Stat(p); err == nil && !st.IsDir() {
			return p
		}
	}
	return ""
}

func DefaultApkPath() string {
	return filepath.Join(filepath.Dir(mustExeDir()), ApkFileName)
}

func mustExeDir() string {
	exe, err := os.Executable()
	if err != nil {
		return "."
	}
	return filepath.Dir(exe)
}

// BuildInstallInfo 构建下载 URL 等信息（供二维码展示）
func BuildInstallInfo(localIP string, port int) InstallInfo {
	apkDir := mustExeDir()
	apkPath := ResolveApkPath()
	if apkPath == "" {
		return InstallInfo{
			Available: false,
			Reason:    "missing",
			APKPath:   filepath.Join(apkDir, ApkFileName),
			APKDir:    apkDir,
			LocalIP:   localIP,
			Port:      port,
			Message: fmt.Sprintf(
				"未找到安装包。请将 %s 放到程序同目录：\n%s",
				ApkFileName, apkDir,
			),
		}
	}
	st, err := os.Stat(apkPath)
	if err != nil {
		return InstallInfo{
			Available: false,
			Reason:    "read_error",
			APKDir:    apkDir,
			Message:   "无法读取安装包文件",
		}
	}
	// 二维码始终指向 /photomate.apk（与 HTTP 路由一致）
	url := fmt.Sprintf("http://%s:%d/%s", localIP, port, ApkFileName)
	return InstallInfo{
		Available:     true,
		Reason:        "ok",
		DownloadURL:   url,
		APKPath:       apkPath,
		APKDir:        filepath.Dir(apkPath),
		FileSize:      st.Size(),
		FileSizeLabel: formatSize(st.Size()),
		LocalIP:       localIP,
		Port:          port,
		Message:       "请使用安卓手机扫描下方二维码下载并安装 photomate",
	}
}

func formatSize(n int64) string {
	if n < 1024 {
		return fmt.Sprintf("%d B", n)
	}
	if n < 1024*1024 {
		return fmt.Sprintf("%.1f KB", float64(n)/1024)
	}
	if n < 1024*1024*1024 {
		return fmt.Sprintf("%.1f MB", float64(n)/(1024*1024))
	}
	return fmt.Sprintf("%.2f GB", float64(n)/(1024*1024*1024))
}
