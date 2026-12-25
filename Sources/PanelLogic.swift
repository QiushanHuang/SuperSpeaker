import Foundation

enum RouteIntent {
    /// Records when a user's action is explicitly directed at a receiver
    /// which another sender has taken. Ordinary background joins never reclaim.
    static func reclaim(id: String, previous: Set<String>, retry: Bool, starting: Bool) -> Bool {
        starting || retry || !previous.contains(id)
    }
}

extension SpeakerSync {
    func parse(_ text: String) -> Int? {
        let normalized = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "−", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(normalized), (minimum...maximum).contains(value) else { return nil }
        return value
    }

    func step(_ text: String, by amount: Int) -> Int {
        min(maximum, max(minimum, (parse(text) ?? value) + amount))
    }
}

/// Group and source edits are staged. Hardware reports can never apply a draft.
struct RouteDraft: Equatable {
    var source: String
    var selected: Set<String>

    init(_ state: PanelSnapshot) {
        source = state.sourceID
        selected = Set(state.target)
    }

    func changed(from state: PanelSnapshot) -> Bool {
        source != state.sourceID || selected != Set(state.target)
    }

    func online(in state: PanelSnapshot) -> Int {
        state.speakers.filter { $0.available && selected.contains($0.id) }.count
    }

    func canApply(to state: PanelSnapshot) -> Bool {
        guard state.session != .starting, online(in: state) > 0,
              state.sources.contains(where: { $0.available && $0.id == source }) else { return false }
        if !state.canStop || changed(from: state) || state.session == .interrupted { return true }
        return state.speakers.contains { selected.contains($0.id) && $0.available && $0.phase == .interrupted }
    }

    mutating func toggle(_ id: String) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }

    mutating func reconcile(previous: PanelSnapshot, current: PanelSnapshot) {
        if source == previous.sourceID { source = current.sourceID }
        if selected == Set(previous.target) { selected = Set(current.target) }
        // All five household IDs and saved offline devices have placeholders.
        // Discard a vanished, never-applied accessory that the engine can't route.
        selected.formIntersection(current.speakers.map(\.id))
    }
}

/// Local feedback follows the pointer. Preview writes are bounded and the last
/// unsent value is committed at mouse-up, even during the throttle interval.
struct VolumeGesture {
    private(set) var previewValue: Int?
    private var lastSent: Int?
    private var lastWrite = -Double.infinity

    mutating func preview(_ value: Int, at now: TimeInterval, slow: Bool) -> Int? {
        previewValue = value
        guard !slow, lastSent != value, now - lastWrite >= 0.1 else { return nil }
        lastWrite = now
        lastSent = value
        return value
    }

    mutating func finish() -> Int? {
        defer { self = VolumeGesture() }
        return previewValue == lastSent ? nil : previewValue
    }
}

/// A small hold bridges musical rests and refresh jitter. A historic nonzero
/// session flag alone cannot indicate a currently active audio signal.
struct SignalWindow {
    private var lastSound = -Double.infinity

    mutating func observe(peak: Float, time: TimeInterval) -> Bool {
        if peak.isFinite && peak > 0.00001 { lastSound = time }
        return time - lastSound < 2.5
    }
}

enum PanelCadence {
    static func interval(visible: Bool, streaming: Bool, television: Bool,
                         discovering: Bool) -> TimeInterval? {
        if streaming && visible { return 1 }
        if television { return 2 }
        if visible && discovering { return 6 }
        return nil
    }
}
