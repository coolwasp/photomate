//go:build windows

package app

import (
	"os"
	"path/filepath"
	"syscall"
	"unsafe"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/driver"
)

const (
	iconBig   = 1 // ICON_BIG
	iconSmall = 0 // ICON_SMALL
	wmSetIcon = 0x0080
)

// applyNativeWindowIcon 通过 Win32 WM_SETICON 强制任务栏使用应用图标。
func (a *Application) applyNativeWindowIcon() {
	if a.window == nil || len(appIconICO) == 0 {
		return
	}
	dir, err := os.MkdirTemp("", "photomate-icon-*")
	if err != nil {
		return
	}
	icoPath := filepath.Join(dir, "app_icon.ico")
	if err := os.WriteFile(icoPath, appIconICO, 0o644); err != nil {
		_ = os.RemoveAll(dir)
		return
	}

	fyne.Do(func() {
		native, ok := a.window.(driver.NativeWindow)
		if !ok {
			_ = os.RemoveAll(dir)
			return
		}
		native.RunNative(func(ctx any) {
			defer func() { _ = os.RemoveAll(dir) }()
			winCtx, ok := ctx.(driver.WindowsWindowContext)
			if !ok || winCtx.HWND == 0 {
				return
			}
			pathPtr, err := syscall.UTF16PtrFromString(icoPath)
			if err != nil {
				return
			}
			user32 := syscall.NewLazyDLL("user32.dll")
			loadImage := user32.NewProc("LoadImageW")
			sendMessage := user32.NewProc("SendMessageW")
			destroyIcon := user32.NewProc("DestroyIcon")

			// IMAGE_ICON=1, LR_LOADFROMFILE=0x10, LR_DEFAULTSIZE=0x40
			const flags = 0x00000010 | 0x00000040
			hBig, _, _ := loadImage.Call(0, uintptr(unsafe.Pointer(pathPtr)), 1, 0, 0, flags)
			hSmall, _, _ := loadImage.Call(0, uintptr(unsafe.Pointer(pathPtr)), 1, 16, 16, 0x00000010)
			if hBig != 0 {
				sendMessage.Call(winCtx.HWND, wmSetIcon, iconBig, hBig)
			}
			if hSmall != 0 {
				sendMessage.Call(winCtx.HWND, wmSetIcon, iconSmall, hSmall)
			}
			// 交由系统持有图标句柄；窗口销毁时回收。
			_ = destroyIcon
		})
	})
}
