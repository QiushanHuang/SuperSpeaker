import Foundation

enum OutputKind: String, Codable, Sendable {
    case mac, bluetooth, airplay, television, other
}

enum Room: String, CaseIterable, Codable, Sendable {
    case mac, portable, sound, airport, television

    var id: String { "room/" + rawValue }

    var name: String {
        switch self {
        case .mac: L("Mac 内置扬声器", "Mac Speakers")
        case .portable: L("蓝牙音箱", "Bluetooth Speaker")
        case .sound: L("AirPlay 音箱", "AirPlay Speaker")
        case .airport: "AirPort Express"
        case .television: L("DLNA 电视", "DLNA TV")
        }
    }

    var kind: OutputKind {
        switch self {
        case .mac: .mac
        case .portable: .bluetooth
        case .sound, .airport: .airplay
        case .television: .television
        }
    }

    var transport: String {
        switch self {
        case .mac: L("内置扬声器", "Built-in")
        case .portable: L("蓝牙", "Bluetooth")
        case .sound: "AirPlay 2"
        case .airport: "AirPlay"
        case .television: "DLNA"
        }
    }

    var offlineHint: String {
        switch self {
        case .mac: L("检查 Mac 的音频输出", "Check your Mac’s audio output.")
        case .portable: L("打开音箱并连接 Mac 蓝牙", "Turn on the speaker and connect it to this Mac.")
        case .sound, .airport: L("确认音箱已开机并连接家庭局域网", "Check power and local network access.")
        case .television: L("唤醒电视并确认已连接家庭局域网", "Wake the TV and check its network connection.")
        }
    }

}

/// Device names are local preferences. Unpinned devices keep their engine IDs.
struct HomeProfile {
    static let current: HomeProfile = {
        let defaults = UserDefaults.standard
        return HomeProfile(portable: defaults.string(forKey: "PortableName"),
                           sound: defaults.string(forKey: "AirPlayName"),
                           airport: defaults.string(forKey: "AirPortName"),
                           television: defaults.string(forKey: "TVName"),
                           address: defaults.string(forKey: "TVAddress"))
    }()

    let address: String?
    private let labels: [Room: String]

    init(portable: String? = nil, sound: String? = nil, airport: String? = nil,
         television: String? = nil, address: String? = nil) {
        self.address = address.flatMap(Self.privateIPv4)
        let names: [Room: String?] = [.portable: portable, .sound: sound, .airport: airport,
                                     .television: self.address == nil ? nil : television]
        labels = names.compactMapValues { name in
            guard let text = name?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
    }

    var rooms: [Room] {
        Room.allCases.filter { $0 == .mac || labels[$0] != nil || ($0 == .television && address != nil) }
    }

    func name(_ room: Room) -> String { labels[room] ?? room.name }

    func match(_ name: String, kind: OutputKind) -> Room? {
        if kind == .mac { return .mac }
        return Room.allCases.first { room in
            guard let label = labels[room], room.kind == kind || (room == .television && kind == .airplay)
            else { return false }
            return label.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    private static func privateIPv4(_ text: String) -> String? {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        let bytes = fields.compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map({ String($0) }).joined(separator: ".") == text else { return nil }
        let isPrivate = bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
            (bytes[0] == 192 && bytes[1] == 168)
        return isPrivate ? text : nil
    }
}

enum SpeakerPhase: String, Encodable, Equatable {
    case offline, ready, connecting, active, interrupted
}

struct Speaker: Encodable, Equatable {
    var id: String
    let name: String
    let kind: OutputKind
    let available: Bool
    var phase: SpeakerPhase = .ready
    var volume: Int?
    var volumeAdjustable = true
    var transport = ""
    var detail = ""
    var room: Room?
    var sync: SpeakerSync?
    var engineKey: String?
    var systemMuted = false
    var lowSystemVolume: Int?
    var outputSignal: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, available, phase, volume, volumeAdjustable, transport, detail, room, sync
        case systemMuted, lowSystemVolume, outputSignal
    }
}

struct SpeakerSync: Encodable, Equatable {
    let value: Int
    let minimum: Int
    let maximum: Int
}

enum Household {
    static func complete(_ detected: [Speaker], home: HomeProfile = .current) -> [Speaker] {
        var detected = detected.map { device in
            var device = device
            device.room = device.room ?? home.match(device.name, kind: device.kind)
            return device
        }
        var result: [Speaker] = []
        for room in Room.allCases where home.rooms.contains(room) || detected.contains(where: { $0.room == room }) {
            if let index = detected.firstIndex(where: { $0.room == room && $0.available })
                ?? detected.firstIndex(where: { $0.room == room }) {
                var matched = detected.remove(at: index)
                matched.id = room.id
                result.append(matched)
            } else {
                result.append(Speaker(
                    id: room.id, name: home.name(room), kind: room.kind, available: false,
                    phase: .offline, transport: room.transport, detail: room.offlineHint, room: room
                ))
            }
        }
        return result + detected.map { device in
            var device = device
            device.room = nil
            return device
        }
    }
}

struct RouteAttempts {
    private struct Attempt {
        let engineKey: String?
        let started: TimeInterval
    }

    private var pending: [String: Attempt] = [:]

    mutating func begin(_ speakers: [Speaker], at now: TimeInterval) {
        for speaker in speakers {
            pending[speaker.id] = Attempt(engineKey: speaker.engineKey, started: now)
        }
    }

    mutating func joining(in speakers: [Speaker], target: Set<String>) -> [Speaker] {
        let available = speakers.filter { $0.available && target.contains($0.id) }
        let availableIDs = Set(available.map(\.id))
        pending = pending.filter { availableIDs.contains($0.key) }
        return available.filter { speaker in
            guard let attempt = pending[speaker.id] else { return true }
            return attempt.engineKey != speaker.engineKey
        }
    }

    func expired(_ id: String, now: TimeInterval) -> Bool {
        pending[id].map { now - $0.started >= 15 } ?? false
    }
}

struct PanelSource: Encodable, Equatable {
    let id: String
    let name: String
    var available = true
}

enum PanelSession: String, Encodable {
    case idle, starting, waiting, playing, partial, interrupted
}

struct PanelSnapshot: Encodable, Equatable {
    let sourceID: String
    let sources: [PanelSource]
    let speakers: [Speaker]
    let target: [String]
    let session: PanelSession
    let summary: String
    let hint: String
    let issues: [String]
    let diagnostics: [String]
    let canStop: Bool
    let needsNetwork: Bool
    var inputSignal = false
}
