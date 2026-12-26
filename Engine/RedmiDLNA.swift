import Foundation
import os
import Synchronization

private let tvLog = Logger(subsystem: "io.github.qiushanhuang.superspeaker", category: "television")

/// Feeds the household TV from the same captured stereo samples as the other outputs.
final class HouseholdTV {
    /// The main queue owns playback state. Worker queues may only observe its
    /// lifetime token. A new receiver session gets fresh polling and health state.
    private final class Playback {
        let renderer: TVRenderer
        let lifetime = TVCommandLifetime()
        let onClosed: () -> Void
        var streamer: TVHLS?
        var uri: String?
        var health: TVPlaybackHealth?
        var lastPoll = -Double.infinity
        var pollInFlight = false
        var lastTransport: String?
        var lastVolumeRead = -Double.infinity
        var lastFrame = 0
        var lastInput = -Double.infinity

        init(renderer: TVRenderer, onClosed: @escaping () -> Void) {
            self.renderer = renderer
            self.onClosed = onClosed
        }
    }

    static let shared = HouseholdTV()
    private static let volumeKey = "superspeaker-tv-playback-volume"
    private static let volumeRetryDelays: [TimeInterval] = [0.2, 0.35, 0.55]
    private let host = HomeProfile.current.address
    private let queue = DispatchQueue(label: "SuperSpeaker.RedmiHTTP")
    private let control = DispatchQueue(label: "SuperSpeaker.RedmiControl")
    private let teardown = DispatchGroup()
    private let pcm = TVPCM()
    private let recording = Atomic<Bool>(false)
    private var renderer: TVRenderer?
    private var playback: Playback?
    private var discovery: TVCommandLifetime?
    private var cadence = TVDiscoveryCadence()
    var onChange: (() -> Void)?
    private var message: TVText?
    private var phase: SpeakerPhase = .offline
    private var percent = UserDefaults.standard.object(forKey: volumeKey) as? Int
    private var volumeCommand: TVCommandLifetime?
    private(set) var groupHoldMs = UserDefaults.standard.object(forKey: "superspeaker-tv-hold-ms") as? Double ?? 3_000

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var enabled: Bool { playback != nil }
    var activeHoldMs: Double { enabled ? groupHoldMs : 0 }

    private func notifyChange(since previous: Speaker) {
        guard onChange != nil, previous != panelSpeaker else { return }
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
    }

    func setGroupHold(_ ms: Double) {
        groupHoldMs = min(20_000, max(0, ms))
        UserDefaults.standard.set(groupHoldMs, forKey: "superspeaker-tv-hold-ms")
    }

    var panelSpeaker: Speaker {
        let room = Room.television
        return Speaker(id: room.id, name: HomeProfile.current.name(room), kind: .television, available: renderer != nil,
                       phase: renderer == nil ? .offline : phase, volume: percent,
                       volumeAdjustable: phase == .active, transport: room.transport,
                       detail: message?.localized ?? (renderer == nil ? room.offlineHint : ""), room: room,
                       sync: SpeakerSync(value: Int(groupHoldMs.rounded()), minimum: 0, maximum: 20_000))
    }

    func poll(force: Bool = false, visible: Bool = true, requested: Bool = false) {
        guard let playback else {
            discover(force: force, visible: visible, requested: requested)
            return
        }
        guard let health = playback.health, !playback.pollInFlight,
              let streamer = playback.streamer else { return }
        let time = now
        let frame = pcm.frameCount
        if playback.lastFrame != frame {
            playback.lastInput = time
            playback.lastFrame = frame
        }
        // If input is still advancing, stale encoded output is a pipeline
        // failure. It must not be mistaken for a paused source indefinitely.
        let producing = streamer.isProducing || time - playback.lastInput < 4
        let interval = health.probeInterval(visible: visible, producing: producing, delivering: streamer.isDelivering)
        guard force || time - playback.lastPoll >= interval else { return }
        playback.lastPoll = time
        playback.pollInFlight = true
        let renderer = playback.renderer
        let lifetime = playback.lifetime
        let needsVolume = volumeCommand == nil && (force || phase != .active ||
            !playback.lastVolumeRead.isFinite || (visible && time - playback.lastVolumeRead >= 30))
        control.async { [weak self, weak playback] in
            guard lifetime.isCurrent else { return }
            let transport = try? renderer.transportState(lifetime: lifetime)
            let delivering = streamer.isDelivering
            let level = transport == "PLAYING" && delivering && needsVolume && lifetime.isCurrent
                ? try? renderer.currentVolume(lifetime: lifetime) : nil
            DispatchQueue.main.async {
                guard let self, let playback, self.playback === playback else { return }
                playback.pollInFlight = false
                let before = self.panelSpeaker
                self.update(playback, transport: transport, producing: producing || streamer.isProducing,
                            delivering: streamer.isDelivering)
                guard self.playback === playback else { return }
                if let level, self.volumeCommand == nil { self.noteVolume(level) }
                self.notifyChange(since: before)
            }
        }
    }

    private func discover(force: Bool, visible: Bool, requested: Bool) {
        guard let host, discovery == nil, cadence.shouldCheck(now: now, force: force, visible: visible, requested: requested)
        else { return }
        let request = TVCommandLifetime()
        discovery = request
        control.async { [weak self] in
            let found = try? TVRenderer.resolve(host, lifetime: request)
            DispatchQueue.main.async {
                guard let self, self.discovery === request, self.playback == nil else { return }
                self.discovery = nil
                self.cadence.record(found: found != nil)
                let before = self.panelSpeaker
                self.renderer = found
                if self.phase == .offline || found == nil {
                    self.phase = found == nil ? .offline : .ready
                    if found != nil { self.message = nil }
                }
                self.notifyChange(since: before)
            }
        }
    }

    private func update(_ playback: Playback, transport: String?, producing: Bool, delivering: Bool) {
        if let transport, transport != playback.lastTransport {
            playback.lastTransport = transport
            tvLog.notice("Renderer changed state to \(transport, privacy: .public)")
        }
        switch playback.health?.observe(now: now, transport: transport, producing: producing, delivering: delivering) {
        case .playing:
            phase = .active
            message = nil
        case .waitingForAudio:
            phase = .connecting
            message = TVText("电视在等待音源继续播放", "The TV is waiting for audio to resume.")
        case .pausedAtReceiver:
            phase = .connecting
            message = TVText("电视已暂停，可用遥控器继续播放", "TV paused. Resume with the TV remote.")
        case .connecting:
            phase = .connecting
            if transport == "ERROR_OCCURRED" { message = TVText("电视报告播放异常，正在等待恢复", "The TV reported a playback error. Waiting for recovery.") }
            else { message = delivering ? TVText("电视正在读取音频，等待电视确认播放", "The TV is receiving data. Waiting for playback confirmation.") : TVText("正在等待电视取流", "Waiting for the TV to fetch audio.") }
        case .failed(let offline):
            let message = offline ? TVText("电视连接已断开。请唤醒电视。", "TV disconnected. Wake the TV and try again.")
                : TVText("电视未能继续播放。可刷新设备后重新投放。", "TV playback stopped. Refresh devices and try again.")
            fail(message, playback: playback, offline: offline)
        case nil:
            break
        }
    }

    func prepare(rate: Double) {
        pcm.configure(rate: rate)
    }

    func bindCapture(_ source: ObjectIdentifier?) {
        pcm.bindCapture(source)
    }

    func capture(_ samples: UnsafePointer<Float>, frames: Int, source: ObjectIdentifier) {
        guard recording.load(ordering: .acquiring) else { return }
        pcm.append(samples, frames: frames, source: source)
    }

    func setEnabled(_ on: Bool, closeSource: @escaping () -> Void = {}) {
        if !on {
            close()
            return
        }
        guard playback == nil, let renderer else { return }
        let before = panelSpeaker
        discovery?.cancel()
        discovery = nil
        let playback = Playback(renderer: renderer, onClosed: closeSource)
        self.playback = playback
        phase = .connecting
        message = TVText("电视正在缓冲", "TV buffering")
        let stream = pcm.clear()
        recording.store(true, ordering: .releasing)
        notifyChange(since: before)
        let pcm = pcm
        let deadline = DispatchTime.now() + 20
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak playback] in
            let origin = pcm.waitForAnchor(stream, until: deadline)
            DispatchQueue.main.async {
                guard let self, let playback, self.playback === playback else { return }
                guard let origin else {
                    self.fail(TVText("电视没有收到音频。开始播放音源后重试。", "No audio reached the TV. Start the source and try again."), playback: playback)
                    return
                }
                self.begin(playback, origin: origin)
            }
        }
    }

    private func close(error: TVText? = nil, offline: Bool = false) {
        guard let playback else { return }
        let before = panelSpeaker
        self.playback = nil
        playback.lifetime.cancel()
        volumeCommand?.cancel()
        volumeCommand = nil
        recording.store(false, ordering: .releasing)
        if let streamer = playback.streamer { streamer.stop() } else { pcm.stop() }
        if offline { renderer = nil }
        phase = renderer == nil ? .offline : error == nil ? .ready : .interrupted
        message = error

        let destination = playback.renderer
        if let uri = playback.uri {
            // Stop is serialized after any issued Play and rechecks ownership on the TV.
            control.async(group: teardown) { try? destination.stop(onlyIf: uri) }
        }
        playback.onClosed()
        notifyChange(since: before)
    }

    func shutdown() {
        discovery?.cancel()
        discovery = nil
        close()
        _ = teardown.wait(timeout: .now() + 2.5)
    }

    private func begin(_ playback: Playback, origin: TVPCM.Origin) {
        do {
            let server = try TVHLS(pcm: pcm, origin: origin, television: playback.renderer.host, queue: queue)
            playback.streamer = server
            server.start(encoderFailed: { [weak self, weak playback] in
                DispatchQueue.main.async {
                    if let playback { self?.fail(TVText("电视音频编码已中断，请重新投放。", "The TV encoder stopped. Start streaming again."), playback: playback) }
                }
            }) { [weak self, weak playback] result in
                DispatchQueue.main.async {
                    guard let self, let playback, self.playback === playback else { return }
                    switch result {
                    case .failure:
                        self.fail(TVText("电视音频服务无法启动，请重新投放。", "The TV stream could not start. Try again."), playback: playback)
                    case .success(let address):
                        self.announce(address, playback: playback)
                    }
                }
            }
        } catch {
            fail((error as? TVError)?.descriptionPair ?? TVText("无法建立电视音频服务。", "Could not create the TV stream."), playback: playback)
        }
    }

    private func announce(_ address: String, playback: Playback) {
        playback.uri = address
        tvLog.notice("DLNA opened a live HLS session")
        let renderer = playback.renderer
        let lifetime = playback.lifetime
        control.async { [weak self, weak playback] in
            guard lifetime.isCurrent else { return }
            let started = (try? renderer.play(address, lifetime: lifetime)) != nil
            DispatchQueue.main.async {
                guard let self, let playback, self.playback === playback else { return }
                if started {
                    playback.health = TVPlaybackHealth(announcedAt: self.now)
                    tvLog.notice("Renderer acknowledged the media URL and Play")
                } else {
                    self.fail(TVText("电视未能开始 DLNA 播放。", "The TV could not start DLNA playback."), playback: playback)
                }
            }
        }
    }

    private func fail(_ text: TVText, playback: Playback, offline: Bool = false) {
        guard self.playback === playback else { return }
        close(error: text, offline: offline)
        tvLog.error("\(text.localized, privacy: .public)")
    }

    func setVolume(_ value: Int, completion: @escaping (String?) -> Void) {
        guard let playback, phase == .active else { completion(L("电视接通后可调节音量。", "Volume is available once TV playback starts.")); return }
        volumeCommand?.cancel()
        let command = TVCommandLifetime()
        volumeCommand = command
        let renderer = playback.renderer
        let done: (Int?) -> Void = { [weak self] checked in
            DispatchQueue.main.async {
                guard let self, self.volumeCommand === command else {
                    completion(L("电视音量操作已取消。", "TV volume change canceled."))
                    return
                }
                self.volumeCommand = nil
                if let checked { self.noteVolume(checked) }
                if checked == value { completion(nil) }
                else if let checked { completion(L("电视当前回报 \(checked)% 音量。", "The TV reports a volume of \(checked)%.")) }
                else { completion(L("电视未确认该音量，请重试。", "The TV did not confirm the volume. Try again.")) }
            }
        }
        control.async { [weak self] in
            guard let self, command.isCurrent, (try? renderer.volume(value)) != nil else { done(nil); return }
            self.verifyVolume(value, renderer: renderer, command: command, done: done)
        }
    }

    private func verifyVolume(_ requested: Int, renderer: TVRenderer, command: TVCommandLifetime,
                              attempt: Int = 0, previous: Int? = nil, done: @escaping (Int?) -> Void) {
        guard command.isCurrent else { done(nil); return }
        let checked = try? renderer.currentVolume(lifetime: command)
        let waits = Self.volumeRetryDelays
        if checked != requested, attempt < waits.count, (checked != nil || attempt == 0), command.isCurrent {
            control.asyncAfter(deadline: .now() + waits[attempt]) { [weak self] in
                guard let self else { done(nil); return }
                self.verifyVolume(requested, renderer: renderer, command: command,
                                  attempt: attempt + 1, previous: checked ?? previous, done: done)
            }
        } else {
            done(checked ?? previous)
        }
    }

    private func noteVolume(_ value: Int) {
        guard (0...100).contains(value) else { return }
        playback?.lastVolumeRead = now
        guard percent != value else { return }
        percent = value
        UserDefaults.standard.set(value, forKey: Self.volumeKey)
    }
}

enum HouseholdAirPlayDelay {
    private static let key = "superspeaker-airplay-offsets"

    static func get(_ receiver: String) -> Double {
        UserDefaults.standard.dictionary(forKey: key)?[receiver] as? Double ?? 0
    }

    static func set(_ receiver: String, _ ms: Double) {
        var settings = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        settings[receiver] = min(5_000, max(-2_000, ms))
        UserDefaults.standard.set(settings, forKey: key)
    }
}

struct TVRenderer {
    let host: String
    let transport: URL
    let rendering: URL
    private static let transportType = "urn:schemas-upnp-org:service:AVTransport:1"
    private static let renderingType = "urn:schemas-upnp-org:service:RenderingControl:1"

    static func resolve(_ host: String, lifetime: TVCommandLifetime? = nil) throws -> TVRenderer {
        guard let description = URL(string: "http://\(host):49152/description.xml"), description.host == host
        else { throw TVError.unavailable }
        let root = try TVXML.read(request(URLRequest(url: description), lifetime: lifetime))
        func address(_ service: String) throws -> URL {
            guard let path = root.controls[service], let url = URL(string: path, relativeTo: description)?.absoluteURL,
                  url.host == host, url.scheme == "http" else { throw TVError.unavailable }
            return url
        }
        return try TVRenderer(host: host, transport: address(transportType), rendering: address(renderingType))
    }

    func play(_ uri: String, lifetime: TVCommandLifetime) throws {
        guard lifetime.isCurrent else { throw CancellationError() }
        let didl = """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"><item id="1" parentID="0" restricted="1"><dc:title>\(L("超级音箱", "SuperSpeaker"))</dc:title><upnp:class>object.item.audioItem.musicTrack</upnp:class><res protocolInfo="http-get:*:audio/mpegurl:*">\(Self.escape(uri))</res></item></DIDL-Lite>
        """
        _ = try action(transport, Self.transportType, "SetAVTransportURI",
                       "<CurrentURI>\(Self.escape(uri))</CurrentURI><CurrentURIMetaData>\(Self.escape(didl))</CurrentURIMetaData>")
        guard lifetime.isCurrent else { throw CancellationError() }
        _ = try action(transport, Self.transportType, "Play", "<Speed>1</Speed>")
    }

    func transportState(lifetime: TVCommandLifetime? = nil) throws -> String? {
        let info = try action(transport, Self.transportType, "GetTransportInfo", "", lifetime: lifetime)
        if info.fields["CurrentTransportStatus"] == "ERROR_OCCURRED" { return "ERROR_OCCURRED" }
        return info.fields["CurrentTransportState"]
    }

    func stop(onlyIf uri: String) throws {
        let current = try action(transport, Self.transportType, "GetMediaInfo", "").fields["CurrentURI"]
        guard current == uri else { return }
        _ = try action(transport, Self.transportType, "Stop", "")
    }

    func currentVolume(lifetime: TVCommandLifetime? = nil) throws -> Int {
        let reading = try action(rendering, Self.renderingType, "GetVolume", "<Channel>Master</Channel>",
                                 lifetime: lifetime)
        guard let raw = reading.fields["CurrentVolume"], let value = Int(raw), (0...100).contains(value) else {
            throw TVError.unavailable
        }
        return value
    }

    func volume(_ percent: Int) throws {
        guard (0...100).contains(percent) else { throw TVError.unavailable }
        _ = try action(rendering, Self.renderingType, "SetVolume",
                       "<Channel>Master</Channel><DesiredVolume>\(percent)</DesiredVolume>")
    }

    private func action(_ url: URL, _ type: String, _ name: String, _ arguments: String,
                        lifetime: TVCommandLifetime? = nil) throws -> TVXML {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(type)#\(name)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data("""
        <?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:\(name) xmlns:u="\(type)"><InstanceID>0</InstanceID>\(arguments)</u:\(name)></s:Body></s:Envelope>
        """.utf8)
        return try TVXML.read(Self.request(request, lifetime: lifetime))
    }

    private static func escape(_ source: String) -> String {
        source.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private final class Response: @unchecked Sendable {
        var value: Data?
    }

    private final class DirectRequests: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2
        config.timeoutIntervalForResource = 3
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: DirectRequests(), delegateQueue: nil)
    }()

    private static func request(_ request: URLRequest, lifetime: TVCommandLifetime?) throws -> Data {
        let completion = DispatchSemaphore(value: 0)
        let response = Response()
        let task = session.dataTask(with: request) { data, headers, error in
            defer { completion.signal() }
            guard error == nil, let actual = headers as? HTTPURLResponse, actual.statusCode == 200,
                  actual.url?.host == request.url?.host else { return }
            response.value = data
        }
        if let lifetime { try lifetime.startRead(task) } else { task.resume() }
        defer { lifetime?.finishRead(task) }
        let completed = completion.wait(timeout: .now() + 3)
        guard lifetime?.isCurrent != false else { throw CancellationError() }
        guard completed == .success, let bytes = response.value, bytes.count <= 1_048_576 else {
            task.cancel()
            throw TVError.unavailable
        }
        return bytes
    }
}

enum TVError: LocalizedError {
    case unavailable, encoderMissing

    var errorDescription: String? { descriptionPair.localized }

    var descriptionPair: TVText {
        switch self {
        case .unavailable: TVText("电视音频服务暂不可用。", "TV streaming is temporarily unavailable.")
        case .encoderMissing: TVText("应用缺少电视编码器，请更换完整的超级音箱应用包。", "The TV encoder is missing. Reinstall the complete SuperSpeaker app.")
        }
    }
}

private final class TVXML: NSObject, XMLParserDelegate {
    private(set) var fields: [String: String] = [:]
    private(set) var controls: [String: String] = [:]
    private var text = ""
    private var service: String?
    private var location: String?

    static func read(_ data: Data) throws -> TVXML {
        let interpreter = TVXML()
        let parser = XMLParser(data: data)
        parser.delegate = interpreter
        guard parser.parse(), interpreter.fields["faultcode"] == nil,
              interpreter.fields["errorCode"] == nil else { throw TVError.unavailable }
        return interpreter
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        text = ""
        if elementName == "service" { service = nil; location = nil }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text.append(string) }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.isEmpty { fields[tag] = value }
        if tag == "serviceType" { service = value }
        if tag == "controlURL" { location = value }
        if tag == "service", let service, let location { controls[service] = location }
        text = ""
    }
}

final class TVPCM: @unchecked Sendable {
    /// One producer, one reader per playback. Only a sleeping reader posts a
    /// threshold, so the realtime callback never accumulates wakeups.
    final class Stream: @unchecked Sendable {
        fileprivate let ready = DispatchSemaphore(value: 0)
        fileprivate var wakeAtFrame: Int?
    }

    struct Origin {
        let frame: Int
        let rate: Int
        fileprivate let stream: Stream
    }

    private let lock = NSLock()
    private let rate = 44_100
    private let frames = 44_100 * 45
    private var buffer: UnsafeMutablePointer<Int16>?
    private var stream: Stream?
    private var captureID: ObjectIdentifier?
    private var written = 0
    private var inputRate = 48_000.0
    private var nextInput = 0.0

    var frameCount: Int { lock.withLock { written } }

    deinit { buffer?.deallocate() }

    func bindCapture(_ source: ObjectIdentifier?) {
        lock.withLock { captureID = source }
    }

    func configure(rate: Double) {
        lock.withLock {
            guard (8_000...192_000).contains(rate) else { return }
            if inputRate != rate {
                inputRate = rate
                nextInput = 0
            }
        }
    }

    @discardableResult
    func clear() -> Stream {
        lock.withLock {
            stream?.ready.signal()
            // Allocate and touch the pages only when the TV joins, before
            // enabling capture. The idle panel needs no 45-second PCM ring.
            if buffer == nil {
                buffer = .allocate(capacity: frames * 2)
                buffer?.initialize(repeating: 0, count: frames * 2)
            }
            let next = Stream()
            stream = next
            written = 0
            nextInput = 0
            return next
        }
    }

    func stop(origin: Origin? = nil) {
        lock.withLock {
            if let origin, stream !== origin.stream { return }
            stream?.ready.signal()
            stream = nil
            buffer?.deallocate()
            buffer = nil
            written = 0
        }
    }

    @inline(__always)
    private static func sample(_ value: Float) -> Int16 {
        value.isFinite ? Int16(max(-1, min(1, value)) * 32767) : 0
    }

    func append(_ stereo: UnsafePointer<Float>, frames: Int, source: ObjectIdentifier? = nil) {
        guard frames > 0, lock.try() else { return }
        guard captureID == source, let buffer, let stream else { lock.unlock(); return }
        let capacity = self.frames * 2
        var position = (written % self.frames) * 2
        if inputRate == Double(rate) {
            for index in 0..<(frames * 2) {
                buffer[position] = Self.sample(stereo[index])
                position += 1
                if position == capacity { position = 0 }
            }
            written += frames
        } else {
            let step = inputRate / Double(rate)
            var cursor = nextInput
            var added = 0
            while cursor < Double(frames) {
                let low = Int(cursor)
                let high = min(frames - 1, low + 1)
                let mix = Float(cursor - Double(low))
                let a = low * 2, b = high * 2
                buffer[position] = Self.sample(stereo[a] * (1 - mix) + stereo[b] * mix)
                buffer[position + 1] = Self.sample(stereo[a + 1] * (1 - mix) + stereo[b + 1] * mix)
                position += 2
                if position == capacity { position = 0 }
                added += 1
                cursor += step
            }
            nextInput = cursor - Double(frames)
            written += added
        }
        let wake = stream.wakeAtFrame.map { written >= $0 } ?? false
        if wake { stream.wakeAtFrame = nil }
        lock.unlock()
        if wake { stream.ready.signal() }
    }

    private func wait(_ reader: Stream, for target: Int, until deadline: DispatchTime) -> Bool {
        // Registration and the availability check share the producer lock.
        // Never take that lock while actually sleeping.
        lock.lock()
        guard stream === reader else { lock.unlock(); return false }
        if written >= target { lock.unlock(); return true }
        reader.wakeAtFrame = target
        lock.unlock()
        return reader.ready.wait(timeout: deadline) == .success
    }

    func waitForAnchor(_ reader: Stream, until deadline: DispatchTime) -> Origin? {
        guard wait(reader, for: rate * 3 / 2 + 1, until: deadline) else { return nil }
        return lock.withLock {
            guard stream === reader else { return nil }
            return Origin(frame: written - rate * 3 / 2, rate: rate, stream: reader)
        }
    }

    func bytes(origin: Origin, offset: Int, count: Int) -> Data? {
        guard offset >= 0, count > 0, offset.isMultiple(of: 4), count.isMultiple(of: 4) else { return nil }
        let target = origin.frame + (offset + count) / 4
        guard wait(origin.stream, for: target, until: .distantFuture) else { return nil }
        return lock.withLock {
            guard stream === origin.stream, let buffer else { return nil }
            let start = origin.frame * 4 + offset
            guard start >= max(0, written - frames) * 4 else { return nil }
            let cap = frames * 4
            let base = UnsafeRawPointer(buffer)
            let index = start % cap
            let leading = min(count, cap - index)
            var data = Data(bytes: base + index, count: leading)
            if leading < count { data.append(base.assumingMemoryBound(to: UInt8.self), count: count - leading) }
            return data
        }
    }
}
