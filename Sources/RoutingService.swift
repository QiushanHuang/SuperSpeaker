import AppKit
import Combine
import SystemConfiguration
import os

/// Connects the control window directly to the audio engine running in this process.
final class RoutingService: DeskRouting {
    private static let tv = HouseholdTV.shared
    private static let groupKey = "superspeaker-group"
    private static let namesKey = "superspeaker-group-output-names"
    private nonisolated static let networkKey = "superspeaker-network-discovery"
    private static let phone = "com.apple.controlcenter"
    private static let log = Logger(subsystem: "io.github.qiushanhuang.superspeaker", category: "panel")

    private unowned let host: AppDelegate
    private let defaults = UserDefaults.standard
    private var roomKeys: [String: String] = [:]
    private var savedNames: [String: String]
    private var attempts = RouteAttempts()
    private var requested = false
    private var lastSession: PanelSession?
    private var meterSession: Int?
    private var sourceWindow = SignalWindow()
    private var outputWindows = [String: SignalWindow]()
    private var inputSignal = false
    private var outputSignals = [String: Bool]()
    private var changes: AnyCancellable?
    private var localNames = [String]()

    private(set) var target: Set<String>
    private(set) var discoveryEnabled: Bool

    init(host: AppDelegate) {
        self.host = host
        savedNames = UserDefaults.standard.dictionary(forKey: Self.namesKey) as? [String: String] ?? [:]
        if let ids = UserDefaults.standard.stringArray(forKey: Self.groupKey) {
            target = Set(ids)
        } else {
            target = [Room.mac.id]
        }
        discoveryEnabled = Self.savedDiscovery(for: host)
        updateLocalNames()
    }

    nonisolated static func savedDiscovery(for host: AppDelegate) -> Bool {
        UserDefaults.standard.object(forKey: networkKey) as? Bool ?? host.permissions.explained.contains(.localNetwork)
    }

    func refresh() {
        updateLocalNames()
        if discoveryEnabled && host.appModel.airplaySenderFailed { host.appModel.actions.retryAirPlay() }
        host.appModel.actions.refreshDevices()
        if discoveryEnabled { Self.tv.poll(force: true) }
    }

    private func updateLocalNames() {
        localNames = [SCDynamicStoreCopyComputerName(nil, nil) as String?,
                      SCDynamicStoreCopyLocalHostName(nil) as String?].compactMap { $0 }
    }

    func icon(for id: String) -> NSImage? {
        host.appModel.sources.first(where: { $0.id == id })?.icon
    }

    func observe(_ action: @escaping () -> Void) {
        // The engine publishes before mutation. Defer until after the full
        // model update, coalescing related source, output and notice events.
        let model = host.appModel
        func events<T>(_ publisher: Published<T>.Publisher) -> AnyPublisher<Void, Never> {
            publisher.dropFirst().map { _ in () }.eraseToAnyPublisher()
        }
        changes = Publishers.MergeMany([
            events(model.$local), events(model.$airplay), events(model.$cast), events(model.$sources),
            events(model.$sourceID), events(model.$running), events(model.$notices),
            events(model.$deviceVolumes), events(model.$airplaySenderFailed), events(model.$localNetworkHint)
        ])
        .throttle(for: .milliseconds(65), scheduler: DispatchQueue.main, latest: true)
        .receive(on: DispatchQueue.main)
        .sink { action() }
        Self.tv.onChange = action
    }

    func enableDiscovery() {
        discoveryEnabled = true
        defaults.set(true, forKey: Self.networkKey)
        refresh()
    }

    private var wantsTV: Bool { requested && target.contains(Room.television.id) && host.streamingShown }

    func cadence(visible: Bool) -> TimeInterval? {
        PanelCadence.interval(visible: visible, streaming: host.streamingShown,
                              television: wantsTV || Self.tv.enabled, discovering: discoveryEnabled && HomeProfile.current.address != nil)
    }

    func serviceClock(visible: Bool, resuming: Bool = false) {
        guard !host.macAsleep else { return }
        if discoveryEnabled, host.localNetworkProbe.access != .denied {
            Self.tv.poll(visible: visible, requested: wantsTV)
        }
        guard visible, host.engine.isRunning else { return }
        let time = ProcessInfo.processInfo.systemUptime
        if meterSession != host.session || resuming {
            meterSession = host.session
            sourceWindow = SignalWindow()
            outputWindows.removeAll()
            outputSignals.removeAll()
        }
        let peak = host.engine.takePeak() ?? 0
        inputSignal = sourceWindow.observe(peak: resuming ? 0 : peak, time: time)
        let active = host.engine.activeOutputUIDs
        outputWindows = outputWindows.filter { active.contains($0.key) }
        outputSignals = outputSignals.filter { active.contains($0.key) }
        for id in active {
            let peakDB = host.engine.takeOutputPeakDB(id)
            let nonzero = peakDB?.isFinite == true && !resuming
            let signal = outputWindows[id, default: SignalWindow()].observe(peak: nonzero ? 1 : 0, time: time)
            if !resuming { outputSignals[id] = signal }
        }
    }

    func reconcile(visible: Bool) -> PanelSnapshot? {
        guard visible || (requested && host.engine.isRunning) else { return nil }
        let speakers = outputs()
        if !host.macAsleep, requested, host.engine.isRunning {
            let joining = attempts.joining(in: speakers, target: target)
            if !joining.isEmpty {
                configure(joining, fullGroup: false, origin: .automatic)
                return visible ? snapshot() : nil
            }
        }
        return visible ? snapshot(speakers: speakers) : nil
    }

    func snapshot() -> PanelSnapshot { snapshot(speakers: outputs()) }

    private func snapshot(speakers: [Speaker]) -> PanelSnapshot {
        let active = speakers.filter { target.contains($0.id) && $0.phase == .active }.count
        let waiting = speakers.filter { target.contains($0.id) && $0.phase != .active }.count
        let interrupted = speakers.contains { target.contains($0.id) && $0.phase == .interrupted }
        let signal = host.engine.isRunning && host.session == meterSession && inputSignal
        let running = host.engine.isRunning
        let heard = running && host.engine.sessionHeard
        let session: PanelSession
        let summary: String
        let hasStartFailure = host.appModel.notices.items.contains { $0.subject == Notice.start }
        if host.engine.isStarting {
            (session, summary) = (.starting, L("正在启动投放", "Starting stream"))
        } else if requested && (!running || (active == 0 && (hasStartFailure || interrupted))) {
            (session, summary) = (.interrupted, L("投放已中断", "Streaming interrupted"))
        } else if running && active == 0 {
            (session, summary) = (.waiting, L("正在连接设备", "Connecting devices"))
        } else if running && waiting > 0 {
            (session, summary) = (.partial, L("\(active) 路已接通 · \(waiting) 路未就绪", "\(active) connected · \(waiting) not ready"))
        } else if running && !signal {
            (session, summary) = (.waiting, L("\(active) 路已接通 · 等待音频", "\(active) connected · Waiting for audio"))
        } else if running {
            (session, summary) = (.playing, L("\(active) 路已接通", "\(active) connected"))
        } else {
            (session, summary) = (.idle, L("待投放", "Ready"))
        }
        if session != lastSession {
            lastSession = session
            Self.log.notice("Session \(session.rawValue, privacy: .public), active outputs \(active), audio received \(heard)")
        }
        let notices = host.appModel.notices.items.filter {
            !$0.info && ($0.subject == Notice.start || $0.subject == Notice.source ||
                         $0.subject == Notice.capture || $0.subject == Notice.airplaySender ||
                         $0.subject == Notice.airplayPtp)
        }
        let issues = notices.filter { $0.subject != Notice.capture || $0.settings != nil }.map(\.text)
        var diagnostics = notices.map(\.text)
        let network = host.localNetworkProbe.access
        if !discoveryEnabled {
            diagnostics.insert(L("启用局域网发现后，系统会询问访问家庭音箱的权限。", "macOS will ask for local network access when you enable discovery."), at: 0)
        } else if network == .denied {
            diagnostics.insert(L("局域网访问已被拒绝。到「系统设置 → 隐私与安全性 → 局域网」允许超级音箱后，回到这里刷新。", "Allow SuperSpeaker in System Settings → Privacy & Security → Local Network, then refresh devices."), at: 0)
        } else if host.appModel.localNetworkHint == .possible {
            diagnostics.insert(L("暂未找到 AirPlay 音箱。请确认设备和 Mac 在同一网络，并检查局域网权限。", "No AirPlay speakers found. Check that the devices share your Mac’s network and allow local network access."), at: 0)
        }
        if !heard && running && requested {
            diagnostics.append(L("若音源正在播放但这里一直等待，请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」允许超级音箱录制系统音频，再重新投放。", "If the source is playing but no audio arrives, allow SuperSpeaker in System Settings → Privacy & Security → Screen & System Audio Recording, then retry."))
        }
        let hint: String
        if !discoveryEnabled {
            hint = L("启用局域网发现后可选择 AirPlay 音箱和电视。", "Enable local network discovery for AirPlay and TV outputs.")
        } else if network == .denied {
            hint = L("局域网访问已被拒绝。打开帮助查看恢复步骤。", "Local network access is off. See Help for recovery steps.")
        } else {
            hint = ""
        }
        return PanelSnapshot(sourceID: currentSource, sources: sources(), speakers: speakers, target: target.sorted(),
                             session: session, summary: summary, hint: hint, issues: issues,
                             diagnostics: diagnostics, canStop: requested || host.streamingShown || Self.tv.enabled,
                             needsNetwork: !discoveryEnabled, inputSignal: signal)
    }

    func apply(ids: [String], sourceID: String) -> String? {
        let speakers = outputs()
        let keys = Set(ids)
        let allowed = Set(speakers.map(\.id)).union(target)
        let selected = speakers.filter { keys.contains($0.id) && $0.available }
        guard !keys.isEmpty, keys.isSubset(of: allowed), !selected.isEmpty else {
            return L("至少选择一台在线设备再开始投放。", "Select at least one online device to start streaming.")
        }
        guard sources().contains(where: { $0.id == sourceID && $0.available }) else {
            return L("这个音源已离线，请选择另一个音源。", "This source is offline. Choose another source.")
        }
        guard !host.engine.isStarting else { return L("音频正在启动，可先停止再修改投放。", "Audio is starting. Stop the stream before making changes.") }

        let previous = target
        let starting = !host.streamingShown
        let changingSource = sourceID != currentSource
        let retry = !changingSource && previous == keys
        let reclaim = Set(selected.compactMap { device -> String? in
            guard device.kind == .airplay,
                  RouteIntent.reclaim(id: device.id, previous: previous,
                                      retry: retry && device.phase == .interrupted, starting: starting)
            else { return nil }
            return device.engineKey
        })
        // Retire the old capture before routing to newly selected outputs.
        // The engine's async start waits for any remaining fade to finish.
        if changingSource && !starting { stop() }
        target = keys
        requested = true
        attempts = RouteAttempts()
        configure(selected, fullGroup: true, origin: .user, reclaim: reclaim)
        guard !host.enabledLocal.isEmpty || !host.enabledAirPlay.isEmpty || Self.tv.enabled ||
                host.castModel.enabled != nil else {
            target = previous
            stop()
            return L("所选设备未能连接。请检查设备提示后重试。", "The selected devices could not connect. Check their status and try again.")
        }
        if changingSource {
            let id = sourceID == "phone" ? Self.phone : sourceID
            host.setSource(sourceID == "system" ? .system : .app(bundleID: id), origin: .user)
            host.pushSources()
        }
        guard currentSource == sourceID else {
            target = previous
            stop()
            return L("音源切换失败，已停止投放。请重新选择正在播放的应用。", "Streaming stopped because the source could not switch. Select a playing app.")
        }
        if !host.streamingShown { host.startEngine(origin: .user) }
        savedNames = Dictionary(speakers.filter { keys.contains($0.id) && $0.room == nil }
            .map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        defaults.set(savedNames, forKey: Self.namesKey)
        defaults.set(keys.sorted(), forKey: Self.groupKey)
        return nil
    }

    func stop() {
        requested = false
        attempts = RouteAttempts()
        host.appModel.actions.setPower(false)
        // Keep the last chosen group so Start can rejoin it on the next use.
    }

    func setDragging(_ speaker: Speaker, active: Bool) {
        if let row = appSpeaker(speaker) { host.appModel.setVolumeDragging(row, active) }
        else if !active, let key = speaker.engineKey, let (id, airplay) = SpeakerKey.parse(key), airplay {
            host.setNativeAirPlayVolumeDragging(id, false)
        }
    }

    func repairDevice(_ id: String) -> String? {
        guard let device = outputs().first(where: { $0.id == id && $0.available }),
              let row = appSpeaker(device), let output = host.localDevices[row.id] else {
            return L("设备已离开，请刷新后重试。", "The device is no longer available. Refresh and try again.")
        }
        if device.systemMuted {
            guard host.deviceVolumes.unmute(output.id) else { return L("系统没有接受解除静音请求。", "macOS could not unmute this device.") }
        } else if device.lowSystemVolume != nil, let level = host.systemVolume(row.id), level < 0.30 {
            guard !host.systemMuted(row.id), host.setSystemVolume(row.id, 0.30) else { return L("系统没有接受音量调整。", "macOS could not change this device’s volume.") }
        }
        return nil
    }

    func setVolume(_ device: Speaker, percent: Int, done: @escaping (String?) -> Void) {
        guard (0...100).contains(percent), device.available, device.volumeAdjustable else {
            done(L("此设备当前无法调节音量。", "Volume is unavailable for this device."))
            return
        }
        if device.id == Room.television.id {
            Self.tv.setVolume(percent, completion: done)
        } else if let speaker = appSpeaker(device), !speaker.unannounced, speaker.cast?.volumeFixed != true {
            host.appModel.setVolume(speaker, Double(percent))
            let stored = appSpeaker(device).map { Int($0.volume.rounded()) }
            done(stored == percent ? nil : L("设备的音量没有更新，请重试。", "Volume did not update. Try again."))
        } else {
            done(L("设备已离线，请刷新后重试。", "Device offline. Refresh and try again."))
        }
    }

    func setDelay(_ id: String, milliseconds: Int) -> String? {
        guard let device = outputs().first(where: { $0.id == id }), let sync = device.sync,
              (sync.minimum...sync.maximum).contains(milliseconds) else { return L("此设备当前无法设置该延迟。", "This offset is unavailable for this device.") }
        let value = Double(milliseconds)
        if id == Room.television.id {
            Self.tv.setGroupHold(value)
            host.retimeLocalOutputs()
        } else if let speaker = appSpeaker(device), device.available {
            if let receiver = NativeAirPlayID.receiver(speaker.id) {
                HouseholdAirPlayDelay.set(receiver, value)
                host.nativeAirPlay?.refreshHouseholdOffsets()
                host.retimeLocalOutputs()
            } else if speaker.isCast {
                host.appModel.actions.setCastOffset(speaker.id, value)
            } else {
                host.appModel.actions.setLocalOffset(speaker.id, value)
            }
        } else {
            return L("设备已离线。", "Device offline.")
        }
        host.pushModel()
        let confirmed = outputs().first(where: { $0.id == id })?.sync?.value
        return confirmed == milliseconds ? nil : L("延迟未应用，请检查设备后重试。", "The offset was not applied. Check the device and try again.")
    }

    private var currentSource: String {
        guard let bundle = host.audioSource.bundleID else { return "system" }
        return bundle == Self.phone ? "phone" : bundle
    }

    private func sources() -> [PanelSource] {
        var seen: Set<String> = ["system", "phone", Self.phone]
        let apps = host.appModel.sources.filter { entry in
            !entry.isInput && AudioSource(defaultsValue: entry.id).bundleID != nil &&
                entry.id != Bundle.main.bundleIdentifier && seen.insert(entry.id).inserted
        }.map { PanelSource(id: $0.id, name: $0.name, available: $0.available && $0.connected) }
        return [PanelSource(id: "system", name: L("Mac 全部声音", "All Mac Audio")),
                PanelSource(id: "phone", name: L("iPhone 隔空播放", "iPhone via AirPlay"))] + apps
    }

    private var appSpeakers: [AppModel.Speaker] { host.appModel.local + host.appModel.airplay + host.appModel.cast }

    private func appSpeaker(_ device: Speaker) -> AppModel.Speaker? {
        appSpeakers.first { $0.key == device.engineKey }
    }

    private func configure(_ devices: [Speaker], fullGroup: Bool, origin: StartOrigin, reclaim: Set<String> = []) {
        self.attempts.begin(devices, at: ProcessInfo.processInfo.systemUptime)
        let keys = Set(devices.compactMap(\.engineKey))
        let playing = host.calibratePlayingIDs()
        var attempts: [String] = []
        if fullGroup {
            let playingKeys = host.enabledLocal.map { SpeakerKey.make(id: $0, kind: .local) }
                + host.enabledAirPlay.map { SpeakerKey.make(id: $0, kind: .airplay) }
                + (host.castModel.enabled.map { [CastID.key($0)] } ?? [])
            let remembered = Set(target.compactMap { roomKeys[$0] }).union(target)
            for key in Set(playingKeys).subtracting(keys).subtracting(remembered) {
                if let member = host.memberState(key) { host.switchZoneMember(member, on: false, attempts: &attempts) }
            }
        }
        for key in keys.sorted() {
            guard let member = host.memberState(key), member.facts.listed else { continue }
            if let receiver = NativeAirPlayID.receiver(member.appID),
               host.nativeAirPlay?.model.letGo.contains(receiver) == true {
                guard origin == .user, reclaim.contains(key) else { continue }
                host.nativeAirPlay?.model.letGo.remove(receiver)
                host.nativeAirPlay?.model.taken.remove(receiver)
            }
            if !member.facts.on || (origin == .user && !playing.contains(member.appID) && !member.waiting) {
                host.switchZoneMember(member, on: true, attempts: &attempts, origin: origin)
            }
        }
        if origin == .user { host.beginNativeAttempts(attempts) }
        let hasTV = devices.contains { $0.id == Room.television.id }
        if hasTV && !Self.tv.enabled { setTV(true) }
        if fullGroup && !target.contains(Room.television.id) && Self.tv.enabled { setTV(false) }
        if host.engine.isRunning {
            host.applyAirPlaySelection()
            host.syncLocalOutputs(origin: origin)
            host.syncCast()
        }
        host.retimeLocalOutputs()
        host.pushModel()
    }

    private func setTV(_ enabled: Bool) {
        Self.tv.setEnabled(enabled, closeSource: { [weak host] in
            host?.retimeLocalOutputs()
            host?.stopIfIdle()
        })
    }

    private func outputs() -> [Speaker] {
        let playing = host.calibratePlayingIDs()
        let notices = host.appModel.notices.items
        let now = ProcessInfo.processInfo.systemUptime
        var routingFacts: [String: (failed: Bool, reconnecting: Bool)] = [:]
        let native = appSpeakers.compactMap { output -> Speaker? in
            guard ![.systemAirPlay, .virtual, .aggregate].contains(output.tag),
                  !(output.isAirPlay && localNames.contains(where: {
                      $0.caseInsensitiveCompare(output.systemName.isEmpty ? output.name : output.systemName) == .orderedSame
                  })) else { return nil }
            let isMac = output.tag == .builtIn && output.isReference
            let kind: OutputKind = isMac ? .mac : output.isAirPlay ? .airplay : output.tag == .bluetooth ? .bluetooth : .other
            let room = HomeProfile.current.match(output.systemName.isEmpty ? output.name : output.systemName, kind: kind)
            guard room != .television else { return nil }
            let live = playing.contains(output.id)
            let blocked: Bool
            if case .cantPlay = output.availability { blocked = true } else { blocked = false }
            let available = !blocked && !output.unannounced
            let notice = notices.first(where: { $0.subject == output.key })?.text
            routingFacts[output.key] = (output.taken || !output.enabled && notice != nil, output.reconnecting)
            let note = host.text.rowNote(cast: output.cast, waitingForAirPlay2: output.waitingForAirPlay2,
                                        waitingForPtp: output.waitingForPtp, reconnecting: output.reconnecting,
                                        taken: output.taken, codeWait: output.codeWait, name: output.name,
                                        unannounced: output.unannounced, target: output.airPlayTarget)
            let phase: SpeakerPhase = !available ? .offline : live ? .active : .ready

            let sync: SpeakerSync?
            if let receiver = NativeAirPlayID.receiver(output.id) {
                sync = SpeakerSync(value: Int(HouseholdAirPlayDelay.get(receiver).rounded()), minimum: -2_000, maximum: 5_000)
            } else if let offset = output.offsetMs {
                let delay: RemoteDelay = output.isCast ? .cast(offset) : .offset(offset)
                let range = delay.range
                sync = SpeakerSync(value: Int(offset.rounded()), minimum: range.min, maximum: range.max)
            } else {
                sync = nil
            }
            let transport = switch kind {
            case .mac: L("内置扬声器", "Built-in")
            case .bluetooth: L("蓝牙", "Bluetooth")
            default: host.text.speakerTag(output.tag, airPlay2: output.airPlay2)
            }
            let detail = notice ?? note ?? host.text.availability(output.availability) ?? ""
            var device = Speaker(id: output.key, name: output.name, kind: kind, available: available, phase: phase,
                           volume: Int(output.volume.rounded()), volumeAdjustable: output.cast?.volumeFixed != true,
                           transport: transport, detail: detail, room: room, sync: sync, engineKey: output.key)
            if !output.isAirPlay && !output.isCast {
                switch host.appModel.deviceVolumes[output.id] {
                case .muted: device.systemMuted = true
                case .low(let percent): device.lowSystemVolume = percent
                case .mutedAndLow(let percent):
                    device.systemMuted = true
                    device.lowSystemVolume = percent
                case nil: break
                }
                if live && host.session == meterSession { device.outputSignal = outputSignals[output.id] }
            }
            return device
        }
        let tvRows = HomeProfile.current.address == nil ? [] : [Self.tv.panelSpeaker]
        let known = Household.complete(native + tvRows).map { speaker in
            guard speaker.phase == .ready, requested, target.contains(speaker.id),
                  let key = speaker.engineKey, let facts = routingFacts[key] else { return speaker }
            var speaker = speaker
            speaker.phase = facts.failed || (!facts.reconnecting && attempts.expired(speaker.id, now: now))
                ? .interrupted : .connecting
            return speaker
        }
        for device in known where device.room != nil {
            if let key = device.engineKey { roomKeys[device.id] = key }
        }
        let missing = target.subtracting(known.map(\.id)).sorted().map { id in
            Speaker(id: id, name: savedNames[id] ?? L("上次选择的设备", "Previously selected device"), kind: .other, available: false,
                    phase: .offline, detail: L("连接设备后可继续使用", "Reconnect this device to use it again."), engineKey: id)
        }
        return known + missing
    }
}
