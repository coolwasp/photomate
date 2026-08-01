//go:build !windows

package app

// applyNativeWindowIcon 在窗口显示后补设系统任务栏图标（非 Windows 为空操作）。
func (a *Application) applyNativeWindowIcon() {}
