import Foundation
import CoreAudio

@main
struct InputWatchChecks {
    static func main() {
        let state = Probe()
        let watch = InputActivityWatch(
            add: { object, selector, _, handler in
                if object == 14 { return false }
                state.handlers[object] = handler
                state.registrations += 1
                return true
            },
            remove: { object, _, _, _ in
                state.handlers[object] = nil
                state.removals += 1
            }
        )
        watch.start { events in
            let serial = state.steps
            state.steps += 1
            switch serial {
            case 0:
                precondition(events.follow([10, 11, 12]))
                precondition(state.handlers.count == 4)
                precondition(events.follow([11, 10, 12]))
                precondition(state.registrations == 4)
                var property = AudioObjectPropertyAddress()
                for _ in 0..<50 { state.handlers[10]?(1, &property) }
                events.finish(recheckSoon: false)
            case 1:
                precondition(!events.follow([12, 14]))
                precondition(state.removals == 2)
                events.finish(recheckSoon: true)
            case 2:
                precondition(events.follow([12, 13]))
                precondition(state.registrations == 5)
                events.finish(recheckSoon: false)
                events.stop {
                    precondition(state.handlers.isEmpty && state.removals == 5)
                    print("Input watch: reused subscriptions, coalesced burst, fast fallback and cleanup passed")
                    exit(0)
                }
            default: fatalError("event burst was not coalesced")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { fatalError("notification or fallback missing") }
        dispatchMain()
    }
}

private final class Probe: @unchecked Sendable {
    var handlers = [AudioObjectID: AudioObjectPropertyListenerBlock]()
    var registrations = 0
    var removals = 0
    var steps = 0
}
