package app

import (
	"bytes"
	"image"
	"image/png"
)

func encodePNG(buf *bytes.Buffer, img image.Image) error {
	return png.Encode(buf, img)
}
