import AppKit
import SwiftUI

@MainActor
final class SpeakerPanel: NSObject, NSWindowDelegate {
    private let service: RoutingService
    private let desk: SpeakerDesk
    private var window: NSWindow?
    private var clock: Timer?
    private var visible = false
    private var suspended = false

    init(host: AppDelegate) {
        service = RoutingService(host: host)
        desk = SpeakerDesk(service)
        super.init()
        service.observe { [weak self] in self?.engineChanged() }
        desk.onAction = { [weak self] in self?.updateClock() }
        desk.onLanguageChange = { [weak self] in
            self?.window?.title = L("超级音箱", "SuperSpeaker")
            self?.makeMenu()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(localeChanged),
                                               name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(waking), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 746, height: 610),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = L("超级音箱", "SuperSpeaker")
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 520, height: 435)
            window.delegate = self
            let view = NSHostingView(rootView: SpeakerDeskView(desk: desk))
            view.sizingOptions = []
            window.contentView = view
            window.center()
            window.setFrameAutosaveName("SuperSpeakerMain")
            self.window = window
            makeMenu()
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        updateVisibility()
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { updateVisibility() }
    func windowDidMiniaturize(_ notification: Notification) { updateVisibility() }
    func windowDidDeminiaturize(_ notification: Notification) { updateVisibility() }

    func windowWillClose(_ notification: Notification) {
        suspended = true
        clock?.invalidate()
        clock = nil
    }

    @objc private func sleeping() {
        suspended = true
        updateVisibility()
    }

    @objc private func waking() {
        guard suspended else { return }
        suspended = false
        updateVisibility()
    }

    private func updateVisibility() {
        guard let window else { return }
        let next = !suspended && !window.isMiniaturized && window.occlusionState.contains(.visible)
        let resuming = next && !visible
        visible = next
        if resuming { service.serviceClock(visible: true, resuming: true) }
        engineChanged()
    }

    private func engineChanged() {
        if !suspended, let snapshot = service.reconcile(visible: visible) { desk.update(snapshot) }
        updateClock()
    }

    private func updateClock() {
        let interval = suspended ? nil : service.cadence(visible: visible)
        guard interval != clock?.timeInterval else { return }
        clock?.invalidate()
        clock = nil
        guard let interval else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.service.serviceClock(visible: self.visible)
                // Idle discovery reports changes itself. Hidden TV delivery
                // continues without constructing snapshots on each timer tick.
                if self.visible && self.desk.state.canStop { self.engineChanged() }
            }
        }
        timer.tolerance = interval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    private func makeMenu() {
        let bar = NSMenu()
        let app = NSMenuItem()
        let menu = NSMenu(title: L("超级音箱", "SuperSpeaker"))
        menu.addItem(withTitle: L("关于超级音箱", "About SuperSpeaker"), action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let languages = NSMenu(title: L("语言", "Language"))
        for choice in DeskLanguage.allCases {
            let item = languages.addItem(withTitle: choice.title, action: #selector(chooseLanguage(_:)), keyEquivalent: "")
            item.representedObject = choice.rawValue
            item.target = self
            item.state = choice == desk.language ? .on : .off
        }
        menu.addItem(withTitle: languages.title, action: nil, keyEquivalent: "").submenu = languages
        menu.addItem(withTitle: L("刷新设备", "Refresh Devices"), action: #selector(refresh), keyEquivalent: "r").target = self
        menu.addItem(withTitle: L("停止投放", "Stop Streaming"), action: #selector(stop), keyEquivalent: ".").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("隐藏超级音箱", "Hide SuperSpeaker"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: L("退出超级音箱", "Quit SuperSpeaker"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = menu
        bar.addItem(app)
        let edit = NSMenu(title: L("编辑", "Edit"))
        for (title, selector, key) in [(L("撤销", "Undo"), "undo:", "z"), (L("剪切", "Cut"), "cut:", "x"), (L("拷贝", "Copy"), "copy:", "c"),
                                       (L("粘贴", "Paste"), "paste:", "v"), (L("全选", "Select All"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        bar.addItem(withTitle: L("编辑", "Edit"), action: nil, keyEquivalent: "").submenu = edit
        let windows = NSMenu(title: L("窗口", "Window"))
        windows.addItem(withTitle: L("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: L("关闭窗口并停止投放", "Close Window and Stop Streaming"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        bar.addItem(withTitle: L("窗口", "Window"), action: nil, keyEquivalent: "").submenu = windows
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }

    @objc private func localeChanged() {
        if desk.language == .system { desk.setLanguage(.system) }
    }

    @objc private func chooseLanguage(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String, let choice = DeskLanguage(rawValue: key) else { return }
        desk.setLanguage(choice)
    }

    @objc private func refresh() { desk.rescan() }
    @objc private func stop() {
        desk.update(service.snapshot())
        desk.stop()
    }

    @objc private func about() {
        let credits = NSAttributedString(string: L(
            "音频引擎 AudioSync v0.9.4（GPL-3.0 或更高版本）\n电视编码 FFmpeg 8.0.3（LGPL-2.1 或更高版本）\n许可和对应源码随应用包提供。",
            "Audio engine: AudioSync v0.9.4 (GPL-3.0 or later)\nTV encoding: FFmpeg 8.0.3 (LGPL-2.1 or later)\nLicenses and corresponding sources are included in the app bundle."
        ))
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: L("超级音箱", "SuperSpeaker"), .credits: credits])
    }
}
