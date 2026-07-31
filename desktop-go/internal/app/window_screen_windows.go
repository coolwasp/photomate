//go:build windows

package app

import (
	"syscall"
	"unsafe"
)

func primaryScreenPixels() (width, height int) {
	user32 := syscall.NewLazyDLL("user32.dll")
	systemParametersInfo := user32.NewProc("SystemParametersInfoW")

	type rect struct {
		Left, Top, Right, Bottom int32
	}
	var workArea rect
	const spiGetWorkArea = 0x0030
	systemParametersInfo.Call(spiGetWorkArea, 0, uintptr(unsafe.Pointer(&workArea)), 0)

	w := int(workArea.Right - workArea.Left)
	h := int(workArea.Bottom - workArea.Top)
	if w <= 0 || h <= 0 {
		getSystemMetrics := user32.NewProc("GetSystemMetrics")
		sw, _, _ := getSystemMetrics.Call(0) // SM_CXSCREEN
		sh, _, _ := getSystemMetrics.Call(1)  // SM_CYSCREEN
		w = int(sw)
		h = int(sh)
	}
	if w <= 0 {
		w = 1920
	}
	if h <= 0 {
		h = 1080
	}
	return w, h
}

// screenContentScale 不依赖 GLFW 窗口，可在 Show 之前安全调用。
func screenContentScale() float32 {
	user32 := syscall.NewLazyDLL("user32.dll")
	dpi, _, _ := user32.NewProc("GetDpiForSystem").Call()
	if dpi <= 0 {
		return 1
	}
	return float32(dpi) / 96
}
