package discovery

import (
	"context"
	"encoding/json"
	"net"
	"strings"
	"sync"
	"time"

	"github.com/photomate/desktop-go/internal/device"
	"github.com/photomate/desktop-go/internal/logx"
	proto "github.com/photomate/protocol-go"
)

const mobileStaleDuration = 45 * time.Second

// MobileDevice UDP 发现到的手机
type MobileDevice struct {
	DeviceID   string
	DeviceName string
	Platform   string
	IP         string
	LastSeen   time.Time
}

type Options struct {
	DeviceID        string
	Name            string
	GetIP           func() string
	GetBroadcastIPs func() []string
	GetTransferMode func() string
}

type Service struct {
	mu              sync.Mutex
	conn            *net.UDPConn
	cancel          context.CancelFunc
	deviceID        string
	name            string
	getIP           func() string
	getBroadcastIPs func() []string
	getTransferMode func() string
	knownMobiles    map[string]MobileDevice
	onFound         func(MobileDevice)
	onLost          func(string)
}

func New(opts Options) *Service {
	getIP := opts.GetIP
	if getIP == nil {
		getIP = device.LocalIPv4
	}
	return &Service{
		deviceID:        opts.DeviceID,
		name:            opts.Name,
		getIP:           getIP,
		getBroadcastIPs: opts.GetBroadcastIPs,
		getTransferMode: opts.GetTransferMode,
		knownMobiles:    map[string]MobileDevice{},
	}
}

func (s *Service) SetMobileCallbacks(onFound func(MobileDevice), onLost func(string)) {
	s.mu.Lock()
	s.onFound = onFound
	s.onLost = onLost
	s.mu.Unlock()
}

// NoteMobile 供传输层 probe 握手注册手机在线（UDP 被拦时仍可更新 UI）
func (s *Service) NoteMobile(m MobileDevice) {
	if m.DeviceID == "" {
		return
	}
	if m.LastSeen.IsZero() {
		m.LastSeen = time.Now()
	}
	s.noteMobile(m)
}

func (s *Service) Start(ctx context.Context) error {
	addr, err := net.ResolveUDPAddr("udp4", ":52888")
	if err != nil {
		return err
	}
	conn, err := net.ListenUDP("udp4", addr)
	if err != nil {
		return err
	}
	s.conn = conn
	ctx, s.cancel = context.WithCancel(ctx)
	go s.loop(ctx)
	go s.readLoop(ctx)
	go s.pruneLoop(ctx)
	return nil
}

func (s *Service) Stop() {
	if s.cancel != nil {
		s.cancel()
	}
	if s.conn != nil {
		_ = s.conn.Close()
	}
}

func (s *Service) loop(ctx context.Context) {
	ticker := time.NewTicker(time.Duration(proto.DiscoveryInterval) * time.Second)
	defer ticker.Stop()
	s.broadcast()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			s.broadcast()
		}
	}
}

func (s *Service) pruneLoop(ctx context.Context) {
	ticker := time.NewTicker(10 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			s.pruneStaleMobiles()
		}
	}
}

func (s *Service) readLoop(ctx context.Context) {
	buf := make([]byte, 4096)
	for {
		select {
		case <-ctx.Done():
			return
		default:
		}
		_ = s.conn.SetReadDeadline(time.Now().Add(500 * time.Millisecond))
		n, raddr, err := s.conn.ReadFromUDP(buf)
		if err != nil {
			if ne, ok := err.(net.Error); ok && ne.Timeout() {
				continue
			}
			return
		}
		s.onMobileDatagram(buf[:n], raddr)
	}
}

func (s *Service) onMobileDatagram(data []byte, raddr *net.UDPAddr) {
	var pkt proto.DiscoveryPacket
	if json.Unmarshal(data, &pkt) != nil {
		return
	}
	if !isDiscoveryMagic(pkt.Magic) {
		return
	}
	if pkt.DeviceID == "" || pkt.DeviceID == s.deviceID {
		return
	}
	p := strings.ToLower(pkt.Platform)
	if p != "android" && p != "ios" {
		return
	}

	ip := pkt.IP
	if raddr != nil && raddr.IP != nil {
		if ip == "" || ip == "127.0.0.1" {
			ip = raddr.IP.String()
		}
		s.unicastTo(raddr.IP.String())
	}

	name := strings.TrimSpace(pkt.DeviceName)
	if name == "" {
		name = "手机"
	}

	s.noteMobile(MobileDevice{
		DeviceID:   pkt.DeviceID,
		DeviceName: name,
		Platform:   pkt.Platform,
		IP:         ip,
		LastSeen:   time.Now(),
	})
}

func (s *Service) noteMobile(m MobileDevice) {
	s.mu.Lock()
	_, existed := s.knownMobiles[m.DeviceID]
	s.knownMobiles[m.DeviceID] = m
	cb := s.onFound
	s.mu.Unlock()
	if cb != nil {
		cb(m)
	}
	if !existed {
		logx.InfoKey("DISCOVERY", "log.discovery.mobile_online", map[string]any{
			"Name": m.DeviceName, "IP": m.IP,
		})
	}
}

func (s *Service) pruneStaleMobiles() {
	now := time.Now()
	var lost []string
	s.mu.Lock()
	for id, m := range s.knownMobiles {
		if now.Sub(m.LastSeen) > mobileStaleDuration {
			delete(s.knownMobiles, id)
			lost = append(lost, id)
		}
	}
	cb := s.onLost
	s.mu.Unlock()
	if cb == nil {
		return
	}
	for _, id := range lost {
		logx.InfoKey("DISCOVERY", "log.discovery.mobile_offline", map[string]any{"ID": id})
		cb(id)
	}
}

func isDiscoveryMagic(magic string) bool {
	return magic == proto.DiscoveryMagic || magic == "PHOTOMATE_DISCOVER_v1"
}

func (s *Service) transferMode() string {
	if s.getTransferMode != nil {
		if m := s.getTransferMode(); m != "" {
			return m
		}
	}
	return proto.TransferModeWiFi
}

type broadcastTarget struct {
	ip           string
	transferMode string
}

func (s *Service) buildBroadcastTargets() []broadcastTarget {
	mode := s.transferMode()
	seen := map[string]bool{}
	var targets []broadcastTarget
	add := func(ip, tm string) {
		key := ip + ":" + tm
		if ip == "" || seen[key] {
			return
		}
		seen[key] = true
		targets = append(targets, broadcastTarget{ip: ip, transferMode: tm})
	}

	// 对齐 Electron buildBroadcastTargets
	if mode == proto.TransferModeUSB {
		add("127.0.0.1", proto.TransferModeUSB)
		if s.getBroadcastIPs != nil {
			for _, ip := range s.getBroadcastIPs() {
				if ip != "127.0.0.1" {
					add(ip, proto.TransferModeUSB)
				}
			}
		}
	}

	primaryIP := s.getIP()
	if primaryIP == "" || primaryIP == "127.0.0.1" {
		for _, candidate := range device.LocalIPv4All() {
			if candidate != "" && candidate != "127.0.0.1" {
				primaryIP = candidate
				break
			}
		}
	}
	if mode == proto.TransferModeUSB {
		add(primaryIP, proto.TransferModeUSB)
	} else {
		add(primaryIP, mode)
	}
	return targets
}

func (s *Service) broadcast() {
	if s.conn == nil {
		return
	}
	targets := s.buildBroadcastTargets()
	for _, t := range targets {
		pkt := proto.NewDiscoveryPacket(s.deviceID, s.name, device.Platform(), t.ip, t.transferMode)
		data, err := json.Marshal(pkt)
		if err != nil {
			continue
		}
		seen := map[string]bool{}
		for _, srcIP := range device.LocalIPv4All() {
			if srcIP == "" {
				continue
			}
			for _, dest := range device.BroadcastTargets(srcIP) {
				if seen[dest] {
					continue
				}
				seen[dest] = true
				addr := &net.UDPAddr{IP: net.ParseIP(dest), Port: proto.DiscoveryPort}
				_, _ = s.conn.WriteToUDP(data, addr)
			}
		}
		if len(seen) == 0 {
			addr := &net.UDPAddr{IP: net.IPv4(255, 255, 255, 255), Port: proto.DiscoveryPort}
			_, _ = s.conn.WriteToUDP(data, addr)
		}
	}
}

func (s *Service) unicastTo(targetIP string) {
	if s.conn == nil || targetIP == "" {
		return
	}
	mode := s.transferMode()
	ip := s.getIP()
	if ip == "" || ip == "127.0.0.1" {
		ip = device.LocalIPv4()
	}
	pkt := proto.NewDiscoveryPacket(s.deviceID, s.name, device.Platform(), ip, mode)
	data, err := json.Marshal(pkt)
	if err != nil {
		return
	}
	addr, err := net.ResolveUDPAddr("udp4", net.JoinHostPort(targetIP, "52888"))
	if err != nil {
		return
	}
	_, _ = s.conn.WriteToUDP(data, addr)
}

func (s *Service) LogStart() {
	logx.InfoKey("DISCOVERY", "log.discovery.start", map[string]any{
		"Port": proto.DiscoveryPort,
		"IP":   s.getIP(),
		"Mode": s.transferMode(),
	})
}
