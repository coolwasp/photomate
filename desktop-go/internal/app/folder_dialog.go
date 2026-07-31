package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/storage"
)

const (
	folderPickerPrefWidth  float32 = 880
	folderPickerPrefHeight float32 = 560
	folderPickerMinWidth   float32 = 680
	folderPickerMinHeight  float32 = 440
)

func folderPickerSize(parent fyne.Window) fyne.Size {
	size := fyne.NewSize(folderPickerPrefWidth, folderPickerPrefHeight)
	if parent == nil {
		return size
	}
	canvas := parent.Canvas().Size()
	if canvas.Width <= 0 || canvas.Height <= 0 {
		return size
	}
	size.Width = fyne.Min(folderPickerPrefWidth, canvas.Width*0.92)
	size.Height = fyne.Min(folderPickerPrefHeight, canvas.Height*0.82)
	size.Width = fyne.Max(size.Width, folderPickerMinWidth)
	size.Height = fyne.Max(size.Height, folderPickerMinHeight)
	return size
}

func (a *Application) showFolderPicker(callback func(fyne.ListableURI, error)) {
	d := dialog.NewFolderOpen(callback, a.window)
	if a.cfg != nil && a.cfg.ArchivePath != "" {
		if lister, err := storage.ListerForURI(storage.NewFileURI(a.cfg.ArchivePath)); err == nil {
			d.SetLocation(lister)
		}
	}
	d.Resize(folderPickerSize(a.window))
	d.Show()
}
