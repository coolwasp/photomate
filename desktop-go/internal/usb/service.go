package usb

import (
	"context"
	"fmt"
	"sync"
	"time"

	"github.com/photomate/desktop-go/internal/adb"
	"github.com/photomate/desktop-go/internal/device"
)

// Service 对齐 Electron UsbMtpService（Android adb reverse 部分）
type Service struct {
	mu            sync.Mutex
	lastDeviceID  string
	reverseActive bool
	lastDiag      adb.Diagnostics
	onDiagnostics func(adb.Diagnostics)
	onAttached    func(deviceID string)
	onDetached    func()
}

func New(onDiagnostics func(adb.Diagnostics), onAttached func(string), onDetached func()) *Service {
	return &Service{
		onDiagnostics: onDiagnostics,
		onAttached:    onAttached,
		onDetached:    onDetached,
	}
}

func (s *Service) Start(ctx context.Context, signalPort, dataPort int) {
	go func() {
		ticker := time.NewTicker(3 * time.Second)
		defer ticker.Stop()
		s.checkOnce(signalPort, dataPort)
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				s.checkOnce(signalPort, dataPort)
			}
		}
	}()
}

func (s *Service) IsActive() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.lastDeviceID != "" && s.reverseActive && s.lastDiag.SignalReady && s.lastDiag.DataReady
}

func (s *Service) LastDiagnostics() adb.Diagnostics {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.lastDiag
}

// BroadcastIPs 对齐 Electron getBroadcastIps：USB 就绪时包含 127.0.0.1
func (s *Service) BroadcastIPs(wifiIP string) []string {
	s.mu.Lock()
	active := s.lastDeviceID != "" && s.reverseActive && s.lastDiag.SignalReady && s.lastDiag.DataReady
	s.mu.Unlock()

	seen := map[string]bool{}
	var ips []string
	add := func(ip string) {
		if ip == "" || seen[ip] {
			return
		}
		seen[ip] = true
		ips = append(ips, ip)
	}
	if active {
		add("127.0.0.1")
	}
	add(wifiIP)
	if len(ips) == 0 {
		add(device.LocalIPv4())
	}
	return ips
}

func (s *Service) TransferMode() string {
	if s.IsActive() {
		return adb.TransferModeUSB
	}
	return adb.TransferModeWiFi
}

func (s *Service) Refresh(signalPort, dataPort int) {
	s.checkOnce(signalPort, dataPort)
}

func (s *Service) checkOnce(signalPort, dataPort int) {
	diag := adb.GetDiagnostics(signalPort, dataPort)

	s.mu.Lock()
	prevID := s.lastDeviceID
	prevReverse := s.reverseActive
	s.lastDiag = diag

	if !diag.AdbAvailable || len(diag.Devices) == 0 {
		if prevID != "" {
			s.lastDeviceID = ""
			s.reverseActive = false
			s.mu.Unlock()
			s.onDiagnostics(diag)
			if s.onDetached != nil {
				s.onDetached()
			}
			return
		}
		s.reverseActive = false
		s.mu.Unlock()
		s.onDiagnostics(diag)
		return
	}

	deviceID := diag.Devices[0]
	mappingOK := diag.ReverseActive
	if !mappingOK {
		// 全局 reverse 列表已有端口：勿重建，避免打断手机已建立的 USB 通道
		if adb.ReverseListHasPorts(signalPort, dataPort) {
			mappingOK = true
			diag.ReverseActive = true
		} else {
			// 周期维护只用 Ensure 补齐，不用 tear-down 式 Setup
			mappingOK = adb.EnsureReversePorts(signalPort, dataPort)
			diag.ReverseActive = mappingOK
		}
	}
	if mappingOK {
		if diag.SignalReady && diag.DataReady {
			diag.State = adb.StateReverseReady
			diag.Message = fmt.Sprintf("已检测到 %d 台 Android 设备，adb reverse 已就绪", diag.DeviceCount)
		} else {
			diag.State = adb.StatePortsNotReady
			diag.Message = "adb reverse 已配置，但电脑端传输服务未就绪"
		}
	}

	usbReady := mappingOK && diag.SignalReady && diag.DataReady
	s.lastDeviceID = deviceID
	s.reverseActive = usbReady
	attached := deviceID != prevID
	s.mu.Unlock()

	s.onDiagnostics(diag)

	if attached && s.onAttached != nil {
		s.onAttached(deviceID)
	} else if prevReverse && !usbReady && mappingOK {
		// 映射在但服务未就绪：不重建 reverse，等电脑端端口起来
	} else if prevReverse && !mappingOK {
		_ = adb.EnsureReversePorts(signalPort, dataPort)
	}
}
