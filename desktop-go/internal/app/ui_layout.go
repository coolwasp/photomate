package app

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/layout"
	"fyne.io/fyne/v2/widget"

	"github.com/photomate/desktop-go/internal/i18n"
)

func centeredLabel(text string, bold bool) *widget.Label {
	l := widget.NewLabel(text)
	l.Alignment = fyne.TextAlignCenter
	if bold {
		l.TextStyle = fyne.TextStyle{Bold: true}
	}
	return l
}

func centeredBlock(obj fyne.CanvasObject) fyne.CanvasObject {
	return container.NewBorder(nil, nil, nil, nil, obj)
}

func hintLabel(text string, compact bool) *widget.Label {
	l := widget.NewLabel(text)
	if compact {
		l.Truncation = fyne.TextTruncateEllipsis
	} else {
		l.Wrapping = fyne.TextWrapWord
	}
	return l
}

func sectionCard(title string, body fyne.CanvasObject, compact bool) *widget.Card {
	if compact {
		return widget.NewCard(title, "", body)
	}
	return widget.NewCard(title, "", container.NewPadded(body))
}

func styledButtons(buttons ...*widget.Button) {
	for _, b := range buttons {
		b.Importance = widget.MediumImportance
	}
}

// 传输区：按钮自然宽度，靠右排列
func buttonRowRight(buttons ...*widget.Button) fyne.CanvasObject {
	if len(buttons) == 0 {
		return container.NewHBox()
	}
	styledButtons(buttons...)
	return container.NewBorder(nil, nil, nil, container.NewHBox(objectsFromButtons(buttons)...), nil)
}

func objectsFromButtons(buttons []*widget.Button) []fyne.CanvasObject {
	out := make([]fyne.CanvasObject, len(buttons))
	for i, b := range buttons {
		out[i] = b
	}
	return out
}

// 底部：按钮与语言选择同一行居中，宽度随文字
func footerActionRow(installBtn, logBtn, aboutBtn *widget.Button, langSelect *widget.Select, refs *uiRefs) fyne.CanvasObject {
	installBtn.Importance = widget.HighImportance
	logBtn.Importance = widget.MediumImportance
	aboutBtn.Importance = widget.MediumImportance
	refs.langLabel = widget.NewLabel(i18n.T("label.language"))
	return container.NewCenter(container.NewHBox(
		installBtn, logBtn, aboutBtn, refs.langLabel, langSelect,
	))
}

func buildHeader(refs *uiRefs) fyne.CanvasObject {
	bg := canvas.NewImageFromResource(bannerBackgroundResource())
	bg.FillMode = canvas.ImageFillStretch
	refs.headerBannerBg = bg

	img := canvas.NewImageFromResource(bannerResource())
	img.FillMode = canvas.ImageFillContain
	refs.headerBanner = img

	box := container.New(&bannerLayout{
		fgSize: bannerForegroundFixedSize(),
	}, bg, img)
	refs.headerBox = box
	return box
}

// buildTransferBody 传输区内容（位于横幅下方）
func buildTransferBody(
	status, network, adb, hint *widget.Label,
	progressPanel *fyne.Container,
	actions fyne.CanvasObject,
) fyne.CanvasObject {
	statusSection := container.NewVBox(status, network)
	return container.NewVBox(
		statusSection,
		progressPanel,
		adb,
		hint,
		actions,
	)
}

func buildMainBody(separator fyne.CanvasObject, transferCard, archiveCard fyne.CanvasObject) fyne.CanvasObject {
	content := container.NewVBox(
		separator,
		transferCard,
		archiveCard,
	)
	// 最大化时中间区域变高，内容靠上、底部留白，避免被其它层遮挡或挤到可视区外
	return container.NewBorder(nil, layout.NewSpacer(), nil, nil, content)
}

func buildFooter(installBtn, logBtn, aboutBtn *widget.Button, langSelect *widget.Select, refs *uiRefs, compact bool) fyne.CanvasObject {
	actions := footerActionRow(installBtn, logBtn, aboutBtn, langSelect, refs)

	refs.footerCopyright = centeredLabel(i18n.T("footer.copyright"), false)
	refs.footerContact = centeredLabel(i18n.T("footer.contact"), false)
	refs.footerTagline = centeredLabel(i18n.T("footer.tagline"), false)

	items := []fyne.CanvasObject{
		widget.NewSeparator(),
		actions,
		refs.footerCopyright,
		refs.footerContact,
	}
	if !compact {
		items = append(items, refs.footerTagline)
	} else {
		refs.footerTagline.Hide()
	}
	return container.NewVBox(items...)
}

func archiveSection(
	title string,
	pathLabel, metaLabel *widget.Label,
	actions fyne.CanvasObject,
	retransferCheck *widget.Check,
	retransferHint *widget.Label,
	compact bool,
) *widget.Card {
	pathLabel.Wrapping = fyne.TextWrapOff

	info := container.NewVBox(pathLabel, metaLabel)
	if retransferCheck != nil {
		info.Add(retransferCheck)
	}
	if retransferHint != nil {
		info.Add(retransferHint)
	}
	body := container.NewBorder(nil, nil, nil, actions, info)
	return sectionCard(title, body, compact)
}

