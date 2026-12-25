import Foundation

@main
struct TVBackendChecks {
    static func main() {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--hls" {
            checkHLS(encoder: URL(fileURLWithPath: CommandLine.arguments[2]))
            return
        }
        func expect(_ matches: Bool, _ description: String) {
            guard matches else { fatalError(description) }
        }

        var healthy = TVPlaybackHealth(announcedAt: 0)
        expect(healthy.observe(now: 3, transport: "TRANSITIONING", producing: true, delivering: true) == .connecting,
               "A segment alone does not prove the receiver is playing")
        expect(healthy.observe(now: 5, transport: "PLAYING", producing: true, delivering: true) == .playing,
               "Receiver playback and advancing delivery confirm the route")
        expect(healthy.observe(now: 30, transport: nil, producing: true, delivering: true) == .playing,
               "A single missed transport probe must not flap an active route")
        expect(healthy.observe(now: 32, transport: "PLAYING", producing: true, delivering: true) == .playing,
               "A passing probe clears the failure window")
        expect(healthy.observe(now: 44, transport: "STOPPED", producing: false, delivering: false) == .waitingForAudio,
               "A paused source is not a renderer or encoder failure")
        expect(healthy.observe(now: 50, transport: "STOPPED", producing: true, delivering: false) == .connecting,
               "A resumed source gives the receiver a new recovery window")
        expect(healthy.observe(now: 57, transport: "STOPPED", producing: true, delivering: false) == .connecting,
               "An established session keeps its eight-second recovery window")
        expect(healthy.observe(now: 58, transport: "STOPPED", producing: true, delivering: false) == .failed(offline: false),
               "A stagnant receiver with audio available is a playback failure")
        expect(healthy.observe(now: 60, transport: "PLAYING", producing: true, delivering: true) == .playing,
               "Valid evidence restores the playing state")
        _ = healthy.observe(now: 61, transport: nil, producing: true, delivering: false)
        _ = healthy.observe(now: 64, transport: nil, producing: true, delivering: false)
        expect(healthy.observe(now: 69, transport: nil, producing: true, delivering: false) == .failed(offline: true),
               "Sustained transport failure allows rediscovery")

        var pausedAtStartup = TVPlaybackHealth(announcedAt: 0)
        _ = pausedAtStartup.observe(now: 15, transport: "STOPPED", producing: false, delivering: false)
        expect(pausedAtStartup.observe(now: 75, transport: "STOPPED", producing: true, delivering: false) == .connecting,
               "A listener that resumes after a long initial pause gets a fresh startup window")

        let first = TVCommandLifetime()
        let next = TVCommandLifetime()
        expect(first.isCurrent && next.isCurrent, "Each TV session starts with valid commands")
        first.cancel()
        expect(!first.isCurrent && next.isCurrent, "Stopping one session never invalidates the next session")
        print("TV health: startup, short probe loss, input pause, recovery deadline and session cancellation")

        var stuck = TVPlaybackHealth(announcedAt: 0)
        expect(stuck.observe(now: 2, transport: "STOPPED", producing: true, delivering: true) == .connecting,
               "Prefetch is not active playback")
        expect(stuck.observe(now: 20, transport: "STOPPED", producing: true, delivering: true) == .failed(offline: false),
               "Continued prefetch must not postpone the startup timeout forever")
        var active = TVPlaybackHealth(announcedAt: 0)
        _ = active.observe(now: 2, transport: "PLAYING", producing: true, delivering: true)
        expect(active.probeInterval(visible: true, producing: true, delivering: true) == 6 &&
               active.probeInterval(visible: false, producing: true, delivering: true) == 8,
               "Healthy playback can rely on local delivery signals between probes")
        expect(active.probeInterval(visible: false, producing: true, delivering: false) == 2,
               "Stale delivery restores rapid probes even when the window is hidden")
        _ = active.observe(now: 20, transport: nil, producing: true, delivering: true)
        expect(active.probeInterval(visible: false, producing: true, delivering: true) == 2,
               "Loss of control speeds up probes")
        _ = active.observe(now: 23, transport: nil, producing: true, delivering: true)
        expect(active.observe(now: 28, transport: nil, producing: true, delivering: true) == .failed(offline: false),
               "Persistent loss of control with continuing prefetch is not a confirmed offline device")
        _ = active.observe(now: 40, transport: "PLAYING", producing: false, delivering: false)
        expect(active.probeInterval(visible: true, producing: false, delivering: false) == 12 &&
               active.probeInterval(visible: true, producing: true, delivering: false) == 2,
               "Pause slows probing, fresh input accelerates it")
        expect(active.observe(now: 42, transport: "PAUSED_PLAYBACK", producing: true, delivering: true) == .pausedAtReceiver &&
               active.observe(now: 90, transport: "PAUSED_PLAYBACK", producing: true, delivering: false) == .pausedAtReceiver,
               "A TV remote pause must not time out or be mistaken for playing")
        expect(active.observe(now: 92, transport: nil, producing: true, delivering: true) == .pausedAtReceiver,
               "Prefetch during a missed probe cannot override the TV pause")
        expect(active.observe(now: 95, transport: "PLAYING", producing: true, delivering: true) == .playing,
               "The TV can resume without a new casting command")
        expect(active.observe(now: 96, transport: "ERROR_OCCURRED", producing: true, delivering: true) == .connecting &&
               active.observe(now: 104, transport: "ERROR_OCCURRED", producing: true, delivering: true) == .failed(offline: false),
               "A receiver error overrides segment progress")
        func probes(visible: Bool, requested: Bool, found: Bool) -> Int {
            var cadence = TVDiscoveryCadence()
            var count = 0
            for second in 0..<600 where cadence.shouldCheck(now: Double(second), force: false,
                                                            visible: visible, requested: requested) {
                cadence.record(found: found)
                count += 1
            }
            return count
        }
        let hidden = probes(visible: false, requested: false, found: false)
        let ready = probes(visible: true, requested: false, found: true)
        let absent = probes(visible: true, requested: false, found: false)
        let joining = probes(visible: false, requested: true, found: false)
        expect(hidden == 0 && ready == 40 && absent == 22 && joining == 100,
               "Idle discovery backs off, a requested TV retains rapid rejoin")
        var refresh = TVDiscoveryCadence()
        expect(refresh.shouldCheck(now: 0, force: true, visible: false, requested: false) &&
               refresh.shouldCheck(now: 1, force: true, visible: true, requested: false),
               "Manual refresh bypasses the idle cooldown")
        print("TV discovery per 600 simulated seconds: hidden \(hidden), ready \(ready), offline \(absent), requested \(joining)")
        checkPCM()
        checkFraming()
        if CommandLine.arguments.count == 3 {
            checkRenderer(endpoint: URL(string: CommandLine.arguments[1])!,
                          markers: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
        }
    }

    static func checkPCM() {
        let pcm = TVPCM()
        pcm.configure(rate: 44_100)
        let reader = pcm.clear()
        let values = (0..<(2 * 44_100 * 2)).map { [Float(2), -2, .nan, 0.5][$0 % 4] }
        values.withUnsafeBufferPointer { pcm.append($0.baseAddress!, frames: $0.count / 2) }
        let origin = pcm.waitForAnchor(reader, until: .now())!
        precondition(origin.frame == 22_050)
        let data = pcm.bytes(origin: origin, offset: 0, count: 8)!
        precondition(data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } == [32767, -32767, 0, 16383])
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            precondition(pcm.bytes(origin: origin, offset: 66_150 * 4, count: 8192) == nil)
            finished.signal()
        }
        precondition(finished.wait(timeout: .now() + 0.04) == .timedOut)
        let fresh = pcm.clear()
        precondition(finished.wait(timeout: .now() + 1) == .success)
        pcm.stop(origin: origin)
        pcm.configure(rate: 48_000)
        let tone = [Float](repeating: 0.25, count: 96_000 * 2)
        tone.withUnsafeBufferPointer { pcm.append($0.baseAddress!, frames: 96_000) }
        let resampled = pcm.waitForAnchor(fresh, until: .now())!
        precondition(abs(resampled.frame - 22_050) <= 1)
        precondition(pcm.bytes(origin: origin, offset: 0, count: 8) == nil)
        pcm.stop()
        precondition(pcm.frameCount == 0)
        // Cross-fade and immediate re-start may still deliver blocks from the
        // previous IOProc. Those frames cannot enter the new TV playlist.
        let old = NSObject()
        let new = NSObject()
        pcm.configure(rate: 44_100)
        pcm.bindCapture(ObjectIdentifier(old))
        pcm.bindCapture(nil)
        let next = pcm.clear()
        let priorSamples = [Float](repeating: -0.5, count: 1024)
        func lateBlock() {
            priorSamples.withUnsafeBufferPointer {
                pcm.append($0.baseAddress!, frames: 512, source: ObjectIdentifier(old))
            }
        }
        lateBlock()
        pcm.bindCapture(ObjectIdentifier(new))
        lateBlock()
        precondition(pcm.frameCount == 0)
        tone.withUnsafeBufferPointer { pcm.append($0.baseAddress!, frames: 96_000, source: ObjectIdentifier(new)) }
        lateBlock()
        precondition(pcm.frameCount == 96_000)
        let nextOrigin = pcm.waitForAnchor(next, until: .now())!
        let first = pcm.bytes(origin: nextOrigin, offset: 0, count: 8192)!
        precondition(first.withUnsafeBytes { $0.bindMemory(to: Int16.self).allSatisfy { $0 == 8191 } })
        pcm.stop()
        print("TV PCM: stereo clipping, sample conversion, blocking pause, stop/restart, stale readers")
    }

    static func checkFraming() {
        let put = "PUT /piece.ts HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n0\r\n"
        let get = "GET /live.m3u8 HTTP/1.1\r\nConnection: close\r\n\r\n"
        let partial = try! HLSHTTPRequest(Data(put.utf8))!
        precondition(partial.body == nil)
        let first = try! HLSHTTPRequest(Data((put + "\r\n" + get).utf8))!
        precondition(first.body == Data("abc".utf8) && first.keepAlive)
        let next = try! HLSHTTPRequest(first.remainder)!
        precondition(next.path == "/live.m3u8" && !next.keepAlive && next.remainder.isEmpty)
        for header in ["Content-Length: -5", "Content-Length: 5\r\nTransfer-Encoding: chunked",
                       "Content-Length: 5000000", "Content-Length: 5\r\nContent-Length: 8"] {
            do {
                _ = try HLSHTTPRequest(Data("PUT /x HTTP/1.1\r\n\(header)\r\n\r\n".utf8))
                fatalError("Ambiguous or invalid HTTP body framing was accepted")
            } catch {}
        }
        print("HLS framing: fragmented terminator, pipelining, explicit close and invalid lengths")
    }

    static func checkHLS(encoder: URL) {
        let queue = DispatchQueue(label: "TVBackendChecks.loopback")
        let pcm = TVPCM()
        pcm.configure(rate: 44_100)
        let reader = pcm.clear()
        let audio = (0..<44_100).flatMap { index -> [Float] in
            let sample = Float(sin(Double(index) * 0.05) * 0.05)
            return [sample, sample]
        }
        func feed(_ seconds: Int) {
            for _ in 0..<seconds {
                audio.withUnsafeBufferPointer { pcm.append($0.baseAddress!, frames: 44_100) }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        feed(2)
        let origin = pcm.waitForAnchor(reader, until: .now())!
        let server = try! TVHLS(pcm: pcm, origin: origin, television: "127.0.0.1", queue: queue, encoderURL: encoder)
        defer { server.stop(); queue.sync {} }
        let ready = DispatchSemaphore(value: 0)
        var address: String?
        server.start(encoderFailed: { fatalError("HLS encoder exited during loopback test") }) { result in
            address = try! result.get()
            ready.signal()
        }
        feed(4)
        precondition(ready.wait(timeout: .now() + 15) == .success)
        func respond(_ message: String) { FileHandle.standardOutput.write(Data((message + "\n").utf8)) }
        respond(address!)
        while let line = readLine() {
            if line == "stop" { break }
            if line == "feed" { feed(5) }
            respond("producing=\(server.isProducing) delivering=\(server.isDelivering)")
        }
    }

    static func checkRenderer(endpoint: URL, markers: URL) {
        let renderer = TVRenderer(host: "127.0.0.1", transport: endpoint, rendering: endpoint)
        let received = markers.appendingPathComponent("set-uri-received")
        let released = markers.appendingPathComponent("release-set-uri")
        let lifetime = TVCommandLifetime()
        DispatchQueue.global().async {
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            while !FileManager.default.fileExists(atPath: received.path),
                  ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            lifetime.cancel()
            try? Data().write(to: released)
        }
        do {
            try renderer.play("http://127.0.0.1/cancelled", lifetime: lifetime)
            fatalError("A cancelled request must never reach Play")
        } catch is CancellationError {
            // The first command was already on the wire when cancellation happened.
        } catch {
            fatalError("Expected cancellation after SetAVTransportURI, received \(error)")
        }
        do {
            try renderer.stop(onlyIf: "http://127.0.0.1/previous")
            try renderer.play("http://127.0.0.1/next", lifetime: TVCommandLifetime())
            try renderer.stop(onlyIf: "http://127.0.0.1/next")
            let response = try renderer.transportState()
            precondition(response == "PLAYING")
            try renderer.volume(41)
            let level = try renderer.currentVolume()
            precondition(level == 41)
        } catch {
            fatalError("Could not exercise ownership and fresh playback: \(error)")
        }
        for bad in [-1, 101] {
            do {
                try renderer.volume(bad)
                fatalError("An out-of-range volume reached the receiver")
            } catch {}
        }
        do {
            _ = try renderer.currentVolume()
            fatalError("An invalid renderer volume was accepted")
        } catch {}
        let pending = TVCommandLifetime()
        let request = markers.appendingPathComponent("probe-received")
        let unblock = markers.appendingPathComponent("release-probe")
        DispatchQueue.global().async {
            let deadline = ProcessInfo.processInfo.systemUptime + 2
            while !FileManager.default.fileExists(atPath: request.path),
                  ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            pending.cancel()
        }
        do {
            _ = try renderer.transportState(lifetime: pending)
            fatalError("An in-flight read survived cancellation")
        } catch is CancellationError {
            try! Data().write(to: unblock)
        } catch { fatalError("A cancelled read returned \(error)") }
        let nextState = try! renderer.transportState(lifetime: TVCommandLifetime())
        precondition(nextState == "PLAYING")
        let reportedError = try! renderer.transportState()
        precondition(reportedError == "ERROR_OCCURRED")
        let redirected = endpoint.deletingLastPathComponent().appendingPathComponent("redirect")
        let moved = TVRenderer(host: "127.0.0.1", transport: redirected, rendering: redirected)
        do {
            _ = try moved.transportState()
            fatalError("Unexpected DLNA redirect followed")
        } catch {}
    }
}
