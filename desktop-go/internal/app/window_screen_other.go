//go:build !windows

package app

func primaryScreenPixels() (width, height int) {
	return 1920, 1080
}

func screenContentScale() float32 {
	return 1
}
