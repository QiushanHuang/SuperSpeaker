import AppKit
import SwiftUI

@MainActor
private final class TestRouter: DeskRouting {
    var devices = Household.complete([
        Speaker(id: "mac", name: "MacBook Pro Speakers", kind: .mac, available: true, volume: 22,
                transport: "内置扬声器", room: .mac),
        Speaker(id: "sony", name: "随身蓝牙音箱", kind: .bluetooth, available: true, volume: 21,
                transport: "蓝牙", room: .portable, sync: .init(value: -40, minimum: -2000, maximum: 20000)),
        Speaker(id: "sound", name: "客厅音箱", kind: .airplay, available: true, volume: 18,
                transport: "AirPlay 2", room: .sound, sync: .init(value: -40, minimum: -2000, maximum: 5000)),
        Speaker(id: "express", name: "书房 AirPort Express", kind: .airplay, available: true, volume: 10,
                transport: "AirPlay", room: .airport, sync: .init(value: -60, minimum: -2000, maximum: 5000)),
        Speaker(id: "tv", name: "客厅电视", kind: .television, available: false,
                phase: .offline, volume: 15, volumeAdjustable: false, transport: "DLNA",
                detail: "唤醒电视并确认已连接家庭局域网", room: .television,
                sync: .init(value: 4000, minimum: 0, maximum: 20000))
    ])
    var source = "system"
    var selected = [Room.mac.id, Room.television.id]
    var running = false
    var deferred: [(String?) -> Void] = []
    var calls = 0
    func icon(for id: String) -> NSImage? { nil }

    func snapshot() -> PanelSnapshot {
        let ready = devices.filter { selected.contains($0.id) && $0.available }.count
        let rows = devices.map { device in
            var device = device
            if device.available && running && selected.contains(device.id) { device.phase = .active }
            return device
        }
        let sources = [PanelSource(id: "system", name: "Mac 全部声音"), PanelSource(id: "phone", name: "iPhone 隔空播放"),
                       PanelSource(id: "music", name: "网易云音乐")]
        let summary = ready == selected.count ? "\(ready) 路已接通" : "\(ready) 路已接通 · \(selected.count - ready) 路离线"
        return PanelSnapshot(sourceID: source, sources: sources, speakers: rows, target: selected,
                             session: running ? (ready == selected.count ? .playing : .partial) : .idle,
                             summary: running ? summary : "待投放",
                             hint: "", issues: [], diagnostics: [], canStop: running, needsNetwork: false,
                             inputSignal: running)
    }
    func refresh() {}
    func enableDiscovery() {}
    func apply(ids: [String], sourceID: String) -> String? {
        calls += 1
        running = true
        selected = ids
        source = sourceID
        return nil
    }
    func stop() { running = false }
    func setDragging(_ speaker: Speaker, active: Bool) {}
    func setVolume(_ device: Speaker, percent: Int, done: @escaping (String?) -> Void) {
        if device.id == Room.television.id { deferred.append(done); return }
        devices[devices.firstIndex { $0.id == device.id }!].volume = percent
        done(nil)
    }
    func setDelay(_ id: String, milliseconds: Int) -> String? {
        let i = devices.firstIndex { $0.id == id }!
        let limits = devices[i].sync!
        devices[i].sync = .init(value: milliseconds, minimum: limits.minimum, maximum: limits.maximum)
        return nil
    }
    func repairDevice(_ id: String) -> String? { nil }
}

@main
@MainActor
struct NativePanelChecks {
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let router = TestRouter()
        let suite = "io.github.qiushanhuang.test.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = SpeakerDesk(router, defaults: defaults)
        desk.draft.toggle(Room.sound.id)
        desk.draft.source = "music"
        desk.rescan()
        precondition(desk.draft.source == "music" && desk.draft.selected.contains(Room.sound.id))
        precondition(desk.saveGroup(named: "   ") != nil)
        precondition(desk.saveGroup(named: "客厅") == nil)
        precondition(desk.saveGroup(named: "客厅 ") != nil)
        let saved = SpeakerDesk(router, defaults: defaults)
        precondition(saved.groups == desk.groups && saved.groups[0].devices.count == 3)
        desk.forget(desk.groups[0])
        precondition(desk.groups.isEmpty)
        desk.undoEdits()
        precondition(!desk.hasEdits)
        desk.draft.toggle(Room.sound.id)
        desk.draft.source = "music"
        desk.apply()
        precondition(router.selected.count == 3 && router.calls == 1 && router.source == "music")
        desk.apply()
        precondition(router.calls == 1)
        desk.toggleMute(desk.state.speakers[2])
        precondition(desk.state.speakers[2].volume == 0)
        desk.toggleMute(desk.state.speakers[2])
        precondition(desk.state.speakers[2].volume == 18)
        precondition(desk.delay(desk.state.speakers[2], value: -80) == nil)
        precondition(desk.state.speakers[2].sync?.value == -80)
        router.devices[4].availableForTest()
        desk.update(router.snapshot())
        desk.volume(desk.state.speakers[4], 19)
        precondition(desk.saving[Room.television.id] == 19)
        desk.stop()
        precondition(!desk.state.canStop && desk.saving.isEmpty)
        desk.apply()
        desk.volume(desk.state.speakers[4], 21)
        router.deferred.removeFirst()("上一轮的错误")
        precondition(desk.saving[Room.television.id] == 21 && desk.feedback != "上一轮的错误")
        router.deferred.removeFirst()("电视没有确认该音量")
        precondition(desk.saving.isEmpty && desk.problem)
        print("Native panel: staging, undo, saved groups, apply, muted level restore, signed delay, stale volume receipts passed")
        if CommandLine.arguments.count > 1 {
            let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            let preview = TestRouter()
            let offlineTV = preview.devices[4]
            preview.devices[4].availableForTest()
            for (index, volume) in [36, 52, 28, 45, 20].enumerated() {
                preview.devices[index].volume = volume
            }
            preview.devices[0].outputSignal = true
            preview.devices[1].outputSignal = true
            let model = SpeakerDesk(preview, defaults: defaults)
            model.draft.source = "music"
            model.select(Set(Room.allCases.map(\.id)))
            model.apply()
            let view = NSHostingView(rootView: SpeakerDeskView(desk: model))
            view.sizingOptions = []
            let window = NSWindow(contentRect: NSRect(x: -4500, y: 100, width: 746, height: 560),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.contentView = view
            window.isReleasedWhenClosed = false
            window.orderBack(nil)
            func take(_ filename: String) async throws {
                try await Task.sleep(for: .milliseconds(350))
                view.layoutSubtreeIfNeeded()
                let pixels = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: pixels)
                try pixels.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
            }
            try await take("mix.png")
            model.syncMode = true
            try await take("sync.png")
            window.setContentSize(NSSize(width: 540, height: 570))
            window.appearance = NSAppearance(named: .darkAqua)
            try await take("compact-sync.png")
            model.syncMode = false
            preview.devices[4] = offlineTV
            preview.devices[1].systemMuted = true
            model.update(preview.snapshot())
            model.draft.toggle(Room.portable.id)
            try await take("compact.png")
            if CommandLine.arguments.contains("--measure") {
                model.undoEdits()
                window.setContentSize(NSSize(width: 746, height: 566))
                window.appearance = NSAppearance(named: .aqua)
                try await Task.sleep(for: .milliseconds(350))
                var elapsed = [Double]()
                var cpu = [Double]()
                var layout = [Double]()
                for index in 0..<110 {
                    let start = ProcessInfo.processInfo.systemUptime
                    let work = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    model.draft.toggle(Room.portable.id)
                    view.layoutSubtreeIfNeeded()
                    let layoutTime = ProcessInfo.processInfo.systemUptime - start
                    view.displayIfNeeded()
                    let interval = ProcessInfo.processInfo.systemUptime - start
                    if index >= 10 {
                        cpu.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - work) / 1e6)
                        layout.append(layoutTime * 1000)
                        elapsed.append(interval * 1000)
                    }
                    try await Task.sleep(for: .milliseconds(16))
                }
                elapsed.sort()
                cpu.sort()
                layout.sort()
                print(String(format: "Selection + layout, 100 operations: median %.3f ms, p95 %.3f ms, max %.3f ms",
                             elapsed[49], elapsed[94], elapsed[99]))
                print(String(format: "Main CPU median %.3f p95 %.3f ms, layout median %.3f p95 %.3f ms",
                             cpu[49], cpu[94], layout[49], layout[94]))
            }
            window.close()
        }
    }
}

private extension Speaker {
    mutating func availableForTest() {
        self = Speaker(id: Room.television.id, name: name, kind: .television, available: true,
                       phase: .active, volume: 15, transport: "DLNA", room: .television, sync: sync)
    }
}
