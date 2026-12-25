import CoreAudio
import Foundation

/// One per whole-system capture. All HAL calls, bookkeeping and timers run
/// on this queue, never on a render thread or the window's event loop.
final class InputActivityWatch: @unchecked Sendable {
    typealias Register = (AudioObjectID, AudioObjectPropertySelector, DispatchQueue,
                          @escaping AudioObjectPropertyListenerBlock) -> Bool
    typealias Remove = (AudioObjectID, AudioObjectPropertySelector, DispatchQueue,
                        @escaping AudioObjectPropertyListenerBlock) -> Void
    private let queue = DispatchQueue(label: "SuperSpeaker.input-events", qos: .userInitiated)
    private let add: Register
    private let remove: Remove
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private let processList = kAudioHardwarePropertyProcessObjectList
    private let activeInput = kAudioProcessPropertyIsRunningInput
    private var listeners = [AudioObjectID: AudioObjectPropertyListenerBlock]()
    private var scan: ((InputActivityWatch) -> Void)?
    private var timer: DispatchSourceTimer?
    private var scanning = false
    private var invalidated = false
    private var covered = false

    init(add: @escaping Register = { id, selector, queue, handler in
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        return AudioObjectAddPropertyListenerBlock(id, &address, queue, handler) == noErr
    }, remove: @escaping Remove = { id, selector, queue, handler in
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectRemovePropertyListenerBlock(id, &address, queue, handler)
    }) {
        self.add = add
        self.remove = remove
    }

    func start(_ callback: @escaping (InputActivityWatch) -> Void) {
        queue.async { [self] in
            self.scan = callback
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.setEventHandler { [weak self] in self?.begin() }
            timer.resume()
            self.timer = timer
            self.listen(self.system)
            self.begin()
        }
    }

    private func listen(_ id: AudioObjectID) {
        guard listeners[id] == nil else { return }
        let handler: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, !self.invalidated else { return }
            self.invalidated = true
            if !self.scanning { self.timer?.schedule(deadline: .now() + .milliseconds(12)) }
        }
        let selector = id == system ? processList : activeInput
        if add(id, selector, queue, handler) { listeners[id] = handler }
    }

    /// Install before reading active flags. An input can open during the
    /// scan, in which case its event causes one immediate follow-up.
    func follow(_ processes: [AudioObjectID]) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        let wanted = Set(processes).union([system])
        for id in Set(listeners.keys).subtracting(wanted) {
            if let handler = listeners.removeValue(forKey: id) { remove(id, activeInput, queue, handler) }
        }
        for id in wanted where listeners[id] == nil { listen(id) }
        covered = !processes.isEmpty && listeners.count == wanted.count
        return covered
    }

    private func begin() {
        guard !scanning, let scan else { return }
        scanning = true
        invalidated = false
        scan(self)
    }

    /// A missing listener, failed query or expiring exclusion uses the
    /// previous half-second cadence. Stable sessions have a safety recheck.
    func finish(recheckSoon: Bool) {
        queue.async {
            self.scanning = false
            if self.invalidated {
                self.begin()
            } else if !self.covered || recheckSoon {
                self.timer?.schedule(deadline: .now() + .milliseconds(500), leeway: .milliseconds(30))
            } else {
                self.timer?.schedule(deadline: .now() + .seconds(5), leeway: .milliseconds(300))
            }
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.scan = nil
            for (id, block) in self.listeners {
                self.remove(id, id == self.system ? self.processList : self.activeInput, self.queue, block)
            }
            self.listeners.removeAll()
            completion?()
        }
    }
}
