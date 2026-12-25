import Foundation

@main
struct AirPlaySyncChecks {
    static func main() {
        func verify(_ condition: Bool, _ message: String) {
            if !condition {
                FileHandle.standardError.write(Data("FAIL \(message)\n".utf8))
                exit(1)
            }
        }

        let televisionGroup = AirPlaySyncBalance(groupWait: 4_000, rawOffsets: ["sound": -110, "airport": 20])
        verify(televisionGroup.senderWait == 3_890, "Sound Pro 的负值应使用已有缓冲")
        verify(televisionGroup.receiverWaits["sound"] == 0 && televisionGroup.receiverWaits["airport"] == 130,
               "各路实际等待应非负，并保留相对差值")
        verify(televisionGroup.referenceWait == 0, "已有缓冲时不额外移动 Mac")

        let direct = AirPlaySyncBalance(groupWait: 0, rawOffsets: ["sound": -110])
        verify(direct.senderWait == 0 && direct.receiverWaits["sound"] == 0 && direct.referenceWait == 110,
               "不能提前发包时应移动相对参考")

        let stable = AirPlaySyncBalance(groupWait: 800, rawOffsets: ["sound": 30])
        verify(stable.senderWait == 800 && stable.referenceWait == 0 && stable.receiverWaits["sound"] == 30,
               "非负设置的既有行为")
        print("AirPlay 有符号相对延迟通过")
    }
}
