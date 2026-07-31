package device

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net"
	"os"
	"strings"
)

func LocalIPv4() string {
	ips := LocalIPv4All()
	if len(ips) > 0 {
		return ips[0]
	}
	return "127.0.0.1"
}

// LocalIPv4All 返回可用局域网 IPv4，优先 192.168/10.x，跳过常见虚拟网卡
func LocalIPv4All() []string {
	ifaces, err := net.Interfaces()
	if err != nil {
		return nil
	}

	type candidate struct {
		ip      string
		priority int
	}
	var list []candidate

	for _, iface := range ifaces {
		name := strings.ToLower(iface.Name)
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		if isVirtualInterface(name) {
			continue
		}
		addrs, _ := iface.Addrs()
		for _, addr := range addrs {
			ip := extractIPv4(addr)
			if ip == "" || isBadIP(ip) {
				continue
			}
			list = append(list, candidate{ip: ip, priority: ipPriority(ip)})
		}
	}

	if len(list) == 0 {
		return nil
	}

	best := list[0]
	for _, c := range list[1:] {
		if c.priority > best.priority {
			best = c
		}
	}

	seen := map[string]bool{best.ip: true}
	out := []string{best.ip}
	for _, c := range list {
		if !seen[c.ip] {
			seen[c.ip] = true
			out = append(out, c.ip)
		}
	}
	return out
}

// BroadcastTargets 生成 UDP 广播地址（全局 + 子网定向）
func BroadcastTargets(ip string) []string {
	seen := map[string]bool{"255.255.255.255": true}
	out := []string{"255.255.255.255"}
	parts := strings.Split(ip, ".")
	if len(parts) == 4 {
		subnet := fmt.Sprintf("%s.%s.%s.255", parts[0], parts[1], parts[2])
		if !seen[subnet] {
			out = append(out, subnet)
		}
	}
	return out
}

func isVirtualInterface(name string) bool {
	virtual := []string{
		"virtual", "vmware", "vbox", "vethernet", "hyper-v", "docker",
		"wsl", "npcap", "loopback", "bluetooth", "tun", "tap",
	}
	for _, v := range virtual {
		if strings.Contains(name, v) {
			return true
		}
	}
	return false
}

func extractIPv4(addr net.Addr) string {
	switch v := addr.(type) {
	case *net.IPNet:
		return v.IP.To4().String()
	case *net.IPAddr:
		if ip := v.IP.To4(); ip != nil {
			return ip.String()
		}
	}
	return ""
}

func isBadIP(ip string) bool {
	return ip == "" || ip == "0.0.0.0" || strings.HasPrefix(ip, "127.") || strings.HasPrefix(ip, "169.254.")
}

func ipPriority(ip string) int {
	switch {
	case strings.HasPrefix(ip, "192.168."):
		return 100
	case strings.HasPrefix(ip, "10."):
		return 90
	case strings.HasPrefix(ip, "172."):
		parts := strings.Split(ip, ".")
		if len(parts) >= 2 {
			sec := 0
			fmt.Sscanf(parts[1], "%d", &sec)
			if sec >= 16 && sec <= 31 {
				return 80
			}
		}
		return 10
	default:
		return 1
	}
}

func DeviceID() string {
	host, _ := os.Hostname()
	h := sha256.Sum256([]byte(host + "|photomate-pc"))
	return hex.EncodeToString(h[:8])
}

func DeviceName() string {
	host, err := os.Hostname()
	if err != nil || host == "" {
		return "我的电脑"
	}
	return host
}

func Platform() string {
	return "windows"
}

func SanitizeFileName(name string) string {
	replacer := strings.NewReplacer(
		"<", "_", ">", "_", ":", "_", "\"", "_",
		"/", "_", "\\", "_", "|", "_", "?", "_", "*", "_",
	)
	return replacer.Replace(name)
}
