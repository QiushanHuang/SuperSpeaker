"""Build the standalone SuperSpeaker controller on the pinned AudioSync engine."""
import plistlib
import sys
from pathlib import Path


repo = Path(sys.argv[1]).resolve()
project = Path(__file__).resolve().parent.parent
sources = repo / "Sources" / "AudioSync"


def rewrite(path, changes):
    text = path.read_text()
    for old, new in changes:
        if text.count(old) != 1:
            raise SystemExit(f"{path.name}: upstream expression changed: {old[:65]}")
        text = text.replace(old, new, 1)
    path.write_text(text)


def replace_section(path, opening, closing, content):
    text = path.read_text()
    start = text.index(opening)
    end = text.index(closing, start)
    path.write_text(text[:start] + content + text[end:])


rewrite(repo / "scripts" / "build_core.sh", [
    ('for target in "$arm" "$intel"; do', 'for target in "$arm"; do'),
    ('--target "$arm" --target "$intel"', '--target "$arm"'),
    ('cargo build --release --lib --locked ', 'cargo build --release --lib --locked --ignore-rust-version '),
    ('prelink x86_64 "$intel"\n', ''),
    ('"$work/arm64.o" "$work/x86_64.o"', '"$work/arm64.o"'),
    ('for arch in arm64 x86_64; do', 'for arch in arm64; do'),
    ('"$licenses/crates.txt" "$arm" "$intel"', '"$licenses/crates.txt" "$arm"'),
])

manifest = repo / "Package.swift"
replace_section(manifest, "    dependencies: [", "    targets: [", "")
rewrite(manifest, [
    ("""            dependencies: [
                "CAudioSyncCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],""", '            dependencies: ["CAudioSyncCore"],'),
    ("""                .unsafeFlags(["-L", coreLibraryDir]),
                // build.sh puts Sparkle.framework in the bundle's Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])""",
     '                .unsafeFlags(["-L", coreLibraryDir])'),
])

# Upstream update controls in unused windows still compile, but there is no
# updater framework, background check, or route from this app to those views.
(sources / "AppUpdater.swift").write_text("""import AppKit

enum AppUpdater {
    static var isEnabled: Bool { false }
    static var isRunning: Bool { false }
    static var checksAutomatically: Bool {
        get { false }
        set {}
    }
    static func checkForUpdates() {}
    static func menuItem(text: UIStrings) -> NSMenuItem? { nil }
}
""")

info = plistlib.loads((project / "Assets" / "Info.plist").read_bytes())
(repo / "Info.plist").write_bytes(plistlib.dumps(info))

for filename in ("RedmiDLNA.swift", "RedmiHLS.swift", "TVPlaybackHealth.swift", "AirPlaySyncBalance.swift", "InputActivityWatch.swift"):
    (sources / filename).write_bytes((project / "Engine" / filename).read_bytes())
for ui_source in (project / "Sources").glob("*.swift"):
    (sources / ("SuperSpeaker" + ui_source.name)).write_bytes(ui_source.read_bytes())

rewrite(sources / "EngineParts.swift", [
    ('        CastTap.prepare(captureRate: captureRate)',
     '        CastTap.prepare(captureRate: captureRate)\n        HouseholdTV.shared.prepare(rate: captureRate)'),
    ('        equalizer.process(block, frames: frames)',
     '        equalizer.process(block, frames: frames)\n        HouseholdTV.shared.capture(block, frames: frames, source: ObjectIdentifier(gate))'),
])

# Keep the display name of a closed source, but disable its placeholder
# until this bundle actually reappears in the running-app list.
rewrite(sources / "WindowRules.swift", [
    ("appEntries.append(Entry(id: bundleID, name: chosenAppName(bundleID), isInput: false))",
     "appEntries.append(Entry(id: bundleID, name: chosenAppName(bundleID), isInput: false, available: false))"),
])

rewrite(sources / "AppDelegate+Engine.swift", [
    (
        '''        let hasSpeaker = StreamingPolicy.hasSpeaker(enabledAirPlay: playableAirPlay.union(castSwitchedOn),
                                                    enabledLocal: enabledLocal)''',
        '''        let hasSpeaker = HouseholdTV.shared.enabled || StreamingPolicy.hasSpeaker(
            enabledAirPlay: playableAirPlay.union(castSwitchedOn), enabledLocal: enabledLocal)'''
    ),
])

rewrite(sources / "AppDelegate+Outputs.swift", [
    (
        '''    func stopIfIdle() {
        noteSessionSpeaker()''',
        '''    func stopIfIdle() {
        guard !HouseholdTV.shared.enabled else { return }
        noteSessionSpeaker()'''
    ),
])

rewrite(repo / "airplay" / "src" / "discovery.rs", [
    (
        '''        if airplay2_enabled && airplay2_preferred && self.verdict.airplay2 && self.airplay.is_some()
        {''',
        '''        // This AirPort Express firmware repeatedly reports mute in its AirPlay 2 session.
        // Use the advertised legacy port when there is no HomeKit pairing to preserve.
        let prefer_express_raop = !homekit_paired
            && self.raop.is_some()
            && self.raop_txt.as_ref().and_then(|txt| txt.model.as_deref()) == Some("AirPort10,115");
        if airplay2_enabled && airplay2_preferred && !prefer_express_raop
            && self.verdict.airplay2 && self.airplay.is_some()
        {'''
    ),
])

rewrite(sources / "AppDelegate+NativeAirPlay.swift", [
    (
        '''        case .volumeChanged(let id, let position, let level):
            guard let receiver =''',
        '''        case .volumeChanged(let id, let position, let level):
            if Bundle.main.bundleIdentifier == "io.github.qiushanhuang.superspeaker",
               shownName(airPlay: id).localizedCaseInsensitiveContains("AirPort Express"),
               position == 0, (airplayVolume[id] ?? 0) > 0 {
                // The local panel owns the level for this receiver. Its mute readback
                // is not an input to the panel's independent volume setting.
                return
            }
            guard let receiver ='''
    ),
])

rewrite(sources / "AppDelegate+Outputs.swift", [
    (
        'return networkHoldBacks.localHoldBacks(takingPart: takingPart, reference: localReference, offsets: localOffsetMs)',
        '''let hold = HouseholdTV.shared.activeHoldMs
        return networkHoldBacks.localHoldBacks(takingPart: takingPart, reference: localReference, offsets: localOffsetMs)
            .mapValues { min(20_000, $0 + hold) }'''
    ),
    (
        '    var networkWaitMs: Double? { networkHoldBacks.waitMs }',
        '''    var networkWaitMs: Double? {
        let extra = HouseholdTV.shared.activeHoldMs
        return extra > 0 ? (networkHoldBacks.waitMs ?? 0) + extra : networkHoldBacks.waitMs
    }'''
    ),
    (
        '        let wanted = targets.airPlayMs',
        '        let wanted = targets.airPlayMs + HouseholdTV.shared.activeHoldMs'
    ),
    (
        r'                + "for the Google Cast speaker (asked \(Int(wanted.rounded())) ms)")',
        r'                + "for network synchronization (asked \(Int(wanted.rounded())) ms)")'
    ),
    (
        '        let castWait = targets.castMs',
        '        let castWait = targets.castMs + HouseholdTV.shared.activeHoldMs'
    ),
])

rewrite(sources / "NativeAirPlay.swift", [
    (
        'model.states.keys.map { model.receiverLatency.offsetMs(row: $0, of: model.sessions(of: $0)) }',
        'model.states.keys.map { model.receiverLatency.offsetMs(row: $0, of: model.sessions(of: $0)) + HouseholdAirPlayDelay.get($0) }'
    ),
    (
        '            let offset = model.receiverLatency.offsetMs(row: row, of: model.sessions(of: row))',
        '''            let offset = model.receiverLatency.offsetMs(row: row, of: model.sessions(of: row))
                + HouseholdAirPlayDelay.get(row)'''
    ),
    (
        '    private func sendOffsets(moved: Bool = false) {',
        '''    func refreshHouseholdOffsets() { sendOffsets() }

    private func sendOffsets(moved: Bool = false) {'''
    ),
])

rewrite(sources / "AppDelegate+Outputs.swift", [
    (
        'let hold = HouseholdTV.shared.activeHoldMs',
        'let hold = televisionHoldBackMs'
    ),
    (
        '''    var networkWaitMs: Double? {
        let extra = HouseholdTV.shared.activeHoldMs''',
        '''    private var televisionHoldBackMs: Double {
        max(0, HouseholdTV.shared.activeHoldMs - (networkHoldBacks.waitMs ?? 0))
    }

    var networkWaitMs: Double? {
        let extra = televisionHoldBackMs'''
    ),
    (
        '        let wanted = targets.airPlayMs + HouseholdTV.shared.activeHoldMs',
        '        let wanted = targets.airPlayMs + televisionHoldBackMs'
    ),
    (
        '        let castWait = targets.castMs + HouseholdTV.shared.activeHoldMs',
        '        let castWait = targets.castMs + televisionHoldBackMs'
    ),
])

rewrite(sources / "NativeAirPlay.swift", [
    (
        '''    func setHoldBack(_ ms: Double) -> Bool {
        guard ms != holdBackMs else { return false }''',
        '''    func setHoldBack(_ requested: Double) -> Bool {
        let ms = delayBalance(groupWait: requested).senderWait
        guard ms != holdBackMs else { return false }'''
    ),
    (
        '''        model.states.keys.map { model.receiverLatency.offsetMs(row: $0, of: model.sessions(of: $0)) + HouseholdAirPlayDelay.get($0) }
    }''',
        '''        Array(delayBalance(groupWait: 0).receiverWaits.values)
    }

    private func delayBalance(groupWait: Double) -> AirPlaySyncBalance {
        let offsets = model.states.keys.map { row in
            (row, model.receiverLatency.offsetMs(row: row, of: model.sessions(of: row))
                + HouseholdAirPlayDelay.get(row))
        }
        return AirPlaySyncBalance(groupWait: groupWait, rawOffsets: Dictionary(uniqueKeysWithValues: offsets))
    }

    func referenceWait(for groupWait: Double) -> Double {
        delayBalance(groupWait: groupWait).referenceWait
    }'''
    ),
    (
        '''        var moved = moved
        for row in model.states.keys.sorted() {
            let offset = model.receiverLatency.offsetMs(row: row, of: model.sessions(of: row))
                + HouseholdAirPlayDelay.get(row)''',
        '''        var moved = moved
        let waits = delayBalance(groupWait: 0).receiverWaits
        for (row, offset) in waits.sorted(by: { $0.key < $1.key }) {'''
    ),
])

rewrite(sources / "AppDelegate+Outputs.swift", [
    ('let hold = televisionHoldBackMs', 'let hold = televisionHoldBackMs + signedAirPlayReferenceMs'),
    (
        '''    var networkWaitMs: Double? {
        let extra = televisionHoldBackMs''',
        '''    private var signedAirPlayReferenceMs: Double {
        guard airPlayChosenAndListed, let nativeAirPlay else { return 0 }
        return nativeAirPlay.referenceWait(for: networkHoldBacks.airPlayMs + televisionHoldBackMs)
    }

    var networkWaitMs: Double? {
        let extra = televisionHoldBackMs + signedAirPlayReferenceMs'''
    ),
    (
        '        let castWait = targets.castMs + televisionHoldBackMs',
        '        let castWait = targets.castMs + televisionHoldBackMs + signedAirPlayReferenceMs'
    ),
    (
        '        let aheadMs = NetworkHoldBack.airPlayAheadMs(wanted, offsetsMs: nativeAirPlay?.speakerOffsetsMs ?? [])',
        '        let aheadMs = NetworkHoldBack.airPlayAheadMs(nativeAirPlay?.holdBackMs ?? wanted, offsetsMs: nativeAirPlay?.speakerOffsetsMs ?? [])'
    ),
])

rewrite(sources / "AppDelegate+NativeAirPlay.swift", [
    (
        'native.onOffsetsMoved = { [weak self] in self?.syncNetworkHoldBacks() }',
        'native.onOffsetsMoved = { [weak self] in self?.retimeLocalOutputs() }'
    ),
])

# The upstream engine and this panel share one application lifecycle.
rewrite(sources / "AppDelegate.swift", [
    ("    var mainWindow: MainWindowController?",
     "    var mainWindow: MainWindowController?\n    @MainActor lazy var speakerPanel = SpeakerPanel(host: self)"),
    ("""        handleEngineEvents()
        setUpMenuBar()
        AppUpdater.start()
        NSApp.mainMenu = MainMenu.make(text: text)
        mainWindow = MainWindowController(model: appModel)
        launchAtLogin = SMAppService.mainApp.status == .enabled""",
     """        handleEngineEvents()
        userStopped = true
        if audioSource != .system && audioSource.bundleID == nil { audioSource = .system }
        setUpMenuBar()"""),
    ("""        observeSecondLaunch()
        observeWindowClose()""", "        observeSecondLaunch()"),
    ("""        if AppLifecycle.opensMainWindow(loginItemLaunch: loginItem) { showMainWindow() } else { updateDockIcon(closing: nil) }
        openPermissionSetupIfFirstRun()   // before the sender, whose discovery would offer Local Network alone
        // AudioSync's own sender and its discovery start, after the window,
        // so a Local Network prompt they raise comes up in front of it.
        reconcileAirPlaySpeakers()
        webRemote?.startIfEnabled()   // after the window too: listening on the network can raise that prompt
        if zonesNoticeDue {
            postNotice(text.groupsBecameZones, subject: Notice.zones, shortName: text.groupsBecameZonesNoticeName,
                       info: true)
            store.zonesNoticeShown()
        }""",
     """        showMainWindow()
        reconcileAirPlaySpeakers()"""),
    ("applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }",
     "applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }"),
    ("        webRemote?.shutdown()   // no phone changes anything while the session winds down",
     "        HouseholdTV.shared.shutdown()"),
    ('Notification.Name("io.github.yassersutojoyo.audiosync.show")',
     'Notification.Name("io.github.qiushanhuang.superspeaker.show")'),
    ('Notification.Name("io.github.yassersutojoyo.audiosync.shown")',
     'Notification.Name("io.github.qiushanhuang.superspeaker.shown")'),
])

replace_section(sources / "AppDelegate+Windows.swift", "    func setUpMenuBar() {",
                "    /// The Now Playing art", """    func setUpMenuBar() {
        let settings = StoredEqualizer.decode(store.read(Keys.equalizer) as? Data)
        engine.updateEqualizer(settings)
        appModel.text = text
        appModel.actions = makeActions()
        pushSources()
        pushModel()
    }

""")

replace_section(sources / "AppDelegate+Windows.swift", "    func permissionAllows(",
                "    /// The explanation right", """    func permissionAllows(_ permission: Permission, state: PermissionState, origin: StartOrigin) -> Bool {
        switch permission {
        case .localNetwork: return RoutingService.savedDiscovery(for: self)
        case .audioCapture: return true
        default: return false
        }
    }

""")

rewrite(sources / "AppDelegate+Windows.swift", [
    ("""    func showMainWindow() {
        menuBar?.close()
        showDockIcon()
        mainWindow?.show()
    }""",
     """    func showMainWindow() {
        MainActor.assumeIsolated { speakerPanel.show() }
    }"""),
    (r"        publish(\.volumeKeysNeedAccess, followVolumeKeys())", ""),
    # The desk uses DeviceVolumes' existing listeners. The old toolbar's
    # separate built-in slider re-queried hardware twice per model push.
    ("""        publishBuiltInVolume()
        followCalibrationContext()
        followCalibrateAll()
        menuBar?.setRunning(streamingShown)
""", ""),
])
rewrite(sources / "AppDelegate+DeviceVolume.swift", [
    ("            if uid == self.localReference { self.publishBuiltInVolume() }\n", ""),
])

# Local meters already collect post-gain samples in the renderer. Reading a
# peak on the control thread adds no work to the realtime audio callback.
rewrite(sources / "SyncEngine.swift", [
    ("    func run(_ parts: EngineParts, captureRate: Double) {",
     """    func run(_ parts: EngineParts, captureRate: Double) {
        HouseholdTV.shared.bindCapture(ObjectIdentifier(parts.gate))"""),
    ("    func stop(then completion: (() -> Void)? = nil) {",
     """    func stop(then completion: (() -> Void)? = nil) {
        // A retiring IOProc still renders its local fade for up to 500 ms.
        HouseholdTV.shared.bindCapture(nil)"""),
    ("    func takePeak() -> Float? { parts?.ring.takePeak() }",
     """    func takePeak() -> Float? { parts?.ring.takePeak() }

    func takeOutputPeakDB(_ uid: String) -> Double? {
        renderers[uid]?.takeLevel()?.peakDb
    }"""),
])

rewrite(sources / "AppDelegate+Engine.swift", [
    ("        offerVolumeKeysAccess()\n", ""),
    ("        if origin.raisesAlert { showAlert(message, style: style, settings: settings) }", ""),
    (
        '        MainBlock.timed("the session stop") { engine.stop() }',
        '''        MainBlock.timed("the session stop") { engine.stop() }
        if !reason.restarts, HouseholdTV.shared.enabled { HouseholdTV.shared.setEnabled(false) }'''
    ),
])

# Playback capture never drives an installed player or needs Automation.
# If the selected app quits, keep the selected scope. Starting system capture
# would unexpectedly route notifications and unrelated apps to the household.
for name in ("AppDelegate.swift", "AppDelegate+Engine.swift"):
    path = sources / name
    text = path.read_text()
    if text.count("setting: .system)") != 2:
        raise SystemExit(f"{name}: source-quit policy changed upstream")
    path.write_text(text.replace("setting: .system)", "setting: .stop)"))

replace_section(sources / "AppDelegate+AirPlay.swift", "    func syncTrackInfo() {",
                "    /// Tells the native sender", "    func syncTrackInfo() {}\n\n")
rewrite(sources / "AppDelegate+AirPlay.swift", [("        nowPlaying.send(command)\n", "")])
replace_section(sources / "AppDelegate+Outputs.swift", "    func updateNowPlayingTarget() {",
                "    func setSource(", "    func updateNowPlayingTarget() {}\n\n")

# Core Audio IPC can block the main run loop even with a half-second timer.
# Keep the call policy and tap mutation on main. The scan reports one process
# snapshot and never applies results to a different capture session.
replace_section(sources / "AudioSource.swift",
                "    /// The apps with a process reading an input now",
                "    /// Core Audio's process list", """    struct CallObservation {
        let own: AudioObjectID
        let listening: [String]
        let objectsByApp: [pid_t: [AudioObjectID]]
    }

    static func observeCalls(_ watch: InputActivityWatch) -> CallObservation? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let processes = listed()
        _ = watch.follow(processes.map(\\.object))
        guard !processes.isEmpty, let own = processes.first(where: { $0.pid == ownPID })?.object
            ?? processObject(for: ownPID) else { return nil }
        var listening: [pid_t] = []
        var grouped = [pid_t: [AudioObjectID]]()
        for process in processes where process.pid > 0 && process.pid != ownPID {
            let owner = responsiblePID(of: process.pid) ?? process.pid
            // Preserve both direct PID matching and responsible-app matching
            // for helpers, including during the rule's post-call grace period.
            grouped[process.pid, default: []].append(process.object)
            if owner != process.pid { grouped[owner, default: []].append(process.object) }
            if owner != ownPID, !listening.contains(owner),
               HALRead.flag(of: process.object, kAudioProcessPropertyIsRunningInput) {
                listening.append(owner)
            }
        }
        return CallObservation(own: own, listening: listening.map { String($0) }, objectsByApp: grouped)
    }

""")

rewrite(sources / "ProcessTapCapture.swift", [
    ("    private var callPoll: DispatchSourceTimer?", "    private var inputEvents: InputActivityWatch?"),
    ("        callPoll?.cancel()\n        callPoll = nil", "        inputEvents?.stop()\n        inputEvents = nil"),
])
replace_section(sources / "ProcessTapCapture.swift", "    private func watchCalls() {",
                "        if callWatch.update(wholeSystem: true,", """    private func watchCalls() {
        callWatch = CallListenerWatch()
        let mark = sessionMark
        let monitor = InputActivityWatch()
        inputEvents = monitor
        monitor.start { [weak self] watch in
            let observation = AudioProcesses.observeCalls(watch)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCurrent(mark), let rule = self.callWatch else { return }
                guard let observation else {
                    watch.finish(recheckSoon: true)
                    return
                }
                self.pollCalls(observation)
                let grace = !Set(rule.leftOut).isSubset(of: observation.listening)
                watch.finish(recheckSoon: grace || self.tapOpening)
            }
        }
    }

    private func pollCalls(_ observation: AudioProcesses.CallObservation) {
        guard let callWatch else { return }
        let listening = observation.listening
""")
rewrite(sources / "ProcessTapCapture.swift", [
    ('''        let excluded = CallListenerWatch.excluded(own: own, leftOut: callWatch.leftOut,
                                                  processesOf: AudioProcesses.objects(forAppPID:))''',
     '''        let excluded = CallListenerWatch.excluded(own: observation.own, leftOut: callWatch.leftOut,
                                                  processesOf: { observation.objectsByApp[$0] ?? [] })'''),
])

# The current panel owns the set of devices that can join a session.
replace_section(sources / "AppDelegate+Zones.swift", "    func autoConnect(_ keys:",
                "    private func isEnabled", "    func autoConnect(_ keys: [String]) {}\n\n")
