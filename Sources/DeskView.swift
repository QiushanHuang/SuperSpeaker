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
        if room == .mac && name == "MacBook Pro Speakers" { return L("MacBook Pro 扬声器", "MacBook Pro Speakers") }
        return name
    }

    var stateText: String {
        if phase == .offline { return L("离线", "Offline") }
        if phase == .interrupted { return L("需重试", "Retry needed") }
        if phase == .connecting { return L("连接中", "Connecting") }
        if systemMuted { return L("系统静音", "Muted in macOS") }
        if lowSystemVolume == 0 { return L("系统音量为零", "System volume is zero") }
        if volume == 0 { return L("音量为零", "Volume is zero") }
        if phase == .active {
            if outputSignal == true { return L("有输出信号", "Signal detected") }
            if outputSignal == false { return L("暂未检测到信号", "No recent signal") }
            return L("已接通", "Connected")
        }
        return L("在线", "Online")
    }

    var adjustmentName: String { room == .television ? L("其他设备等电视", "Wait for TV") : displayName + L("同步偏移", " sync offset") }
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
                            Text(L("在 iPhone 的隔空播放列表里选择这台 Mac。", "Choose this Mac in the AirPlay list on your iPhone."))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        controls(compact)
                        if desk.syncMode {
                            Label(L("音箱晚响就减小偏移，电视晚响就增大其他设备的等待时间。", "If a speaker is late, reduce its offset. If the TV is late, increase Wait for TV."), systemImage: "clock")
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
        .environment(\.locale, Locale(identifier: DeskLanguage.active.rawValue))
        .sheet(isPresented: $naming) { SaveGroupView(desk: desk) }
        .alert(L("移除组合「\(removing?.name ?? "")」？", "Remove “\(removing?.name ?? "")”?"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { group in
            Button(L("移除", "Remove"), role: .destructive) { desk.forget(group) }
            Button(L("取消", "Cancel"), role: .cancel) {}
        } message: { _ in Text(L("只移除保存的设备组合，当前投放会继续。", "This removes the saved group. The current session will continue.")) }
    }

    private func deskHeader(_ compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 12) {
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
                        Text(current ?? L("音源不可用", "Source unavailable")).font(.caption).foregroundStyle(.secondary)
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
            .help(L("刷新设备  ⌘R", "Refresh Devices  ⌘R")).accessibilityLabel(L("刷新设备", "Refresh Devices"))
            Menu {
                Picker(L("语言", "Language"), selection: Binding(get: { desk.language }, set: desk.setLanguage)) {
                    ForEach(DeskLanguage.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }.pickerStyle(.inline)
            } label: {
                Image(systemName: "globe").frame(width: 27, height: 30)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L("界面语言", "Interface language")).accessibilityLabel(L("语言", "Language"))
            .accessibilityValue(desk.language.title)
            Button { desk.showHelp.toggle() } label: {
                Image(systemName: "questionmark.circle").frame(width: 27, height: 30)
            }
            .buttonStyle(.plain).help(L("帮助与诊断", "Help & Diagnostics")).accessibilityLabel(L("帮助与诊断", "Help & Diagnostics"))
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
        case .idle: L("待投放", "Ready")
        case .starting: L("正在启动", "Starting")
        case .interrupted: L("投放中断", "Interrupted")
        case .waiting: desk.state.inputSignal ? L("连接中", "Connecting") : L("等待音频", "Waiting for audio")
        case .playing, .partial: desk.state.inputSignal ? L("已收到音频", "Receiving audio") : L("等待音频", "Waiting for audio")
        }
    }

    private func controls(_ compact: Bool) -> some View {
        HStack(spacing: 9) {
            Picker(L("控制模式", "Control mode"), selection: $desk.syncMode) {
                Text(L("播放设备", "Outputs")).tag(false)
                Text(L("同步调整", "Sync")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: compact ? 144 : 194)
            Spacer(minLength: 0)
            if !desk.syncMode {
                let bluetooth = desk.state.speakers.filter { $0.kind == .bluetooth }
                if let portable = bluetooth.first(where: { $0.room == .portable }) ?? (bluetooth.count == 1 ? bluetooth.first : nil) {
                    quickGroup(L("本机与蓝牙", "Mac + Bluetooth"), ids: [Room.mac.id, portable.id])
                }
                let pinned = Set(desk.state.speakers.filter { $0.room != nil }.map(\.id))
                if pinned.count > 1 { quickGroup(L("全屋", "Home"), ids: pinned) }
                Menu {
                    Button(L("仅本机", "This Mac Only")) { desk.select([Room.mac.id]) }
                    if !desk.groups.isEmpty {
                        Divider()
                        ForEach(desk.groups) { group in
                            Button(group.name) { desk.select(Set(group.devices)) }
                        }
                        Menu(L("移除已存组合", "Remove Saved Group")) {
                            ForEach(desk.groups) { group in
                                Button(group.name) { removing = group }
                            }
                        }
                    }
                    Divider()
                    Button(L("保存当前组合…", "Save Current Group…")) { naming = true }
                        .disabled(desk.draft.selected.isEmpty)
                } label: { Label(L("组合", "Groups"), systemImage: "square.stack") }
                .fixedSize().help(L("保存或选择设备组合", "Save or select a group"))
            } else {
                Text(L("单位 · 毫秒", "Milliseconds (ms)")).foregroundStyle(.secondary).font(.callout)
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
        .buttonStyle(.plain).fixedSize().accessibilityValue(chosen ? L("已选", "Selected") : L("未选", "Not selected"))
    }

    private func otherDevices(_ others: [Speaker], compact: Bool) -> some View {
        let selected = others.filter { desk.draft.selected.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 8) {
            Button { desk.showOther.toggle() } label: {
                HStack {
                    Image(systemName: desk.showOther ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.bold)).frame(width: 12)
                    Text(L("其他设备", "Other Devices")).fontWeight(.medium)
                    Text(selected > 0 ? L("已选 \(selected) / \(others.count)", "\(selected) of \(others.count) selected") : "\(others.count)").monospacedDigit()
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
                DeskDeviceRow(desk: desk, speaker: speaker, language: DeskLanguage.active, compact: compact, syncMode: desk.syncMode,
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
            if network { Button(L("启用局域网发现", "Enable Discovery")) { desk.rescan(allowNetwork: true) } }
            else { Button(L("查看详情", "Details")) { desk.showHelp = true } }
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
                Button(L("撤销更改", "Revert")) { desk.undoEdits() }.buttonStyle(.link)
            }
            if desk.state.canStop {
                Button(L("停止投放", "Stop Streaming")) { desk.stop() }.help(L("停止投放  ⌘.", "Stop Streaming  ⌘."))
            }
            if desk.hasEdits || !desk.state.canStop || desk.draft.canApply(to: desk.state) {
                Button(desk.applyTitle) { desk.apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!desk.draft.canApply(to: desk.state))
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(L("应用音源和设备组合  ⌘Return", "Apply source and group  ⌘Return"))
            }
        }
        .controlSize(compact ? .regular : .large)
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
                    Text(desk.draft.source == desk.state.sourceID ? L("声音来源", "Audio Source") : L("待切换音源", "Pending Source"))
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
        .accessibilityLabel(L("声音来源", "Audio Source")).accessibilityValue(desk.sourceName)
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
            Text(L("仅投放一个应用", "Stream a Single App")).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            TextField(L("搜索正在运行的应用", "Search running apps"), text: $query).textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                Text(query.isEmpty ? L("打开音乐应用后即可选择", "Open a music app to select it here.") : L("未找到匹配的应用", "No matching apps"))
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
    let language: DeskLanguage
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
        lhs.desk === rhs.desk && lhs.speaker == rhs.speaker && lhs.language == rhs.language && lhs.compact == rhs.compact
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
                    Button(speaker.systemMuted ? L("解除系统静音", "Unmute in macOS") : L("设为 30%", "Set to 30%")) { desk.repair(speaker.id) }
                        .controlSize(.small)
                }.font(.callout)
            }
            if !speaker.detail.isEmpty && speaker.phase != .offline && speaker.detail != speaker.stateText {
                Text(speaker.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .onChange(of: language) {
            // A pending numerical edit stays intact across a language change.
            if errorText != nil, let sync = speaker.sync, let edit, sync.parse(edit) == nil {
                errorText = invalidDelay(sync)
            } else { errorText = nil }
        }
        .padding(.horizontal, compact ? 12 : 17)
        .padding(.vertical, 9)
        .contextMenu {
            Button(L("只选这台", "Select Only This Device")) { desk.select([speaker.id]) }.disabled(!speaker.available)
            if speaker.sync != nil {
                Button(L("调整同步…", "Adjust Sync…")) {
                    desk.syncMode = true
                    DispatchQueue.main.async { focusedDelay = true }
                }
            }
        }
    }

    private func hardwareDescription(_ speaker: Speaker) -> String {
        if speaker.systemMuted { return L("macOS 已将此输出静音", "This output is muted in macOS.") }
        return L("系统设备音量仅 \(speaker.lowSystemVolume ?? 0)%", "System output volume is \(speaker.lowSystemVolume ?? 0)%.")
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
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!syncMode)
        .accessibilityLabel(speaker.displayName + L("，", ", ") + metadata(speaker, pending: pending, chosen: chosen))
        .accessibilityValue(chosen ? L("已选", "Selected") : L("未选", "Not selected"))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityRemoveTraits(syncMode ? .isButton : [])
        .help(speaker.available ? speaker.displayName : speaker.detail)
    }

    private func metadata(_ speaker: Speaker, pending: Bool, chosen: Bool) -> String {
        var parts = [speaker.transport, speaker.stateText]
        if pending { parts.append(chosen ? L("待加入", "To add") : L("待移除", "To remove")) }
        else if speaker.room == .television && syncMode { parts.append(L("其他设备等待", "Other outputs wait")) }
        else if !speaker.available && chosen && hasSession { parts.append(L("等待上线", "Waiting to reconnect")) }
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
                if !compact && speaker.room == .television { Text(L("等电视", "Wait for TV")).foregroundStyle(.secondary) }
                Button { commit(speaker, value: sync.step(input.wrappedValue, by: -amount)) } label: {
                    Image(systemName: "minus").frame(width: 14, height: 18)
                }.accessibilityLabel(L("\(label)减少 \(amount) 毫秒", "Decrease \(label) by \(amount) milliseconds"))
                TextField(L("毫秒", "ms"), text: input)
                    .textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing)
                    .frame(width: compact ? 68 : 80)
                    .focused($focusedDelay)
                    .accessibilityLabel(label + L("（毫秒）", " (milliseconds)"))
                    .onSubmit { commit(speaker, value: sync.parse(input.wrappedValue)) }
                    .onExitCommand { edit = nil; errorText = nil; focusedDelay = false }
                    .help(L("已设 \(sync.value) ms，范围 \(sync.minimum) 至 \(sync.maximum) ms", "Current offset \(sync.value) ms. Range \(sync.minimum) to \(sync.maximum) ms."))
                Button { commit(speaker, value: sync.step(input.wrappedValue, by: amount)) } label: {
                    Image(systemName: "plus").frame(width: 14, height: 18)
                }.accessibilityLabel(L("\(label)增加 \(amount) 毫秒", "Increase \(label) by \(amount) milliseconds"))
                Button(L("应用", "Apply")) { commit(speaker, value: sync.parse(input.wrappedValue)) }
                    .disabled(edit == nil)
                    .accessibilityLabel(L("应用" + label, "Apply " + label))
            }
            .fixedSize()
            .disabled(!speaker.available && speaker.room != .television)
        } else {
            Text(speaker.kind == .mac ? L("同步参考 · 0 ms", "Reference · 0 ms") : speaker.available ? L("不支持调整", "Fixed timing") : L("上线后可调", "Connect to adjust"))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func invalidDelay(_ sync: SpeakerSync) -> String {
        L("请输入 \(sync.minimum) 至 \(sync.maximum) 之间的整数毫秒值", "Enter a whole number from \(sync.minimum) to \(sync.maximum) ms.")
    }

    private func commit(_ device: Speaker, value: Int?) {
        guard let sync = device.sync else { return }
        guard let value else {
            errorText = invalidDelay(sync)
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
            Text(device.detail.isEmpty ? L("设备已离线", "Device offline") : device.detail)
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                .lineLimit(2).help(device.detail)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else if !device.volumeAdjustable || device.volume == nil {
            Text(device.room == .television ? L("电视开始播放后可调音量", "Volume available during TV playback") : L("设备音量固定", "Fixed volume"))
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
                .buttonStyle(.plain).help(muted ? L("恢复音量", "Restore volume") : L("设为静音", "Mute"))
                .accessibilityLabel(L(device.displayName + (muted ? "恢复音量" : "静音"), (muted ? "Restore volume for " : "Mute ") + device.displayName))
                Slider(value: Binding(get: { Double(gesture.previewValue ?? pending ?? device.volume ?? 0) },
                                      set: { adjust(Int($0.rounded())) }),
                       in: 0...100, onEditingChanged: edit)
                    .accessibilityLabel(device.displayName + L("音量", " volume"))
                    .accessibilityValue("\(percent)%")
                if busy {
                    ProgressView().controlSize(.small).frame(width: 40).accessibilityLabel(L("等待设备确认", "Waiting for device confirmation"))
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
            Text(L("保存设备组合", "Save Speaker Group")).font(.title3.bold())
            Text(desk.state.speakers.filter { desk.draft.selected.contains($0.id) }
                .map(\.displayName).joined(separator: L("、", ", "))).font(.callout).foregroundStyle(.secondary)
            TextField(L("组合名称", "Group name"), text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("保存", "Save"), action: save).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 350)
        .onChange(of: desk.language) { error = nil }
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
                Text(L("帮助与诊断", "Help & Diagnostics")).font(.title3.bold())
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
                helpSection(L("切换音源与设备", "Sources and outputs"), L("在顶部选 Mac 全部声音、单个运行中的应用或 iPhone。勾选并应用后生效。离线成员上线时会尝试加入。", "Choose All Mac Audio, a running app or iPhone at the top. Select outputs and apply your changes. Offline members will try to join when they reconnect."))
                helpSection(L("已连接却听不到", "Connected but silent"), L("先检查音源是否播放、设备是否静音。输出信号只说明本机已向设备提交音频。蓝牙音箱仍无声时，可断开其他音源后重新连接。", "Check playback, volume and mute. An output signal confirms that the Mac sent audio. If a Bluetooth speaker is silent, disconnect other sources and reconnect it."))
                helpSection(L("手动对齐", "Manual sync"), L("先选两台设备，站在距离相近的位置听鼓点。普通音箱晚响就减小偏移，早响就增大。电视晚响时增大其他设备的等待时间。时差持续变化时先检查连接。", "Compare two speakers from a similar distance. Reduce the offset for a late speaker or increase it for an early one. If the TV is late, increase Wait for TV. Check the connection if the timing drifts."))
                helpSection(L("权限", "Permissions"), L("系统音频和局域网访问由 macOS 管理。可在「隐私与安全性」里核对超级音箱的授权。", "Review SuperSpeaker’s system audio and local network access in System Settings → Privacy & Security."))
                helpSection(L("快捷键", "Keyboard shortcuts"), L("⌘R 刷新设备     ⌘Return 应用分组     ⌘. 停止投放", "⌘R  Refresh devices\n⌘Return  Apply group\n⌘.  Stop streaming"))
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
