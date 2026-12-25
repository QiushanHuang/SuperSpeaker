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
            window.title = "超级音箱"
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
        let menu = NSMenu(title: "超级音箱")
        menu.addItem(withTitle: "关于超级音箱", action: #selector(about), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "刷新设备", action: #selector(refresh), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "停止投放", action: #selector(stop), keyEquivalent: ".").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "隐藏超级音箱", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: "退出超级音箱", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        app.submenu = menu
        bar.addItem(app)
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
                                       ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        bar.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        let windows = NSMenu(title: "窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭窗口并停止投放", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        bar.addItem(withTitle: "窗口", action: nil, keyEquivalent: "").submenu = windows
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }

    @objc private func refresh() { desk.rescan() }
    @objc private func stop() {
        desk.update(service.snapshot())
        desk.stop()
    }

    @objc private func about() {
        let credits = NSAttributedString(string: """
        使用 AudioSync v0.9.4（GPL-3.0 或更高版本）作为音频引擎。
        电视音频使用 FFmpeg 8.0.3（LGPL-2.1 或更高版本）。
        许可和对应源码随应用包提供。
        """)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}
