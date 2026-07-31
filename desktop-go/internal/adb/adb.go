package adb

import (
	"bytes"
	"context"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/photomate/desktop-go/internal/logx"
)

const (
	TransferModeWiFi = "wifi"
	TransferModeUSB  = "usb"
	TransferModeAuto = "auto"

	StateNoADB         = "no_adb"
	StateExecFailed    = "exec_failed"
	StateReverseReady  = "reverse_ready"
	StateReverseFailed = "reverse_failed"
	StatePortsNotReady = "ports_not_ready"
	StateUnauthorized  = "unauthorized"
	StateOffline       = "offline"
	StateNoDevice      = "no_device"
)

type Diagnostics struct {
	AdbAvailable  bool     `json:"adbAvailable"`
	Path          string   `json:"path"`
	State         string   `json:"state"`
	Message       string   `json:"message"`
	Hint           string   `json:"hint"`
	ReverseActive  bool     `json:"reverseActive"`
	Devices        []string `json:"devices"`
	Unauthorized   []string `json:"unauthorized"`
	Offline        []string `json:"offline"`
	DeviceCount    int      `json:"deviceCount"`
	ReverseList    string   `json:"reverseList"`
	SignalReady    bool     `json:"signalReady"`
	DataReady      bool     `json:"dataReady"`
	DevicesRaw     string   `json:"devicesRaw"`
	UnauthorizedN  int      `json:"unauthorizedCount"`
	OfflineN       int      `json:"offlineCount"`
}

// 兼容旧 UI 字段
func (d Diagnostics) Available() bool { return d.AdbAvailable }

var (
	lastDeviceKey string
	noDeviceTicks int
	adbMu         sync.Mutex
)

func exeDir() string {
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	return filepath.Dir(exe)
}

// ResolvePath 对齐 Electron resolveAdbPath 候选顺序
func ResolvePath() string {
	candidates := []string{}
	if p := os.Getenv("ADB"); p != "" {
		candidates = append(candidates, p)
	}
	if home := os.Getenv("ANDROID_HOME"); home != "" {
		candidates = append(candidates, filepath.Join(home, "platform-tools", "adb.exe"))
		candidates = append(candidates, filepath.Join(home, "platform-tools", "adb"))
	}
	if sdk := os.Getenv("ANDROID_SDK_ROOT"); sdk != "" {
		candidates = append(candidates, filepath.Join(sdk, "platform-tools", "adb.exe"))
		candidates = append(candidates, filepath.Join(sdk, "platform-tools", "adb"))
	}
	if local := os.Getenv("LOCALAPPDATA"); local != "" {
		candidates = append(candidates, filepath.Join(local, "Android", "Sdk", "platform-tools", "adb.exe"))
	}
	if profile := os.Getenv("USERPROFILE"); profile != "" {
		candidates = append(candidates, filepath.Join(profile, "AppData", "Local", "Android", "Sdk", "platform-tools", "adb.exe"))
	}
	if dir := exeDir(); dir != "" {
		candidates = append(candidates,
			filepath.Join(dir, "tools", "platform-tools", "adb.exe"),
			filepath.Join(dir, "platform-tools", "adb.exe"),
		)
	}
	candidates = append(candidates, `D:\android\android-sdk-windows\platform-tools\adb.exe`)
	if pf := os.Getenv("ProgramFiles(x86)"); pf != "" {
		candidates = append(candidates, filepath.Join(pf, "Android", "android-sdk", "platform-tools", "adb.exe"))
	}
	candidates = append(candidates, "adb")

	for _, c := range candidates {
		if c == "adb" {
			if _, err := exec.LookPath("adb"); err == nil {
				return "adb"
			}
			continue
		}
		if fileExists(c) {
			return c
		}
	}
	return ""
}

func fileExists(path string) bool {
	_, err := os.Stat(path)
	return err == nil
}

func adbDir(adbPath string) string {
	if adbPath == "" || adbPath == "adb" {
		return ""
	}
	return filepath.Dir(adbPath)
}

func run(args ...string) (string, error) {
	adbPath := ResolvePath()
	if adbPath == "" {
		return "", fmt.Errorf("adb not found")
	}
	cmd := exec.Command(adbPath, args...)
	cmd.Env = os.Environ()
	if dir := adbDir(adbPath); dir != "" {
		cmd.Dir = dir
		sep := string(os.PathListSeparator)
		cmd.Env = append(os.Environ(), "PATH="+dir+sep+os.Getenv("PATH"))
	}
	if runtime.GOOS == "windows" {
		cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	}
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	if err := cmd.Run(); err != nil {
		return out.String(), err
	}
	return out.String(), nil
}

func ensureServer() {
	_, _ = run("start-server")
}

// RestartServer 重启 adb 服务
func RestartServer() {
	out, err := run("kill-server")
	if err != nil {
		logx.WarnKey("ADB", "log.adb.kill_server", map[string]any{
			"Error": err.Error(), "Output": strings.TrimSpace(out),
		})
	}
	time.Sleep(300 * time.Millisecond)
	out, err = run("start-server")
	if err != nil {
		logx.WarnKey("ADB", "log.adb.start_server", map[string]any{
			"Error": err.Error(), "Output": strings.TrimSpace(out),
		})
	}
	adbMu.Lock()
	lastDeviceKey = ""
	adbMu.Unlock()
}

func listDevices() (authorized, unauthorized, offline []string, raw string, err error) {
	out, runErr := run("devices", "-l")
	raw = strings.TrimSpace(out)
	if runErr != nil {
		return nil, nil, nil, raw, runErr
	}
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "List of devices") {
			continue
		}
		parts := strings.Fields(line)
		if len(parts) < 2 {
			continue
		}
		id, state := parts[0], parts[1]
		switch state {
		case "device":
			authorized = append(authorized, id)
		case "unauthorized":
			unauthorized = append(unauthorized, id)
		case "offline":
			offline = append(offline, id)
		}
	}
	return authorized, unauthorized, offline, raw, nil
}

func runOnDevice(serial string, args ...string) (string, error) {
	if serial != "" {
		args = append([]string{"-s", serial}, args...)
	}
	return run(args...)
}

func reverseListAll() string {
	out, err := run("reverse", "--list")
	if err != nil {
		return strings.TrimSpace(out)
	}
	return strings.TrimSpace(out)
}

func reverseListDevice(serial string) string {
	out, err := runOnDevice(serial, "reverse", "--list")
	if err != nil {
		return strings.TrimSpace(out)
	}
	return strings.TrimSpace(out)
}

func reversePortsReady(list string, signalPort, dataPort int) bool {
	if list == "" {
		return false
	}
	sig := fmt.Sprintf("tcp:%d", signalPort)
	data := fmt.Sprintf("tcp:%d", dataPort)
	return strings.Contains(list, sig) && strings.Contains(list, data)
}

func reverseAlreadyExistsErr(err error) bool {
	if err == nil {
		return false
	}
	s := strings.ToLower(err.Error())
	return strings.Contains(s, "already") ||
		strings.Contains(s, "existing") ||
		strings.Contains(s, "已存在")
}

func removeReversePortOn(serial string, port int) {
	_, _ = runOnDevice(serial, "reverse", "--remove", fmt.Sprintf("tcp:%d", port))
}

func addReversePortOn(serial string, port int) error {
	_, err := runOnDevice(serial, "reverse", fmt.Sprintf("tcp:%d", port), fmt.Sprintf("tcp:%d", port))
	if err == nil || reverseAlreadyExistsErr(err) {
		return nil
	}
	logx.WarnKey("ADB", "log.adb.reverse_failed", map[string]any{
		"Port": port, "Serial": serial, "Error": err.Error(),
	})
	return err
}

func deviceReverseReady(serial string, signalPort, dataPort int) bool {
	if reversePortsReady(reverseListDevice(serial), signalPort, dataPort) {
		return true
	}
	// 部分机型/adb 版本下 -s reverse --list 为空，但全局 reverse --list 有记录
	return reversePortsReady(reverseListAll(), signalPort, dataPort)
}

func ensureReverseOnDevice(serial string, signalPort, dataPort int) bool {
	if deviceReverseReady(serial, signalPort, dataPort) {
		return true
	}
	list := reverseListDevice(serial)
	for _, port := range []int{signalPort, dataPort} {
		if strings.Contains(list, fmt.Sprintf("tcp:%d", port)) {
			continue
		}
		if err := addReversePortOn(serial, port); err != nil {
			// 添加失败仍再查一次列表，避免「已映射却判失败」
			if deviceReverseReady(serial, signalPort, dataPort) {
				return true
			}
			return false
		}
	}
	return deviceReverseReady(serial, signalPort, dataPort)
}

func setupReverseOnDevice(serial string, signalPort, dataPort int) bool {
	// 禁止热路径「先 remove 再 add」：会瞬间打断手机 127.0.0.1 转发，表现为连上又断 / Connection refused。
	// 仅当 add 失败且非「已存在」时，才对单个端口做一次 remove+add。
	for _, port := range []int{signalPort, dataPort} {
		if err := addReversePortOn(serial, port); err != nil {
			removeReversePortOn(serial, port)
			if err2 := addReversePortOn(serial, port); err2 != nil {
				if deviceReverseReady(serial, signalPort, dataPort) {
					return true
				}
				return false
			}
		}
	}
	return deviceReverseReady(serial, signalPort, dataPort)
}

// ReverseListHasPorts 全局 reverse --list 是否已含信令/数据端口
func ReverseListHasPorts(signalPort, dataPort int) bool {
	return reversePortsReady(reverseListAll(), signalPort, dataPort)
}

// EnsureReversePorts 为已授权设备补齐 reverse；任一设备就绪即视为成功（多机时勿因一台失败整盘判失败）。
func EnsureReversePorts(signalPort, dataPort int) bool {
	authorized, _, _, _, err := listDevices()
	if err != nil || len(authorized) == 0 {
		return false
	}
	anyOK := false
	for _, serial := range authorized {
		if ensureReverseOnDevice(serial, signalPort, dataPort) {
			anyOK = true
		}
	}
	if anyOK {
		return true
	}
	return reversePortsReady(reverseListAll(), signalPort, dataPort)
}

// SetupReversePorts 强制为所有已授权设备重建 reverse。
func SetupReversePorts(signalPort, dataPort int) bool {
	authorized, _, _, _, err := listDevices()
	if err != nil || len(authorized) == 0 {
		return false
	}
	anyOK := false
	for _, serial := range authorized {
		if setupReverseOnDevice(serial, signalPort, dataPort) {
			anyOK = true
		}
	}
	if anyOK {
		return true
	}
	return reversePortsReady(reverseListAll(), signalPort, dataPort)
}

// localTCPReachable 探测本机传输端口是否已监听。
// 须与 transfer 一致探测 0.0.0.0：在 Windows 上对 127.0.0.1 Listen
// 可能在 0.0.0.0 已监听时仍成功，从而误报「电脑端未就绪」。
func localTCPReachable(port int) bool {
	ln, err := net.Listen("tcp4", net.JoinHostPort("0.0.0.0", strconv.Itoa(port)))
	if err != nil {
		// 端口已被占用 → 服务在听
		return true
	}
	_ = ln.Close()
	return false
}

// GetDiagnostics 对齐 Electron getAdbDiagnostics
func GetDiagnostics(signalPort, dataPort int) Diagnostics {
	adbPath := ResolvePath()
	if adbPath == "" {
		return Diagnostics{
			State:   StateNoADB,
			Message: "未找到 adb 工具",
			Hint:    "请安装 Android SDK Platform-Tools，或将 platform-tools 放到程序目录 tools/platform-tools/，或设置 ANDROID_HOME",
		}
	}

	ensureServer()
	authorized, unauthorized, offline, raw, listErr := listDevices()

	d := Diagnostics{
		AdbAvailable: true,
		Path:         adbPath,
		Devices:      authorized,
		Unauthorized: unauthorized,
		Offline:      offline,
		DevicesRaw:   raw,
		UnauthorizedN: len(unauthorized),
		OfflineN:     len(offline),
		DeviceCount:  len(authorized),
		SignalReady:  localTCPReachable(signalPort),
		DataReady:    localTCPReachable(dataPort),
	}

	if listErr != nil {
		d.State = StateExecFailed
		d.Message = "adb 执行失败"
		d.Hint = "请确认 adb 可执行，或关闭 Android Studio 等占用 adb 的程序后点击「重启 adb 服务」"
		logx.WarnKey("ADB", "log.adb.devices_failed", map[string]any{
			"Error": listErr.Error(), "Output": raw,
		})
		return d
	}

	if len(authorized) > 0 {
		deviceKey := strings.Join(authorized, ",")
		adbMu.Lock()
		force := deviceKey != lastDeviceKey
		if force {
			lastDeviceKey = deviceKey
		}
		adbMu.Unlock()

		// 只做 Ensure 补齐，绝不在周期探测里 tear-down reverse（避免手机连上又断）
		d.ReverseActive = EnsureReversePorts(signalPort, dataPort)
		if !d.ReverseActive && force {
			// 设备集合变化时再 Ensure 一次；Setup 已改为优先 add，仅冲突才单端口重建
			d.ReverseActive = SetupReversePorts(signalPort, dataPort)
		}
		d.ReverseList = reverseListAll()
		// 列表已有两端映射时，即使 setup 返回失败也视为映射成功（与手机 USB 探活一致）
		if !d.ReverseActive && reversePortsReady(d.ReverseList, signalPort, dataPort) {
			d.ReverseActive = true
		}
		// 仅有信令映射、缺数据口时强制补齐 52892（避免手机只能走慢速信令传图）
		if strings.Contains(d.ReverseList, fmt.Sprintf("tcp:%d", signalPort)) &&
			!strings.Contains(d.ReverseList, fmt.Sprintf("tcp:%d", dataPort)) {
			_ = EnsureReversePorts(signalPort, dataPort)
			d.ReverseList = reverseListAll()
			d.ReverseActive = reversePortsReady(d.ReverseList, signalPort, dataPort)
		}
		if d.ReverseActive {
			if !d.SignalReady || !d.DataReady {
				// 映射已成功，仅电脑端端口未就绪 —— 勿显示「映射失败」
				d.State = StatePortsNotReady
				d.Message = "adb reverse 已配置，但电脑端传输服务未就绪"
				d.Hint = "请确认影伴电脑端已打开且未退出；网络详情中信令/数据端口应已监听"
			} else {
				d.State = StateReverseReady
				d.Message = fmt.Sprintf("已检测到 %d 台 Android 设备，adb reverse 已就绪", len(authorized))
				d.Hint = "手机端请开启 USB 调试并保持数据线连接"
				if force {
					logx.InfoKey("ADB", "log.adb.reverse_ready", map[string]any{
						"devices": authorized,
						"reverse": d.ReverseList,
					})
				}
			}
		} else {
			d.State = StateReverseFailed
			d.Message = fmt.Sprintf("已检测到 %d 台 Android 设备，adb reverse 配置失败", len(authorized))
			d.Hint = "请重新插拔 USB 线，或点击「重启 adb 服务」"
		}
		return d
	}

	adbMu.Lock()
	lastDeviceKey = ""
	adbMu.Unlock()

	switch {
	case len(unauthorized) > 0:
		d.State = StateUnauthorized
		d.Message = "手机已连接但未授权 USB 调试"
		d.Hint = "请在手机上点击「允许 USB 调试」，然后重新插拔数据线"
	case len(offline) > 0:
		d.State = StateOffline
		d.Message = "检测到设备但状态异常"
		d.Hint = "请将 USB 模式改为「文件传输 / MTP」，换线/换口后重试"
	default:
		d.State = StateNoDevice
		d.Message = "adb 正常，但未检测到 Android 设备"
		d.Hint = strings.Join([]string{
			"1. 手机开启「开发者选项 → USB 调试」（仅 MTP 不够）",
			"2. USB 连接模式选「文件传输」",
			"3. 换数据线 / USB 口后重试",
			"4. 仍无效请安装手机厂商 USB 驱动",
		}, "\n")
	}
	return d
}

// ProbeOnce 供 UI 刷新
func ProbeOnce(signalPort, dataPort int) Diagnostics {
	return GetDiagnostics(signalPort, dataPort)
}

// MaintainReverse 后台维护（兼容旧调用，内部转 GetDiagnostics）
func MaintainReverse(ctx context.Context, signalPort, dataPort int, onChange func(Diagnostics)) {
	go func() {
		ticker := time.NewTicker(3 * time.Second)
		defer ticker.Stop()
		var last Diagnostics
		report := func(force bool) {
			d := GetDiagnostics(signalPort, dataPort)
			if !force && diagnosticsEqual(last, d) {
				return
			}
			last = d
			if onChange != nil {
				onChange(d)
			}
		}
		report(true)
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				adbMu.Lock()
				noDeviceTicks++
				tick := noDeviceTicks
				adbMu.Unlock()
				if len(last.Devices) == 0 && tick%10 == 0 {
					logx.InfoKey("ADB", "log.adb.restart_idle", nil)
					RestartServer()
				}
				report(false)
			}
		}
	}()
}

func diagnosticsEqual(a, b Diagnostics) bool {
	return a.ReverseActive == b.ReverseActive &&
		a.State == b.State &&
		a.DeviceCount == b.DeviceCount &&
		a.UnauthorizedN == b.UnauthorizedN &&
		a.OfflineN == b.OfflineN &&
		a.SignalReady == b.SignalReady &&
		a.DataReady == b.DataReady
}

// SetupReverse 兼容旧调用
func SetupReverse(signalPort, dataPort int) Diagnostics {
	return GetDiagnostics(signalPort, dataPort)
}
