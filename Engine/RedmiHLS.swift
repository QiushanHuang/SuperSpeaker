import Foundation
import Network
import os
import Synchronization

private let hlsLog = Logger(subsystem: "io.github.qiushanhuang.superspeaker", category: "hls")

/// Supplies the TV with valid, continuously renewed AAC/MPEG-TS segments.
final class TVHLS {
    private let playback: NWListener
    private let upload: NWListener
    private let queue: DispatchQueue
    private let feedQueue = DispatchQueue(label: "SuperSpeaker.HLSFeed", qos: .userInitiated)
    private let closed = Atomic<Bool>(false)
    private let lastProgress = Atomic<UInt64>(0)
    private let lastProduced = Atomic<UInt64>(0)
    private let pcm: TVPCM
    private let origin: TVPCM.Origin
    private let television: String
    private let address: String
    private let route = "/" + UUID().uuidString + "/"
    private let executable: URL
    private var ready: ((Result<String, Error>) -> Void)?
    private var encoderFailed: (() -> Void)?
    private var encoder: Process?
    private final class Client {
        let connection: NWConnection
        let isUpload: Bool
        let timeout: DispatchSourceTimer
        var input = Data()
        var continued = false
        var reusable = false

        init(_ connection: NWConnection, isUpload: Bool, queue: DispatchQueue) {
            self.connection = connection
            self.isUpload = isUpload
            timeout = DispatchSource.makeTimerSource(queue: queue)
        }
    }

    private var connections: [ObjectIdentifier: Client] = [:]
    private var files: [String: Data] = [:]
    private var segments: [String] = []
    private var newestDelivered = -1

    init(pcm: TVPCM, origin: TVPCM.Origin, television: String, queue: DispatchQueue,
         encoderURL: URL? = nil) throws {
        self.pcm = pcm
        self.origin = origin
        self.television = television
        self.queue = queue
        self.address = try TVNetwork.addressFacing(television)
        let executable = encoderURL ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw TVError.encoderMissing
        }
        self.executable = executable
        let listening = NWParameters.tcp
        listening.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: .any)
        playback = try NWListener(using: listening)
        let receiving = NWParameters.tcp
        receiving.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        upload = try NWListener(using: receiving)
    }

    var isDelivering: Bool {
        isRecent(lastProgress.load(ordering: .relaxed))
    }

    var isProducing: Bool {
        isRecent(lastProduced.load(ordering: .relaxed))
    }

    private func isRecent(_ last: UInt64) -> Bool {
        return last != 0 && DispatchTime.now().uptimeNanoseconds - last < 10_000_000_000
    }

    func start(encoderFailed: @escaping () -> Void, ready: @escaping (Result<String, Error>) -> Void) {
        queue.async { self.startOnQueue(encoderFailed: encoderFailed, ready: ready) }
    }

    private func startOnQueue(encoderFailed: @escaping () -> Void, ready: @escaping (Result<String, Error>) -> Void) {
        guard !closed.load(ordering: .acquiring) else { return }
        self.ready = ready
        self.encoderFailed = encoderFailed
        for listener in [playback, upload] {
            let isUpload = listener === upload
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: self.startEncoder()
                case .failed(let error): self.reportFailure(error)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { connection.cancel(); return }
                self.accept(connection, isUpload: isUpload)
            }
            listener.start(queue: queue)
        }
        queue.asyncAfter(deadline: .now() + 12) { [weak self] in
            self?.finish(.failure(TVError.unavailable))
        }
    }

    private func startEncoder() {
        guard encoder == nil, !closed.load(ordering: .acquiring),
              let ingestPort = upload.port, ingestPort.rawValue > 0,
              let playbackPort = playback.port, playbackPort.rawValue > 0 else { return }
        let target = "http://127.0.0.1:\(ingestPort.rawValue)\(route)"
        let process = Process()
        let input = Pipe()
        process.executableURL = executable
        process.arguments = [
            "-hide_banner", "-loglevel", "error", "-f", "s16le", "-ar", String(origin.rate), "-ac", "2",
            "-probesize", "4096", "-analyzeduration", "0", "-i", "pipe:0", "-map", "0:a",
            "-c:a", "aac", "-b:a", "96k", "-f", "hls", "-hls_time", "1", "-hls_list_size", "5",
            "-hls_flags", "omit_endlist+independent_segments", "-method", "PUT", "-http_persistent", "1",
            "-hls_segment_filename", target + "piece%06d.ts", target + "live.m3u8"
        ]
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            guard let self, !self.closed.load(ordering: .acquiring) else { return }
            self.queue.async { self.reportFailure(TVError.unavailable) }
        }
        do { try process.run() } catch { reportFailure(error); return }
        encoder = process
        let handle = input.fileHandleForWriting
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
        feedQueue.async { [weak self] in
            self?.feed(handle)
        }
    }

    private func feed(_ handle: FileHandle) {
        defer { try? handle.close() }
        var offset = 0
        while !closed.load(ordering: .acquiring) {
            guard let data = pcm.bytes(origin: origin, offset: offset, count: 8_192) else { break }
            guard !closed.load(ordering: .acquiring) else { break }
            do { try handle.write(contentsOf: data) } catch { break }
            offset += data.count
        }
    }

    func stop() {
        guard !closed.exchange(true, ordering: .acquiringAndReleasing) else { return }
        pcm.stop(origin: origin)
        queue.async {
            self.playback.cancel()
            self.upload.cancel()
            self.ready = nil
            self.encoderFailed = nil
            for client in self.connections.values {
                client.timeout.cancel()
                client.connection.cancel()
            }
            self.connections.removeAll()
            self.files.removeAll()
            self.segments.removeAll()
            if self.encoder?.isRunning == true { self.encoder?.terminate() }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let ready else { return }
        self.ready = nil
        ready(result)
    }

    private func reportFailure(_ error: Error) {
        guard !closed.load(ordering: .acquiring) else { return }
        if ready != nil {
            finish(.failure(error))
        } else {
            encoderFailed?()
        }
        encoderFailed = nil
    }

    private func accept(_ connection: NWConnection, isUpload: Bool) {
        let peer = isUpload ? "127.0.0.1" : television
        // Keep admission independent so idle TV sockets cannot starve FFmpeg.
        guard !closed.load(ordering: .acquiring), case .hostPort(let host, _) = connection.endpoint,
              host == NWEndpoint.Host(peer),
              connections.values.lazy.filter({ $0.isUpload == isUpload }).count < (isUpload ? 4 : 12)
        else { connection.cancel(); return }
        let client = Client(connection, isUpload: isUpload, queue: queue)
        connections[ObjectIdentifier(connection)] = client
        connection.stateUpdateHandler = { [weak self, weak client] state in
            guard let client else { return }
            switch state {
            case .failed, .cancelled: self?.disconnect(client)
            default: break
            }
        }
        client.timeout.setEventHandler { [weak self, weak client] in
            if let client { self?.disconnect(client) }
        }
        client.timeout.schedule(deadline: .now() + 10, leeway: .seconds(1))
        client.timeout.activate()
        connection.start(queue: queue)
        receive(client)
    }

    private func disconnect(_ client: Client) {
        guard connections.removeValue(forKey: ObjectIdentifier(client.connection)) != nil else { return }
        client.timeout.cancel()
        client.connection.cancel()
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
            [weak self, weak client] bytes, _, eof, error in
            guard let self, let client else { return }
            guard !self.closed.load(ordering: .acquiring), error == nil, let bytes, !bytes.isEmpty
            else { self.disconnect(client); return }
            if client.isUpload && client.input.isEmpty {
                client.timeout.schedule(deadline: .now() + 10, leeway: .seconds(1))
            }
            client.input.append(bytes)
            self.handle(client, eof: eof)
        }
    }

    private func handle(_ client: Client, eof: Bool) {
        let request: HLSHTTPRequest
        do {
            guard let parsed = try HLSHTTPRequest(client.input) else {
                if eof { disconnect(client) } else { receive(client) }
                return
            }
            request = parsed
        } catch {
            disconnect(client)
            return
        }
        guard request.path.hasPrefix(route) else { reply(client, status: "404 Not Found"); return }
        let key = String(request.path.dropFirst(route.count))
        guard let body = request.body else {
            guard !eof, client.isUpload, request.method == "PUT" else { disconnect(client); return }
            if !client.continued, request.headers["expect"]?.lowercased() == "100-continue" {
                client.continued = true
                client.connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8),
                                       completion: .contentProcessed { [weak self, weak client] error in
                    guard let self, let client else { return }
                    if error == nil { self.receive(client) } else { self.disconnect(client) }
                })
            } else { receive(client) }
            return
        }
        client.input = request.remainder
        if client.isUpload && request.method == "PUT" {
            client.reusable = request.keepAlive && !eof
            store(key: key, body: body)
            reply(client, status: "201 Created")
        } else if !client.isUpload && ["GET", "HEAD"].contains(request.method), let media = files[key] {
            client.reusable = request.keepAlive && !eof
            replyMedia(client, key: key, media: media, request: request)
        } else {
            reply(client, status: "404 Not Found")
        }
    }

    private func store(key: String, body: Data) {
        if key.hasPrefix("piece"), key.hasSuffix(".ts"), !key.contains("/") {
            guard !body.isEmpty, files[key] == nil else { return }
            files[key] = body
            segments.append(key)
            lastProduced.store(DispatchTime.now().uptimeNanoseconds, ordering: .relaxed)
            while segments.count > 14 {
                files.removeValue(forKey: segments.removeFirst())
            }
        } else if key == "live.m3u8", !body.isEmpty {
            files[key] = body
            if segments.count >= 3, let port = playback.port {
                finish(.success("http://\(address):\(port.rawValue)\(route)live.m3u8"))
            }
        }
    }

    private func replyMedia(_ connection: Client, key: String, media: Data, request: HLSHTTPRequest) {
        let mime = key.hasSuffix(".m3u8") ? "application/vnd.apple.mpegurl" : "video/mp2t"
        let segment = key.hasPrefix("piece") && key.hasSuffix(".ts")
            ? Int(key.dropFirst(5).dropLast(3)) : nil
        let delivered = { [weak self] in
            if request.method == "GET", let segment { self?.noteDelivery(segment) }
        }
        if let range = request.headers["range"], range.hasPrefix("bytes=") {
            let positions = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            guard positions.count == 2, let start = Int(positions[0]),
                  (0..<media.count).contains(start) else {
                reply(connection, status: "416 Range Not Satisfiable")
                return
            }
            let end = min(media.count - 1, Int(positions[1]) ?? media.count - 1)
            guard end >= start else { reply(connection, status: "416 Range Not Satisfiable"); return }
            reply(connection, status: "206 Partial Content", type: mime,
                  extra: "Content-Range: bytes \(start)-\(end)/\(media.count)\r\n",
                  body: media.subdata(in: start..<(end + 1)), head: request.method == "HEAD", delivered: delivered)
        } else {
            reply(connection, type: mime, body: media, head: request.method == "HEAD", delivered: delivered)
        }
    }

    private func noteDelivery(_ segment: Int) {
        guard segment > newestDelivered else { return }
        let started = newestDelivered < 0
        newestDelivered = segment
        lastProgress.store(DispatchTime.now().uptimeNanoseconds, ordering: .relaxed)
        if started || segment.isMultiple(of: 10) {
            hlsLog.notice("Redmi received audio segment \(segment)")
        }
    }

    private func reply(_ client: Client, status: String = "200 OK",
                       type: String = "application/octet-stream", extra: String = "",
                       body: Data = Data(), head: Bool = false, delivered: (() -> Void)? = nil) {
        var response = Data("""
        HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\nConnection: \(client.reusable ? "keep-alive" : "close")\r\n\(extra)\r\n
        """.utf8)
        if !head { response.append(body) }
        client.connection.send(content: response, completion: .contentProcessed { [weak self, weak client] error in
            guard let self, let client else { return }
            guard error == nil, !self.closed.load(ordering: .acquiring) else { self.disconnect(client); return }
            delivered?()
            guard client.reusable else { self.disconnect(client); return }
            client.continued = false
            client.reusable = false
            // Bound all idle TV clients and partial uploads. FFmpeg keeps one
            // idle upload socket per stream across arbitrarily long pauses.
            let paused = client.isUpload && client.input.isEmpty
            client.timeout.schedule(deadline: paused ? .distantFuture : .now() + 15, leeway: .seconds(1))
            if client.input.isEmpty { self.receive(client) }
            else { self.handle(client, eof: false) }
        })
    }
}

/// One HTTP message. Never consume the next request on a persistent socket.
/// An incomplete header yields nil, an incomplete PUT has a nil body, and
/// malformed framing closes the connection.
struct HLSHTTPRequest {
    let method: String
    let path: String
    private(set) var headers: [String: String] = [:]
    private(set) var body: Data?
    private(set) var remainder = Data()
    let keepAlive: Bool

    init?(_ data: Data) throws {
        guard data.count <= 524_288 else { throw TVError.unavailable }
        let crlf = Data("\r\n".utf8)
        guard let divider = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 16_384 { throw TVError.unavailable }
            return nil
        }
        guard divider.lowerBound <= 16_384,
              let text = String(data: data[..<divider.lowerBound], encoding: .utf8)
        else { throw TVError.unavailable }
        let lines = text.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").split(separator: " ")
        guard first.count == 3, first[2] == "HTTP/1.1" || first[2] == "HTTP/1.0"
        else { throw TVError.unavailable }
        method = String(first[0])
        path = String(first[1])
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw TVError.unavailable }
            let name = String(line[..<colon]).lowercased()
            if (name == "content-length" || name == "transfer-encoding"), headers[name] != nil {
                throw TVError.unavailable
            }
            headers[name] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        let preferences = headers["connection"]?.lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        keepAlive = !preferences.contains("close") && (first[2] == "HTTP/1.1" || preferences.contains("keep-alive"))
        var cursor = divider.upperBound
        if let coding = headers["transfer-encoding"] {
            guard method == "PUT", coding.lowercased() == "chunked", headers["content-length"] == nil
            else { throw TVError.unavailable }
            var all = Data()
            while true {
                guard let boundary = data.range(of: crlf, in: cursor..<data.endIndex) else { return }
                guard let line = String(data: data[cursor..<boundary.lowerBound], encoding: .ascii),
                      let raw = line.split(separator: ";", omittingEmptySubsequences: false).first,
                      raw.allSatisfy({ $0.isHexDigit }), let amount = Int(raw, radix: 16),
                      (0...524_288).contains(amount) else { throw TVError.unavailable }
                let next = boundary.upperBound + amount
                guard next + 2 <= data.endIndex else { return }
                guard data[next] == 13, data[next + 1] == 10 else { throw TVError.unavailable }
                cursor = next + 2
                if amount == 0 { body = all; break }
                all.append(data[boundary.upperBound..<next])
            }
        } else {
            let raw = headers["content-length"] ?? (method == "PUT" ? "" : "0")
            guard let length = Int(raw), (0...524_288).contains(length),
                  method == "PUT" || length == 0 else { throw TVError.unavailable }
            guard data.endIndex - cursor >= length else { return }
            body = Data(data[cursor..<(cursor + length)])
            cursor += length
        }
        if cursor < data.endIndex { remainder = Data(data[cursor...]) }
    }
}

enum TVNetwork {
    static func addressFacing(_ host: String) throws -> String {
        let socketID = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketID >= 0 else { throw TVError.unavailable }
        defer { close(socketID) }
        var remote = sockaddr_in()
        remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        remote.sin_family = sa_family_t(AF_INET)
        remote.sin_port = UInt16(49152).bigEndian
        guard inet_pton(AF_INET, host, &remote.sin_addr) == 1 else { throw TVError.unavailable }
        let connected = withUnsafePointer(to: &remote) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socketID, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { throw TVError.unavailable }
        var local = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let found = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socketID, $0, &size) }
        }
        guard found == 0 else { throw TVError.unavailable }
        var name = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &local.sin_addr, &name, socklen_t(name.count)) != nil else { throw TVError.unavailable }
        return String(cString: name)
    }
}
