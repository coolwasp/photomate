package app

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/app"
	"fyne.io/fyne/v2/container"
	"fyne.io/fyne/v2/dialog"
	"fyne.io/fyne/v2/widget"

	"github.com/photomate/desktop-go/internal/adb"
	"github.com/photomate/desktop-go/internal/apkserver"
	"github.com/photomate/desktop-go/internal/archive"
	"github.com/photomate/desktop-go/internal/config"
	"github.com/photomate/desktop-go/internal/device"
	"github.com/photomate/desktop-go/internal/discovery"
	"github.com/photomate/desktop-go/internal/firewall"
	"github.com/photomate/desktop-go/internal/i18n"
	"github.com/photomate/desktop-go/internal/logx"
	"github.com/photomate/desktop-go/internal/store"
	"github.com/photomate/desktop-go/internal/syncindex"
	"github.com/photomate/desktop-go/internal/transfer"
	"github.com/photomate/desktop-go/internal/usb"
	proto "github.com/photomate/protocol-go"
)

type Application struct {
	fyneApp fyne.App
	window  fyne.Window
	ctx     context.Context
	cancel  context.CancelFunc

	cfg        *config.Store
	archive    *archive.Service
	index      *syncindex.Service
	chunkStore *store.ChunkStore
	discovery  *discovery.Service
	transfer   *transfer.Coordinator
	usb        *usb.Service
	apk        *apkserver.Service

	statusLabel     *widget.Label
	progressBar     *widget.ProgressBar
	progressLabel   *widget.Label
	fileCountLabel  *widget.Label
	progressPanel   *fyne.Container
	archivePath     *widget.Label
	archiveMeta     *widget.Label
	adbLabel        *widget.Label
	networkSummaryLabel *widget.Label
	langSelect          *widget.Select
	refs                uiRefs
	rootContent         *fyne.Container
	firewallStatus      firewall.Status
	lastAdb         adb.Diagnostics
	connectedByID   map[string]string
	discoveredByID  map[string]string
	isTransferring  bool
	progressMounted bool
	compactUI         bool
	layoutRefreshing  bool // 防止启动布局 Refresh 重入
	centerMinHeight   float32
	traySupported     bool
	// 手机经 USB(127.0.0.1) 探活/握手成功后，在此期限内强制 UI 显示 USB 就绪
	usbPathConfirmedUntil time.Time

	ui uiCache
}

type uiCache struct {
	status         string
	adb            string
	networkSummary string
	firewall       string
	progress    float64
	progressTxt string
	fileCount   string
	archiveMeta string
	snap        progressSnap
}

func Run() {
	if err := i18n.Init(); err != nil {
		panic(err)
	}

	a := app.NewWithID("com.photomate.desktop")
	a.SetIcon(appIconResource())
	w := a.NewWindow("PhotoMate")
	w.SetIcon(appIconResource())

	ctx, cancel := context.WithCancel(context.Background())
	app := &Application{
		fyneApp:        a,
		window:         w,
		ctx:            ctx,
		cancel:         cancel,
		connectedByID:  map[string]string{},
		discoveredByID: map[string]string{},
	}
	if err := app.initServices(); err != nil {
		dialog.ShowError(err, w)
		return
	}
	// 空或 system：跟随系统；否则使用已保存的固定语言
	i18n.ApplyPreference(app.cfg.Language)
	w.SetTitle(windowTitle())
	app.buildUI()
	// 禁止在 EnteredForeground 中 Refresh：从任务栏恢复后最大化易卡死
	go app.eventLoop()
	go app.probeAdbOnce()
	app.setupTray()
	w.SetCloseIntercept(func() {
		if app.traySupported {
			app.hideToTray()
			return
		}
		app.quitApp()
	})
	w.Show()
	app.fitWindowToScreen()
	a.Run()
}

func (a *Application) probeAdbOnce() {
	select {
	case <-a.ctx.Done():
		return
	case <-time.After(time.Second):
	}
	a.updateAdbStatus(adb.ProbeOnce(proto.SignalPort, proto.DataPort))
}

func (a *Application) configDir() string {
	home, _ := os.UserHomeDir()
	dir := filepath.Join(home, ".photomate")
	_ = os.MkdirAll(dir, 0o755)
	return dir
}

func (a *Application) initServices() error {
	cfg, err := config.Load(a.configDir())
	if err != nil {
		return err
	}
	a.cfg = cfg
	a.archive = archive.New(cfg.ArchivePath)
	a.index = syncindex.New(cfg.ArchivePath)
	// 须在启动 Reconcile 前应用策略，避免默认/配置与核对行为不一致
	a.index.SetKeepMissingInIndex(!cfg.ReTransferIfDeleted)
	cs, err := store.Open(cfg.ArchivePath)
	if err != nil {
		return err
	}
	a.chunkStore = cs

	logDir := filepath.Join(a.configDir(), "logs")
	if _, err := logx.Init(logDir); err != nil {
		return err
	}
	logx.InfoKey("INIT", "log.init.startup", map[string]any{
		"logPath": logx.Path(),
		"archive": cfg.ArchivePath,
	})

	// 启动时核对秒传索引（仅当「删除后允许再次接收」开启时会剔除缺失项）
	go func(idx *syncindex.Service) {
		r := idx.Reconcile()
		if r.Removed > 0 {
			logx.InfoKey("INIT", "log.init.index_reconcile", map[string]any{
				"total": r.Total, "kept": r.Kept, "removed": r.Removed, "epoch": r.Epoch,
			})
		} else {
			logx.InfoKey("INIT", "log.init.index_reconcile_ok", map[string]any{
				"total": r.Total, "epoch": r.Epoch,
			})
		}
	}(a.index)

	// 清理历史残留 .parts（已合并完成仍留在磁盘的分片）
	go func(cs *store.ChunkStore) {
		n := cs.CleanupStaleParts()
		if n > 0 {
			logx.InfoKey("INIT", "log.init.parts_cleanup", map[string]any{"removedDirs": n})
		}
	}(cs)

	exePath, _ := os.Executable()
	fwStatus := firewall.EnsurePhotoMateRules(exePath)
	a.firewallStatus = fwStatus
	if fwStatus.OK {
		logx.InfoKey("FIREWALL", "log.firewall.ok", map[string]any{"Count": fwStatus.RulesOK})
	} else {
		logx.WarnKey("FIREWALL", "log.firewall.warn", map[string]any{"Detail": fwStatus.Brief})
	}

	deviceID := device.DeviceID()
	deviceName := device.DeviceName()

	a.usb = usb.New(
		a.updateAdbStatus,
		func(_ string) { logx.InfoKey("USB", "log.usb.connected", nil) },
		func() { logx.InfoKey("USB", "log.usb.disconnected", nil) },
	)

	wifiIP := device.LocalIPv4()
	a.discovery = discovery.New(discovery.Options{
		DeviceID: deviceID,
		Name:     deviceName,
		GetIP: func() string {
			ips := a.usb.BroadcastIPs(wifiIP)
			if len(ips) > 0 {
				return ips[0]
			}
			return wifiIP
		},
		GetBroadcastIPs: func() []string {
			return a.usb.BroadcastIPs(wifiIP)
		},
		GetTransferMode: func() string {
			return a.usb.TransferMode()
		},
	})
	a.discovery.SetMobileCallbacks(a.onMobileDiscovered, a.onMobileLost)
	a.transfer = transfer.NewCoordinator(a.archive, a.index, cs, deviceID, deviceName)
	a.applyRetransferPolicy()

	if err := a.discovery.Start(a.ctx); err != nil {
		return err
	}
	a.discovery.LogStart()
	if err := a.transfer.Start(a.ctx); err != nil {
		return err
	}
	a.usb.Start(a.ctx, proto.SignalPort, proto.DataPort)
	if path := apkserver.ResolveApkPath(); path != "" {
		a.apk = apkserver.Start(proto.ApkHTTPPort, path)
	}
	return nil
}

func (a *Application) shutdown() {
	a.discovery.Stop()
	a.transfer.Stop()
	if a.apk != nil {
		a.apk.Stop()
	}
	if a.chunkStore != nil {
		_ = a.chunkStore.Close()
	}
}

func (a *Application) buildUI() {
	a.compactUI = needsCompactLayout()
	a.statusLabel = widget.NewLabel(i18n.T("status.waiting"))
	a.statusLabel.TextStyle = fyne.TextStyle{Bold: true}
	a.progressBar = widget.NewProgressBar()
	a.progressLabel = widget.NewLabel("")
	a.fileCountLabel = widget.NewLabel("")
	a.progressPanel = container.NewVBox()

	a.archivePath = widget.NewLabel(shortPath(a.cfg.ArchivePath, 52))
	a.archiveMeta = widget.NewLabel(a.formatArchiveMeta())
	a.adbLabel = widget.NewLabel(checkingUSBText())
	a.networkSummaryLabel = widget.NewLabel("")
	a.ui.adb = checkingUSBText()
	a.ui.archiveMeta = a.formatArchiveMeta()

	a.refs.hintTransfer = hintLabel(i18n.T("hint.transfer"), a.compactUI)
	a.refs.networkBtn = widget.NewButton(i18n.T("btn.network"), func() {
		a.showNetworkDialog()
	})
	a.refs.logBtn = widget.NewButton(i18n.T("btn.log"), func() {
		a.showLogDialog()
	})

	transferBody := buildTransferBody(
		a.statusLabel,
		a.networkSummaryLabel,
		a.adbLabel,
		a.refs.hintTransfer,
		a.progressPanel,
		buttonRowRight(a.refs.networkBtn, a.refs.logBtn),
	)
	a.refs.transferCard = sectionCard(i18n.T("section.transfer"), transferBody, a.compactUI)

	a.refs.openBtn = widget.NewButton(i18n.T("btn.open_folder"), func() {
		a.openFolder(a.archive.Root())
	})
	a.refs.changeBtn = widget.NewButton(i18n.T("btn.change_path"), func() {
		a.showFolderPicker(func(uri fyne.ListableURI, err error) {
			if err != nil || uri == nil {
				return
			}
			p := uri.Path()
			a.cfg.SetArchivePath(p)
			if err := a.cfg.Save(); err != nil {
				dialog.ShowError(err, a.window)
				return
			}
			a.archive.SetRoot(a.cfg.ArchivePath)
			a.index.UpdateArchiveRoot(a.cfg.ArchivePath)
			a.archivePath.SetText(shortPath(a.cfg.ArchivePath, 52))
			a.refreshArchiveMeta()
		})
	})
	archiveActions := container.NewVBox(a.refs.openBtn, a.refs.changeBtn)
	a.refs.retransferCheck = widget.NewCheck(i18n.T("setting.retransfer_if_deleted"), func(on bool) {
		a.cfg.ReTransferIfDeleted = on
		go func() { _ = a.cfg.Save() }()
		a.applyRetransferPolicy()
	})
	a.refs.retransferCheck.SetChecked(a.cfg.ReTransferIfDeleted)
	a.refs.retransferHint = hintLabel(i18n.T("setting.retransfer_if_deleted_hint"), a.compactUI)
	a.refs.archiveCard = archiveSection(
		i18n.T("section.archive"),
		a.archivePath,
		a.archiveMeta,
		archiveActions,
		a.refs.retransferCheck,
		a.refs.retransferHint,
		a.compactUI,
	)

	a.refs.installBtn = widget.NewButton(i18n.T("btn.install_app"), func() {
		a.showInstallDialog()
	})
	a.refs.logBtnFooter = widget.NewButton(i18n.T("btn.log"), func() {
		a.showLogDialog()
	})
	a.refs.aboutBtn = widget.NewButton(i18n.T("btn.about"), func() {
		a.showAboutMenuDialog()
	})

	a.langSelect = widget.NewSelect(i18n.Labels(), func(label string) {
		tag := i18n.TagForLabel(label)
		if tag == i18n.PreferenceTag() {
			return
		}
		a.setLanguage(tag)
	})
	a.langSelect.SetSelected(i18n.SelectedLabel())

	a.centerMinHeight = a.refs.transferCard.MinSize().Height +
		a.refs.archiveCard.MinSize().Height +
		widget.NewSeparator().MinSize().Height + 8

	banner := buildHeader(&a.refs)
	mainBody := buildMainBody(
		widget.NewSeparator(),
		a.refs.transferCard,
		a.refs.archiveCard,
	)
	footer := buildFooter(a.refs.installBtn, a.refs.logBtnFooter, a.refs.aboutBtn, a.langSelect, &a.refs, a.compactUI)

	// 横幅固定顶部，传输/备份在横幅下方固定布局（无滚动条）
	body := container.NewPadded(container.NewBorder(
		banner,
		footer,
		nil, nil,
		mainBody,
	))
	a.rootContent = container.New(newCappedHeightLayout(a.cachedMaxContentHeight()), body)
	a.window.SetContent(a.rootContent)
	// 启动时仅做一次布局，运行期勿因尺寸变化 Refresh（最大化会卡死）
	a.refreshWindowLayout()
	a.refreshNetworkSummary()
	a.maybePromptFirewall()
}

func (a *Application) setLanguage(tag string) {
	i18n.ApplyPreference(tag)
	a.cfg.Language = i18n.PreferenceTag()
	go func() { _ = a.cfg.Save() }()
	fyne.Do(a.applyLocale)
}

func (a *Application) applyRetransferPolicy() {
	// 默认不重传删除项：索引保留缺失记录；开启后恢复「缺文件即剔除并可再收」
	keep := !a.cfg.ReTransferIfDeleted
	a.index.SetKeepMissingInIndex(keep)
	if a.transfer != nil {
		a.transfer.SetReTransferIfDeleted(a.cfg.ReTransferIfDeleted)
	}
	if keep {
		return
	}
	go func(idx *syncindex.Service) {
		r := idx.Reconcile()
		if r.Removed > 0 {
			logx.InfoKey("INDEX", "log.init.index_reconcile", map[string]any{
				"total": r.Total, "kept": r.Kept, "removed": r.Removed, "epoch": r.Epoch,
			})
		}
	}(a.index)
}

func (a *Application) maybePromptFirewall() {
	if a.firewallStatus.OK {
		return
	}
	fyne.Do(func() {
		dialog.ShowInformation(
			i18n.T("dialog.firewall.title"),
			i18n.T("dialog.firewall.body"),
			a.window,
		)
	})
}

func shortPath(path string, maxRunes int) string {
	if path == "" {
		return path
	}
	runes := []rune(path)
	if len(runes) <= maxRunes {
		return path
	}
	head := maxRunes / 2
	tail := maxRunes - head - 1
	if tail < 8 {
		tail = 8
		head = maxRunes - tail - 1
	}
	return string(runes[:head]) + "…" + string(runes[len(runes)-tail:])
}

func (a *Application) eventLoop() {
	for {
		select {
		case <-a.ctx.Done():
			return
		case ev, ok := <-a.transfer.Events():
			if !ok {
				return
			}
			a.handleEvent(ev)
		}
	}
}

func (a *Application) handleEvent(ev transfer.UIEvent) {
	fyne.Do(func() {
		switch ev.Kind {
		case "mobile_discovered":
			name := strings.TrimSpace(ev.ConnectedDevice)
			if name == "" {
				name = defaultPhoneName()
			}
			id := ev.ConnectedDeviceID
			if id == "" {
				id = name
			}
			ip := strings.TrimSpace(ev.RemoteIP)
			if isLoopbackIP(ip) {
				ip = "USB"
				a.confirmUsbPathFromPhone()
			}
			if a.discovery != nil {
				a.discovery.NoteMobile(discovery.MobileDevice{
					DeviceID:   id,
					DeviceName: name,
					Platform:   "android",
					IP:         ip,
					LastSeen:   time.Now(),
				})
			} else {
				a.discoveredByID[id] = name
				a.updateStatus()
			}
		case "device_connected":
			name := strings.TrimSpace(ev.ConnectedDevice)
			if name == "" {
				name = defaultPhoneName()
			}
			id := ev.ConnectedDeviceID
			if id == "" {
				id = name
			}
			if isLoopbackIP(ev.RemoteIP) {
				a.confirmUsbPathFromPhone()
			}
			a.connectedByID[id] = name
			a.updateStatus()
		case "device_disconnected":
			delete(a.connectedByID, ev.DisconnectedID)
			if a.isTransferring {
				a.resetTransferUI()
			}
			a.updateStatus()
		case "transfer_started":
			a.isTransferring = true
			a.mountProgressPanel()
			p := ev.Progress
			val := clampProgress(p.Progress)
			a.ui.snap = progressSnap{phase: "start", filesTotal: p.FilesTotal}
			a.setProgressValue(val)
			a.setLabelText(a.statusLabel, i18n.T("status.receiving"), &a.ui.status)
			a.setLabelText(a.progressLabel,
				formatProgressStart(p.FilesTotal),
				&a.ui.progressTxt)
			a.setLabelText(a.fileCountLabel,
				formatProgressWaiting(p.FilesTotal),
				&a.ui.fileCount)
		case "transfer_progress":
			a.isTransferring = true
			a.mountProgressPanel()
			p := ev.Progress
			val := clampProgress(p.Progress)
			a.ui.snap = progressSnap{
				phase:            "progress",
				filesTotal:       p.FilesTotal,
				filesCompleted:   p.FilesCompleted,
				transferredBytes: p.TransferredBytes,
				totalBytes:       p.TotalBytes,
				currentFile:      p.CurrentFileName,
			}
			progressTxt := formatProgressPercent(
				int(val*100),
				formatSize(p.TransferredBytes), formatSize(p.TotalBytes))
			fileTxt := formatProgressFile(
				p.FilesCompleted, p.FilesTotal, p.CurrentFileName)
			a.setProgressValue(val)
			a.setLabelText(a.progressLabel, progressTxt, &a.ui.progressTxt)
			a.setLabelText(a.fileCountLabel, fileTxt, &a.ui.fileCount)
			a.setLabelText(a.statusLabel, i18n.T("status.receiving"), &a.ui.status)
		case "transfer_complete":
			a.isTransferring = false
			a.mountProgressPanel()
			a.setProgressValue(1)
			s := ev.Summary
			a.ui.snap = progressSnap{
				phase:         "complete",
				completeCount: s.SuccessCount + s.SkipCount,
				completeBytes: s.TotalBytes,
			}
			logx.InfoKey("UI", "log.ui.transfer_complete", map[string]any{
				"files": s.SuccessCount + s.SkipCount,
				"bytes": s.TotalBytes,
			})
			a.setLabelText(a.statusLabel,
				formatTransferComplete(s.SuccessCount+s.SkipCount),
				&a.ui.status)
			a.setLabelText(a.progressLabel, formatSize(s.TotalBytes), &a.ui.progressTxt)
			a.refreshArchiveMeta()
		case "transfer_cancelled":
			a.resetTransferUI()
			a.updateStatus()
		}
	})
}

func (a *Application) setLabelText(l *widget.Label, text string, cached *string) {
	if *cached == text {
		return
	}
	*cached = text
	l.SetText(text)
}

func (a *Application) setProgressValue(v float64) {
	if a.ui.progress == v {
		return
	}
	a.ui.progress = v
	a.progressBar.SetValue(v)
}

func (a *Application) mountProgressPanel() {
	if a.progressMounted {
		return
	}
	a.progressMounted = true
	a.progressPanel.Add(a.progressBar)
	a.progressPanel.Add(a.progressLabel)
	a.progressPanel.Add(a.fileCountLabel)
	a.progressPanel.Refresh()
}

func (a *Application) unmountProgressPanel() {
	if !a.progressMounted {
		return
	}
	a.progressMounted = false
	a.progressPanel.RemoveAll()
	a.progressPanel.Refresh()
}

func (a *Application) resetTransferUI() {
	a.isTransferring = false
	a.ui.snap = progressSnap{}
	a.unmountProgressPanel()
	a.setProgressValue(0)
	a.ui.progressTxt = ""
	a.ui.fileCount = ""
}

func (a *Application) onMobileDiscovered(m discovery.MobileDevice) {
	fyne.Do(func() {
		a.discoveredByID[m.DeviceID] = m.DeviceName
		a.updateStatus()
	})
}

func (a *Application) onMobileLost(deviceID string) {
	fyne.Do(func() {
		delete(a.discoveredByID, deviceID)
		a.updateStatus()
	})
}

func (a *Application) updateStatus() {
	if a.isTransferring {
		return
	}
	var text string
	switch {
	case len(a.connectedByID) == 1:
		for _, name := range a.connectedByID {
			text = i18n.T("status.connected", map[string]any{"Name": name})
		}
	case len(a.connectedByID) > 1:
		text = i18n.T("status.phones_connected", map[string]any{"Count": len(a.connectedByID)})
	case len(a.discoveredByID) == 1:
		for _, name := range a.discoveredByID {
			text = i18n.T("status.online", map[string]any{"Name": name})
		}
	case len(a.discoveredByID) > 1:
		text = i18n.T("status.discovered", map[string]any{"Count": len(a.discoveredByID)})
	default:
		text = i18n.T("status.waiting")
	}
	a.setLabelText(a.statusLabel, text, &a.ui.status)
}

func (a *Application) updateAdbStatus(d adb.Diagnostics) {
	fyne.Do(func() {
		d = a.applyUsbPathConfirm(d)
		a.lastAdb = d
		a.setLabelText(a.adbLabel, formatAdbShort(d), &a.ui.adb)
		a.refreshNetworkSummary()
	})
}

// confirmUsbPathFromPhone 手机已通过 127.0.0.1 探活/握手，说明 USB reverse + 本机端口均可用
func (a *Application) confirmUsbPathFromPhone() {
	a.usbPathConfirmedUntil = time.Now().Add(60 * time.Second)
	d := a.applyUsbPathConfirm(a.lastAdb)
	a.lastAdb = d
	a.setLabelText(a.adbLabel, formatAdbShort(d), &a.ui.adb)
	a.refreshNetworkSummary()
}

func (a *Application) applyUsbPathConfirm(d adb.Diagnostics) adb.Diagnostics {
	if time.Now().After(a.usbPathConfirmedUntil) {
		return d
	}
	// 手机经 127.0.0.1 信令探活成功：USB 通路已可用，UI 与手机「有线已连接」对齐
	d.ReverseActive = true
	d.SignalReady = true
	if d.DeviceCount <= 0 && len(d.Devices) == 0 {
		d.DeviceCount = 1
	}
	d.State = adb.StateReverseReady
	d.Message = "手机已通过 USB 通道连上电脑，adb reverse 可用"
	d.Hint = "手机端显示有线已连接，可开始传输"
	return d
}

func isLoopbackIP(ip string) bool {
	ip = strings.TrimSpace(ip)
	return ip == "127.0.0.1" || ip == "::1" || ip == "localhost" || ip == "USB"
}

func (a *Application) refreshArchiveMeta() {
	text := a.formatArchiveMeta()
	if a.ui.archiveMeta == text {
		return
	}
	a.ui.archiveMeta = text
	a.archiveMeta.SetText(text)
}

func (a *Application) formatArchiveMeta() string {
	st := a.archive.Stats()
	return archiveMetaText(st.TotalFiles, formatSize(st.TotalSize), a.index.Count())
}

func (a *Application) openFolder(path string) {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "windows":
		cmd = exec.Command("explorer", path)
	case "darwin":
		cmd = exec.Command("open", path)
	default:
		cmd = exec.Command("xdg-open", path)
	}
	_ = cmd.Start()
}

func formatSize(n int64) string {
	if n < 1024 {
		return fmt.Sprintf("%d B", n)
	}
	if n < 1024*1024 {
		return fmt.Sprintf("%.1f KB", float64(n)/1024)
	}
	if n < 1024*1024*1024 {
		return fmt.Sprintf("%.1f MB", float64(n)/(1024*1024))
	}
	return fmt.Sprintf("%.2f GB", float64(n)/(1024*1024*1024))
}

func clampProgress(p float64) float64 {
	if p < 0 {
		return 0
	}
	if p > 1 {
		return 1
	}
	return p
}

