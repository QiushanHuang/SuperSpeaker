import Foundation

struct AirPlaySyncBalance {
    let senderWait: Double
    let referenceWait: Double
    let receiverWaits: [String: Double]

    init(groupWait: Double, rawOffsets: [String: Double]) {
        // The sender accepts only physical waits. Normalize them without
        // losing a receiver's signed adjustment relative to the reference.
        let bias = max(0, -(rawOffsets.values.min() ?? 0))
        senderWait = max(0, groupWait - bias)
        referenceWait = max(0, bias - groupWait)
        receiverWaits = rawOffsets.mapValues { $0 + bias }
    }
}
