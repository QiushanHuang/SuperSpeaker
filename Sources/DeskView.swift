import SwiftUI

private enum Palette {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.31, green: 0.82, blue: 0.84, alpha: 1)
        }
        return NSColor(srgbRed: 0.025, green: 0.40, blue: 0.45, alpha: 1)
    })
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let border = Color(nsColor: .separatorColor).opacity(0.65)
    static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.085, green: 0.103, blue: 0.117, alpha: 1)
        }
        return NSColor(srgbRed: 0.943, green: 0.954, blue: 0.961, alpha: 1)
    })
}

private extension Speaker {
    var symbol: String {
        switch room {
        case .mac: "laptopcomputer"
        case .portable: "hifispeaker"
        case .sound: "hifispeaker.2"
        case .airport: "airport.express"
        case .television: "tv"
        case nil: kind == .airplay ? "airplayaudio" : kind == .bluetooth ? "hifispeaker" : "display"
        }
    }

    var primary: Bool { room != nil || kind == .bluetooth || kind == .airplay }

    var displayName: String {
        if room == .mac && name == "MacBook Pro Speakers" { return "MacBook Pro 扬声器" }
        return name
    }

    var stateText: String {
        if phase == .offline { return "离线" }
        if phase == .interrupted { return "需重试" }
        if phase == .connecting { return "连接中" }
        if systemMuted { return "系统静音" }
        if lowSystemVolume == 0 { return "系统音量为零" }
        if volume == 0 { return "音量为零" }
        if phase == .active {
            if outputSignal == true { return "有输出信号" }
            if outputSignal == false { return "暂未检测到信号" }
            return "已接通"
        }
        return "在线"
    }

    var adjustmentName: String { room == .television ? "其他设备等电视" : displayName + "同步偏移" }
}

struct SpeakerDeskView: View {
    @ObservedObject var desk: SpeakerDesk
    @State private var naming = false
    @State private var removing: DeskGroup?
    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 650
            VStack(spacing: 0) {
                deskHeader(compact)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if desk.state.needsNetwork || !desk.state.hint.isEmpty {
                            inlineNotice(desk.state.hint, network: desk.state.needsNetwork)
                        }
                        if let error = desk.state.issues.first {
                            inlineNotice(error, network: false)
                        }
                        if desk.draft.source == "phone" {
                            Text("在 iPhone 的隔空播放列表里选择这台 Mac。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        controls(compact)
                        if desk.syncMode {
                            Label("音箱晚响就减小偏移，电视晚响就增大其他设备的等待时间。", systemImage: "clock")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        devices(desk.state.speakers.filter { $0.primary }, compact: compact)
                        let others = desk.state.speakers.filter { !$0.primary }
                        if !others.isEmpty {
                            otherDevices(others, compact: compact)
                        }
                    }
                    .padding(.horizontal, compact ? 14 : 22)
                    .padding(.vertical, 16)
                }
                Divider()
                footer(compact)
            }
            .background(Palette.canvas)
        }
        .tint(Palette.accent)
        .sheet(isPresented: $naming) { SaveGroupView(desk: desk) }
        .alert("移除组合「\(removing?.name ?? "")」？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { group in
            Button("移除", role: .destructive) { desk.forget(group) }
            Button("取消", role: .cancel) {}
        } message: { _ in Text("只移除保存的设备组合，当前投放会继续。") }
    }

    private func deskHeader(_ compact: Bool) -> some View {
        HStack(spacing: 12) {
            SourceMenu(desk: desk)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !compact || desk.state.canStop {
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle().fill(sessionColor).frame(width: 7, height: 7)
                        Text(headerState).font(.callout.weight(.medium))
                    }
                    if desk.state.canStop && desk.draft.source != desk.state.sourceID {
                        let current = desk.state.sources.first { $0.id == desk.state.sourceID }?.name
                        Text(current ?? "音源不可用").font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).frame(maxWidth: compact ? 98 : 180, alignment: .trailing)
                    }
                }
            }
            Divider().frame(height: 26).padding(.horizontal, 2)
            Button { desk.rescan() } label: {
                if desk.refreshing { ProgressView().controlSize(.small).frame(width: 27, height: 30) }
                else { Image(systemName: "arrow.clockwise").frame(width: 27, height: 30) }
            }
            .buttonStyle(.plain).disabled(desk.refreshing)
            .help("刷新设备  ⌘R").accessibilityLabel("刷新设备")
            Button { desk.showHelp.toggle() } label: {
                Image(systemName: "questionmark.circle").frame(width: 27, height: 30)
            }
            .buttonStyle(.plain).help("帮助与诊断").accessibilityLabel("帮助与诊断")
            .popover(isPresented: $desk.showHelp, arrowEdge: .bottom) { DeskHelp(desk: desk) }
        }
        .font(.system(size: 16, weight: .medium))
        .padding(.horizontal, compact ? 15 : 22)
        .padding(.vertical, 13)
        .background(Palette.surface)
    }

    private var sessionColor: Color {
        switch desk.state.session {
        case .interrupted: .red
        case .starting, .partial: .orange
        case .playing: .green
        default: .secondary
        }
    }

    private var headerState: String {
        switch desk.state.session {
        case .idle: "待投放"
        case .starting: "正在启动"
        case .interrupted: "投放中断"
        case .waiting: desk.state.inputSignal ? "连接中" : "等待音频"
        case .playing, .partial: desk.state.inputSignal ? "已收到音频" : "等待音频"
        }
    }

    private func controls(_ compact: Bool) -> some View {
        HStack(spacing: 9) {
            Picker("控制模式", selection: $desk.syncMode) {
                Text("播放设备").tag(false)
                Text("同步调整").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: compact ? 168 : 194)
            .accessibilityLabel("控制模式")
            Spacer(minLength: 0)
            if !desk.syncMode {
                let bluetooth = desk.state.speakers.filter { $0.kind == .bluetooth }
                if let portable = bluetooth.first(where: { $0.room == .portable }) ?? (bluetooth.count == 1 ? bluetooth.first : nil) {
                    quickGroup("本机与蓝牙", ids: [Room.mac.id, portable.id])
                }
                let pinned = Set(desk.state.speakers.filter { $0.room != nil }.map(\.id))
                if pinned.count > 1 { quickGroup("全屋", ids: pinned) }
                Menu {
                    Button("仅本机") { desk.select([Room.mac.id]) }
                    if !desk.groups.isEmpty {
                        Divider()
                        ForEach(desk.groups) { group in
                            Button(group.name) { desk.select(Set(group.devices)) }
                        }
                        Menu("移除已存组合") {
                            ForEach(desk.groups) { group in
                                Button(group.name) { removing = group }
                            }
                        }
                    }
                    Divider()
                    Button("保存当前组合…") { naming = true }
                        .disabled(desk.draft.selected.isEmpty)
                } label: { Label("组合", systemImage: "square.stack") }
                .fixedSize().help("保存或选择设备组合")
            } else {
                Text("单位 · 毫秒").foregroundStyle(.secondary).font(.callout)
            }
        }
        .frame(minHeight: 29)
    }

    private func quickGroup(_ title: String, ids: Set<String>) -> some View {
        let chosen = desk.draft.selected == ids
        return Button { desk.select(ids) } label: {
            Text(title).font(.callout.weight(.medium)).padding(.horizontal, 9).frame(height: 27)
                .foregroundStyle(chosen ? Palette.accent : .primary)
                .background(chosen ? Palette.accent.opacity(0.12) : Palette.surface, in: Capsule())
                .overlay(Capsule().stroke(chosen ? Palette.accent.opacity(0.5) : Palette.border, lineWidth: 0.7))
        }
        .buttonStyle(.plain).fixedSize().accessibilityValue(chosen ? "已选" : "未选")
    }

    private func otherDevices(_ others: [Speaker], compact: Bool) -> some View {
        let selected = others.filter { desk.draft.selected.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 8) {
            Button { desk.showOther.toggle() } label: {
                HStack {
                    Image(systemName: desk.showOther ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.bold)).frame(width: 12)
                    Text("其他设备").fontWeight(.medium)
                    Text(selected > 0 ? "已选 \(selected) / \(others.count)" : "\(others.count)").monospacedDigit()
                }.foregroundStyle(.secondary).padding(.vertical, 4)
            }.buttonStyle(.plain)
            if desk.showOther { devices(others, compact: compact) }
        }
    }

    private func devices(_ items: [Speaker], compact: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.id) { speaker in
                if items.first?.id != speaker.id { Divider().padding(.leading, compact ? 12 : 18) }
                let selected = desk.draft.selected.contains(speaker.id)
                DeskDeviceRow(desk: desk, speaker: speaker, compact: compact, syncMode: desk.syncMode,
                              selected: selected, pending: selected != desk.state.target.contains(speaker.id),
                              hasSession: desk.state.canStop, pendingVolume: desk.saving[speaker.id])
                    .equatable()
            }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Palette.border, lineWidth: 0.65))
    }

    private func inlineNotice(_ message: String, network: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            Text(message).font(.callout).lineLimit(3).help(message)
            Spacer(minLength: 0)
            if network { Button("启用局域网发现") { desk.rescan(allowNetwork: true) } }
            else { Button("查看详情") { desk.showHelp = true } }
        }
    }

    private func footer(_ compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(desk.selectionSummary).font(.system(size: 13, weight: .medium))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let message = desk.feedback {
                    Text(message).font(.caption).lineLimit(2).help(message)
                        .foregroundStyle(desk.problem ? Color.red : Palette.accent)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if desk.hasEdits {
                Button("撤销更改") { desk.undoEdits() }.buttonStyle(.link)
            }
            if desk.state.canStop {
                Button("停止投放") { desk.stop() }.help("停止投放  ⌘.")
            }
            if desk.hasEdits || !desk.state.canStop || desk.draft.canApply(to: desk.state) {
                Button(desk.applyTitle) { desk.apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!desk.draft.canApply(to: desk.state))
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("应用音源和设备组合  ⌘Return")
            }
        }
        .controlSize(.large)
        .padding(.horizontal, compact ? 14 : 22)
        .frame(minHeight: 64)
        .background(Palette.surface)
    }
}

private struct SourceMenu: View {
    @ObservedObject var desk: SpeakerDesk
    @State private var choosing = false

    var body: some View {
        Button { choosing = true } label: {
            HStack(spacing: 12) {
                Image(systemName: desk.draft.source == "phone" ? "iphone.radiowaves.left.and.right" : "waveform")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [Color(red: 0.10, green: 0.46, blue: 0.51),
                                                        Color(red: 0.03, green: 0.27, blue: 0.36)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(desk.draft.source == desk.state.sourceID ? "声音来源" : "待切换音源")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 7) {
                        Text(desk.sourceName).lineLimit(1).font(.system(size: 18, weight: .semibold))
                        Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .popover(isPresented: $choosing, arrowEdge: .bottom) { SourcePickerList(desk: desk) }
        .accessibilityLabel("声音来源").accessibilityValue(desk.sourceName)
    }

}

private struct SourcePickerList: View {
    @ObservedObject var desk: SpeakerDesk
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let apps = desk.state.sources.filter { $0.id != "system" && $0.id != "phone" }
        let matches = apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 6) {
            ForEach(desk.state.sources.filter { $0.id == "system" || $0.id == "phone" }, id: \.id) { source in
                choice(source)
            }
            Divider().padding(.vertical, 4)
            Text("仅投放一个应用").font(.callout.weight(.medium)).foregroundStyle(.secondary)
            TextField("搜索正在运行的应用", text: $query).textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                Text(query.isEmpty ? "打开音乐应用后即可选择" : "未找到匹配的应用")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(matches, id: \.id) { choice($0) }
                    }
                }.frame(height: min(246, CGFloat(matches.count) * 34))
            }
        }.padding(14).frame(width: 288)
    }

    private func choice(_ source: PanelSource) -> some View {
        Button {
            desk.clearFeedback()
            desk.draft.source = source.id
            dismiss()
        } label: {
            HStack(spacing: 9) {
                if let icon = desk.icon(for: source.id) {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                } else {
                    Image(systemName: source.id == "system" ? "waveform" : source.id == "phone" ? "iphone" : "app")
                        .frame(width: 20)
                }
                Text(source.name).lineLimit(1)
                Spacer()
                if source.id == desk.draft.source { Image(systemName: "checkmark").foregroundStyle(Palette.accent) }
            }.frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!source.available)
    }
}

/// Compare only this device's display inputs. A drag, a source change or a
/// status update on another receiver should not rebuild its native controls.
private struct DeskDeviceRow: View, Equatable {
    let desk: SpeakerDesk
    let speaker: Speaker
    let compact: Bool
    let syncMode: Bool
    let selected: Bool
    let pending: Bool
    let hasSession: Bool
    let pendingVolume: Int?
    @State private var edit: String?
    @State private var errorText: String?
    @FocusState private var focusedDelay: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.desk === rhs.desk && lhs.speaker == rhs.speaker && lhs.compact == rhs.compact
            && lhs.syncMode == rhs.syncMode && lhs.selected == rhs.selected && lhs.pending == rhs.pending
            && lhs.hasSession == rhs.hasSession && lhs.pendingVolume == rhs.pendingVolume
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: compact ? 9 : 14) {
                deviceIdentity(speaker, compact: compact)
                if syncMode {
                    delayEditor(speaker, compact: compact)
                } else {
                    SpeakerVolume(desk: desk, device: speaker, pending: pendingVolume)
                        .frame(width: compact ? 192 : 282)
                }
            }.frame(minHeight: compact ? 43 : 49)
            if let error = errorText, syncMode {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            if speaker.systemMuted || speaker.lowSystemVolume != nil {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(hardwareDescription(speaker))
                    Button(speaker.systemMuted ? "解除系统静音" : "设为 30%") { desk.repair(speaker.id) }
                        .controlSize(.small)
                }.font(.callout)
            }
            if !speaker.detail.isEmpty && speaker.phase != .offline && speaker.detail != speaker.stateText {
                Text(speaker.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(.horizontal, compact ? 12 : 17)
        .padding(.vertical, 9)
        .contextMenu {
            Button("只选这台") { desk.select([speaker.id]) }.disabled(!speaker.available)
            if speaker.sync != nil {
                Button("调整同步…") {
                    desk.syncMode = true
                    DispatchQueue.main.async { focusedDelay = true }
                }
            }
        }
    }

    private func hardwareDescription(_ speaker: Speaker) -> String {
        if speaker.systemMuted { return "macOS 已将此输出静音" }
        return "系统设备音量仅 \(speaker.lowSystemVolume ?? 0)%"
    }

    private func deviceIdentity(_ speaker: Speaker, compact: Bool) -> some View {
        let chosen = selected
        let live = speaker.phase == .active
        return Button {
            if !syncMode {
                desk.draft.toggle(speaker.id)
                desk.clearFeedback()
            }
        } label: {
            HStack(spacing: compact ? 9 : 13) {
                if !syncMode {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(chosen ? Palette.accent : Color.secondary.opacity(0.6))
                        .frame(width: 22)
                }
                Image(systemName: speaker.symbol)
                    .font(.system(size: compact ? 17 : 19, weight: .medium))
                    .foregroundStyle(speaker.available && chosen ? Palette.accent : .secondary)
                    .frame(width: compact ? 33 : 39, height: compact ? 33 : 39)
                    .background(speaker.available && chosen ? Palette.accent.opacity(0.09) : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(speaker.displayName)
                        .font(.system(size: compact ? 13 : 14, weight: .semibold))
                        .foregroundStyle(speaker.available ? .primary : .secondary)
                        .lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) {
                        if live {
                            Circle().fill(speaker.systemMuted || speaker.volume == 0 || speaker.lowSystemVolume == 0
                                          ? Color.orange : .green).frame(width: 6, height: 6)
                        }
                        Text(metadata(speaker, pending: pending, chosen: chosen))
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!syncMode)
        .accessibilityLabel(speaker.displayName + "，" + metadata(speaker, pending: pending, chosen: chosen))
        .accessibilityValue(chosen ? "已选" : "未选")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityRemoveTraits(syncMode ? .isButton : [])
        .help(speaker.available ? speaker.displayName : speaker.detail)
    }

    private func metadata(_ speaker: Speaker, pending: Bool, chosen: Bool) -> String {
        var parts = [speaker.transport, speaker.stateText]
        if pending { parts.append(chosen ? "待加入" : "待移除") }
        else if speaker.room == .television && syncMode { parts.append("其他设备等待") }
        else if !speaker.available && chosen && hasSession { parts.append("等待上线") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func delayEditor(_ speaker: Speaker, compact: Bool) -> some View {
        if let sync = speaker.sync {
            let input = Binding(get: { edit ?? String(sync.value) },
                                set: { edit = $0; errorText = nil })
            let amount = speaker.room == .television ? 250 : 20
            let label = speaker.adjustmentName
            HStack(spacing: compact ? 5 : 8) {
                if !compact && speaker.room == .television { Text("等电视").foregroundStyle(.secondary) }
                Button { commit(speaker, value: sync.step(input.wrappedValue, by: -amount)) } label: {
                    Image(systemName: "minus").frame(width: 14, height: 18)
                }.accessibilityLabel("\(label)减少 \(amount) 毫秒")
                TextField("毫秒", text: input)
                    .textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing)
                    .frame(width: compact ? 68 : 80)
                    .focused($focusedDelay)
                    .accessibilityLabel(label + "（毫秒）")
                    .onSubmit { commit(speaker, value: sync.parse(input.wrappedValue)) }
                    .onExitCommand { edit = nil; errorText = nil; focusedDelay = false }
                    .help("已设 \(sync.value) ms，范围 \(sync.minimum) 至 \(sync.maximum) ms")
                Button { commit(speaker, value: sync.step(input.wrappedValue, by: amount)) } label: {
                    Image(systemName: "plus").frame(width: 14, height: 18)
                }.accessibilityLabel("\(label)增加 \(amount) 毫秒")
                Button("应用") { commit(speaker, value: sync.parse(input.wrappedValue)) }
                    .disabled(edit == nil)
                    .accessibilityLabel("应用" + label)
            }
            .fixedSize()
            .disabled(!speaker.available && speaker.room != .television)
        } else {
            Text(speaker.kind == .mac ? "同步参考 · 0 ms" : speaker.available ? "不支持调整" : "上线后可调")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func commit(_ device: Speaker, value: Int?) {
        guard let sync = device.sync else { return }
        guard let value else {
            errorText = "请输入 \(sync.minimum) 至 \(sync.maximum) 之间的整数毫秒值"
            return
        }
        let error = desk.delay(device, value: value)
        errorText = error
        if error == nil { edit = nil }
    }

}

private struct SpeakerVolume: View {
    let desk: SpeakerDesk
    let device: Speaker
    let pending: Int?
    @State private var dragging = false
    @State private var gesture = VolumeGesture()

    var body: some View {
        if !device.available {
            Text(device.detail.isEmpty ? "设备已离线" : device.detail)
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                .lineLimit(2).help(device.detail)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else if !device.volumeAdjustable || device.volume == nil {
            Text(device.room == .television ? "电视开始播放后可调音量" : "设备音量固定")
                .font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            let percent = gesture.previewValue ?? pending ?? device.volume ?? 0
            let muted = percent == 0
            let busy = pending != nil
            HStack(spacing: 8) {
                Button { desk.toggleMute(device) } label: {
                    Image(systemName: muted ? "speaker.slash.fill" : percent < 50 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 15)).frame(width: 25, height: 28)
                        .foregroundStyle(muted ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain).help(muted ? "恢复音量" : "设为静音")
                .accessibilityLabel(device.displayName + (muted ? "恢复音量" : "静音"))
                Slider(value: Binding(get: { Double(gesture.previewValue ?? pending ?? device.volume ?? 0) },
                                      set: { adjust(Int($0.rounded())) }),
                       in: 0...100, onEditingChanged: edit)
                    .accessibilityLabel(device.displayName + "音量")
                    .accessibilityValue("\(percent)%")
                if busy {
                    ProgressView().controlSize(.small).frame(width: 40).accessibilityLabel("等待设备确认")
                } else {
                    Text("\(percent)%").monospacedDigit().font(.callout).frame(width: 40, alignment: .trailing)
                }
            }
            .disabled(busy)
            .onDisappear { if dragging { edit(false) } }
        }
    }

    private func adjust(_ value: Int) {
        if dragging {
            if let send = gesture.preview(value, at: ProcessInfo.processInfo.systemUptime, slow: device.room == .television) {
                desk.volume(device, send, preview: true)
            }
        } else {
            desk.volume(device, value)
        }
    }

    private func edit(_ active: Bool) {
        guard active != dragging else { return }
        dragging = active
        if active {
            desk.drag(device, active: true)
        } else {
            if let final = gesture.finish() { desk.volume(device, final) }
            desk.drag(device, active: false)
        }
    }
}

private struct SaveGroupView: View {
    @ObservedObject var desk: SpeakerDesk
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("保存设备组合").font(.title3.bold())
            Text(desk.state.speakers.filter { desk.draft.selected.contains($0.id) }
                .map(\.displayName).joined(separator: "、")).font(.callout).foregroundStyle(.secondary)
            TextField("组合名称", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 350)
    }

    private func save() {
        error = desk.saveGroup(named: name)
        if error == nil { dismiss() }
    }
}

private struct DeskHelp: View {
    @ObservedObject var desk: SpeakerDesk

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("帮助与诊断").font(.title3.bold())
                if !desk.state.hint.isEmpty { Text(desk.state.hint) }
                ForEach(desk.state.diagnostics.indices, id: \.self) { i in
                    Text(desk.state.diagnostics[i]).textSelection(.enabled)
                }
                ForEach(desk.state.speakers.filter { desk.state.target.contains($0.id) }, id: \.id) { item in
                    HStack {
                        Image(systemName: item.symbol).frame(width: 21)
                        Text(item.displayName).lineLimit(1)
                        Spacer()
                        Text(item.stateText).foregroundStyle(.secondary)
                    }
                }
                Divider()
                helpSection("切换音源与设备", "在顶部选 Mac 全部声音、单个运行中的应用或 iPhone。勾选并应用后生效。离线成员上线时会尝试加入。")
                helpSection("已连接却听不到", "先检查音源是否播放、设备是否静音。输出信号只说明本机已向设备提交音频。蓝牙音箱仍无声时，可断开其他音源后重新连接。")
                helpSection("手动对齐", "先选两台设备，站在距离相近的位置听鼓点。普通音箱晚响就减小偏移，早响就增大。电视晚响时增大其他设备的等待时间。时差持续变化时先检查连接。")
                helpSection("权限", "系统音频和局域网访问由 macOS 管理。可在「隐私与安全性」里核对超级音箱的授权。")
                helpSection("快捷键", "⌘R 刷新设备     ⌘Return 应用分组     ⌘. 停止投放")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }.frame(width: 380, height: 435)
    }

    private func helpSection(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).fontWeight(.semibold)
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
