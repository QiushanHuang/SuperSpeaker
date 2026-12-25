import Foundation

@main
struct RoutingChecks {
    static func main() {
        func check(_ condition: Bool, _ message: String) {
            guard condition else {
                FileHandle.standardError.write(Data(("FAIL " + message + "\n").utf8))
                exit(1)
            }
        }

        let home = HomeProfile(portable: "随身蓝牙音箱", sound: "客厅音箱", airport: "书房 AirPort Express",
                               television: "客厅电视", address: "192.168.0.42")
        check(home.match("书房 AirPort Express", kind: .airplay) == .airport, "AirPort slot")
        check(home.match("客厅音箱", kind: .airplay) == .sound, "AirPlay slot")
        check(home.match("随身蓝牙音箱", kind: .bluetooth) == .portable, "Portable slot")
        check(home.match("客厅音箱", kind: .bluetooth) == nil, "No transport mismatch")
        check(home.match("客厅电视", kind: .airplay) == .television, "TV route deduplication")
        check(HomeProfile().match("客厅电视", kind: .airplay) == nil, "Do not hide unconfigured TVs")
        check(HomeProfile().rooms == [.mac], "No household-specific placeholders by default")
        for invalid in ["127.0.0.1", "203.0.113.10", "172.32.0.1", "10.0.0.1:80", "10.0.0.999", "10.00.0.3"] {
            check(HomeProfile(address: invalid).address == nil, "Invalid destination " + invalid)
        }
        for valid in ["172.16.0.2", "172.31.254.1", "10.1.2.3", "192.168.0.42"] {
            check(HomeProfile(address: valid).address == valid, "Private destination " + valid)
        }

        let offset = SpeakerSync(value: -40, minimum: -2_000, maximum: 5_000)
        let detected = [
            Speaker(id: "nearby", name: "邻近设备", kind: .airplay, available: true),
            Speaker(id: "native-living-room", name: "客厅音箱", kind: .airplay, available: true,
                    phase: .connecting, volume: 18, transport: "AirPlay 2", sync: offset, engineKey: "native-living-room")
        ]
        let completed = Household.complete(detected, home: home)
        check(completed.first?.room == .mac, "内置输出应列在附近音箱之前")
        check(completed.count == 6, "离线占位应补齐五台家庭设备，同时保留可手动选择的其他设备")
        let sound = completed.first(where: { $0.room == .sound })
        check(sound?.id == Room.sound.id && sound?.engineKey == "native-living-room", "保留家庭设备和引擎各自的标识")
        check(sound?.sync == offset && sound?.phase == .connecting, "负偏移和连接状态应独立保留")
        check(Household.complete([], home: home).first(where: { $0.room == .sound })?.id == sound?.id,
              "离线或重新发现时，保存的家庭设备选择不能变")
        check(completed.first(where: { $0.room == .television })?.phase == .offline,
              "留有电视校准设置不代表找到电视")

        var attempts = RouteAttempts()
        attempts.begin([sound!], at: 10)
        check(attempts.expired(sound!.id, now: 25), "已超时的连接按自己的起始时间判断")
        let absent = Household.complete([], home: home)
        check(attempts.joining(in: absent, target: [sound!.id]).isEmpty, "离线时不反复发起连接")
        let returned = attempts.joining(in: completed, target: [sound!.id])
        check(returned.map(\.id) == [sound!.id], "重现后重新尝试同一家庭设备")
        attempts.begin(returned, at: 100)
        check(!attempts.expired(sound!.id, now: 101), "重连拥有新的连接窗口")
        check(attempts.joining(in: completed, target: [sound!.id]).isEmpty, "同一在线周期只尝试一次")
        var replacement = sound!
        replacement.engineKey = "native-replacement"
        check(attempts.joining(in: [replacement], target: [sound!.id]).count == 1,
              "相同房间的接收端更换标识时允许连接")

        let keys = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(sound)) as! [String: Any]
        check(keys["engineKey"] == nil && keys["phase"] as? String == "connecting",
              "界面只需要稳定的设备 ID 和实际连接状态")
        print("家庭设备的稳定标识、离线占位和同步偏移通过")
    }
}
