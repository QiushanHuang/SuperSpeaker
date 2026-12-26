import AppKit
import Combine

/// The engine and the standalone view checks use the same control surface.
@MainActor
protocol DeskRouting: AnyObject {
    func icon(for id: String) -> NSImage?
    func snapshot() -> PanelSnapshot
    func refresh()
    func enableDiscovery()
    func apply(ids: [String], sourceID: String) -> String?
    func stop()
    func setVolume(_ device: Speaker, percent: Int, done: @escaping (String?) -> Void)
    func setDragging(_ speaker: Speaker, active: Bool)
    func setDelay(_ id: String, milliseconds: Int) -> String?
    func repairDevice(_ id: String) -> String?
}

struct DeskGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    let name: String
    let devices: [String]
}

@MainActor
final class SpeakerDesk: ObservableObject {
    @Published private(set) var state: PanelSnapshot
    @Published var draft: RouteDraft
    @Published private(set) var language: DeskLanguage
    var onLanguageChange: (() -> Void)?
    @Published var syncMode = false
    @Published var showOther = false
    @Published var showHelp = false
    @Published private(set) var saving = [String: Int]()
    @Published private(set) var feedback: String?
    @Published private(set) var problem = false
    @Published private(set) var refreshing = false
    @Published private(set) var groups: [DeskGroup]
    private var lastVolumes: [String: Int] = [:]
    private var pending: [String: UUID] = [:]
    private var feedbackTask: Task<Void, Never>?
    private let service: DeskRouting
    private let defaults: UserDefaults
    private let groupsKey = "superspeaker-saved-groups"
    var onAction: (() -> Void)?

    init(_ service: DeskRouting, defaults: UserDefaults = .standard) {
        self.service = service
        self.defaults = defaults
        let initialLanguage = DeskLanguage.load(from: defaults)
        language = initialLanguage
        initialLanguage.makeCurrent()
        let snapshot = service.snapshot()
        state = snapshot
        draft = RouteDraft(snapshot)
        groups = defaults.data(forKey: groupsKey).flatMap {
            try? JSONDecoder().decode([DeskGroup].self, from: $0)
        } ?? []
        showOther = snapshot.speakers.contains { $0.room == nil && snapshot.target.contains($0.id) }
    }

    func setLanguage(_ choice: DeskLanguage) {
        guard choice != language || choice.resolved() != DeskLanguage.active else { return }
        choice.activate(in: defaults)
        language = choice
        clearFeedback()
        // Keep the same desk, drafts and callbacks while rebuilding localized status text.
        update(service.snapshot())
        onLanguageChange?()
    }

    var hasEdits: Bool { draft.changed(from: state) }
    func icon(for id: String) -> NSImage? { service.icon(for: id) }
    var sourceName: String {
        state.sources.first { $0.id == draft.source }?.name ?? L("应用已退出", "App closed")
    }

    var selectionSummary: String {
        if !state.sources.contains(where: { $0.id == draft.source && $0.available }) {
            return L("音源已退出，请重新选择", "Source closed. Choose another app.")
        }
        let online = draft.online(in: state)
        let count = draft.selected.count
        if count == 0 { return L("请选择播放设备", "Select an output") }
        if online == 0 { return L("选中的设备均已离线", "All selected outputs are offline") }
        if hasEdits {
            let live = Set(state.target)
            let added = draft.selected.subtracting(live).count
            let removed = live.subtracting(draft.selected).count
            var changes = [String]()
            if draft.source != state.sourceID { changes.append(L("切换音源", "Switch source")) }
            if added > 0 { changes.append(L("加入 \(added) 台", "Add \(added)")) }
            if removed > 0 { changes.append(L("移除 \(removed) 台", "Remove \(removed)")) }
            return L("待应用 · ", "Pending · ") + changes.joined(separator: L("、", ", "))
        }
        if state.canStop { return state.summary }
        return online == count ? L("已选 \(count) 台", "\(count) selected") : L("已选 \(count) 台 · \(count - online) 台离线", "\(count) selected · \(count - online) offline")
    }

    var applyTitle: String {
        if !state.canStop { return L("开始投放", "Start Streaming") }
        if hasEdits { return L("应用更改", "Apply Changes") }
        if state.session == .interrupted || state.speakers.contains(where: {
            state.target.contains($0.id) && $0.phase == .interrupted
        }) { return L("重试投放", "Retry") }
        return state.session == .starting ? L("正在连接", "Connecting") : L("应用更改", "Apply Changes")
    }

    func update(_ snapshot: PanelSnapshot) {
        guard snapshot != state else { return }
        var revised = draft
        revised.reconcile(previous: state, current: snapshot)
        if revised != draft { draft = revised }
        if state.session != .idle && snapshot.session == .idle { cancelPending() }
        for id in Array(pending.keys) where !snapshot.speakers.contains(where: { $0.id == id && $0.available }) {
            pending[id] = nil
            saving[id] = nil
        }
        state = snapshot
    }

    func select(_ ids: Set<String>) {
        guard ids.isSubset(of: Set(state.speakers.map(\.id))) else {
            notify(L("组合中有设备已断开，请连接后重试。", "A device in this group is missing. Reconnect it and try again."), error: true)
            return
        }
        draft.selected = ids
        showOther = state.speakers.contains { $0.room == nil && ids.contains($0.id) }
        clearFeedback()
    }

    func undoEdits() {
        draft = RouteDraft(state)
        clearFeedback()
    }

    func apply() {
        guard draft.canApply(to: state) else { return }
        let desired = draft
        clearFeedback()
        let error = service.apply(ids: desired.selected.sorted(), sourceID: desired.source)
        update(service.snapshot())
        if let error {
            draft = desired
            notify(error, error: true)
        } else {
            draft = RouteDraft(state)
        }
        onAction?()
    }

    func stop() {
        guard state.canStop else { return }
        cancelPending()
        service.stop()
        update(service.snapshot())
        notify(L("已停止投放", "Streaming stopped"))
        onAction?()
    }

    func rescan(allowNetwork: Bool = false) {
        guard !refreshing else { return }
        refreshing = true
        if allowNetwork { service.enableDiscovery() } else { service.refresh() }
        update(service.snapshot())
        onAction?()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard let self else { return }
            self.refreshing = false
            self.update(self.service.snapshot())
        }
    }

    func drag(_ speaker: Speaker, active: Bool) {
        service.setDragging(speaker, active: active)
        if !active && speaker.room != .television { update(service.snapshot()) }
    }

    func volume(_ speaker: Speaker, _ percent: Int, preview: Bool = false) {
        guard (0...100).contains(percent), saving[speaker.id] == nil else { return }
        if let old = speaker.volume, old > 0 { lastVolumes[speaker.id] = old }
        let token = UUID()
        let id = speaker.id
        pending[id] = token
        if speaker.room == .television { saving[id] = percent }
        service.setVolume(speaker, percent: percent) { [weak self] error in
            guard let self, self.pending[id] == token else { return }
            self.pending[id] = nil
            if self.saving[id] != nil { self.saving[id] = nil }
            if !preview || error != nil { self.update(self.service.snapshot()) }
            if let error { self.notify(error, error: true) }
        }
    }

    func toggleMute(_ speaker: Speaker) {
        guard let volume = speaker.volume, speaker.volumeAdjustable else { return }
        self.volume(speaker, volume > 0 ? 0 : lastVolumes[speaker.id] ?? 10)
    }

    func repair(_ id: String) {
        let error = service.repairDevice(id)
        update(service.snapshot())
        if let error { notify(error, error: true) }
        else { notify(L("已请求更新设备音量", "Requested a device volume update")) }
    }

    func delay(_ speaker: Speaker, value: Int) -> String? {
        let error = service.setDelay(speaker.id, milliseconds: value)
        update(service.snapshot())
        guard error == nil else { return error }
        let name = speaker.room == .television ? L("其他设备等电视", "Wait for TV") : speaker.name
        notify(L("\(name) 已设为 \(value) ms", "\(name) set to \(value) ms"))
        return nil
    }

    func saveGroup(named rawName: String) -> String? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...30).contains(name.count) else { return L("请输入 1 至 30 个字符的名称", "Use a name with 1 to 30 characters.") }
        guard !draft.selected.isEmpty else { return L("请先选择设备", "Select a device first.") }
        guard !groups.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
            return L("该名称已使用，请换一个名称", "This name is already in use.")
        }
        return storeGroups(groups + [DeskGroup(name: name, devices: draft.selected.sorted())])
    }

    func forget(_ group: DeskGroup) {
        if let error = storeGroups(groups.filter { $0.id != group.id }) { notify(error, error: true) }
    }

    private func storeGroups(_ value: [DeskGroup]) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return L("无法保存组合", "Could not save the group.") }
        defaults.set(data, forKey: groupsKey)
        groups = value
        return nil
    }

    private func cancelPending() {
        pending.removeAll()
        saving.removeAll()
    }

    func clearFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        if feedback != nil { feedback = nil }
    }

    private func notify(_ text: String, error: Bool = false) {
        clearFeedback()
        problem = error
        feedback = text
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(error ? 6 : 2.5)) } catch { return }
            self?.feedback = nil
        }
    }
}
