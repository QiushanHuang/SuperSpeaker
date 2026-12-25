import Foundation

@main
struct PanelChecks {
    @MainActor
    static func main() {
        let sound = Speaker(id: "room/sound", name: "客厅音箱", kind: .airplay,
                            available: true, volume: 18, room: .sound,
                            sync: SpeakerSync(value: -110, minimum: -2000, maximum: 5000))
        let tv = Speaker(id: "room/television", name: "Redmi", kind: .television, available: false,
                         phase: .offline, volume: 12, room: .television,
                         sync: SpeakerSync(value: 4000, minimum: 0, maximum: 20000))
        for (raw, expected) in [("−120", -120), (" －１４０ ", -140), ("+60", 60), ("0", 0)] {
            precondition(sound.sync!.parse(raw) == expected)
        }
        for raw in ["", "-", "1e3", "20.5", "-110120", "-2001", "5001", "1 2"] {
            precondition(sound.sync!.parse(raw) == nil)
        }
        precondition(tv.sync!.parse("-10") == nil)
        precondition(sound.sync!.step("-120", by: -20) == -140)
        precondition(sound.sync!.step("-", by: 20) == -90)
        precondition(tv.sync!.step("19900", by: 250) == 20000)

        let sources = [PanelSource(id: "system", name: "Mac 全部声音"), PanelSource(id: "music", name: "网易云音乐")]
        func snapshot(_ target: [String], session: PanelSession = .idle, devices: [Speaker]? = nil) -> PanelSnapshot {
            PanelSnapshot(sourceID: "system", sources: sources, speakers: devices ?? [sound, tv],
                          target: target, session: session, summary: "", hint: "",
                          issues: [], diagnostics: [], canStop: session != .idle, needsNetwork: false)
        }
        let saved = snapshot([sound.id, tv.id])
        var draft = RouteDraft(saved)
        precondition(!draft.changed(from: saved) && draft.online(in: saved) == 1)
        precondition(draft.canApply(to: saved))
        draft.toggle(tv.id)
        draft.source = "music"
        draft.reconcile(previous: saved, current: saved)
        precondition(draft.changed(from: saved) && draft.selected == [sound.id] && draft.source == "music")
        let offline = snapshot([sound.id, tv.id], devices: [tv])
        draft.reconcile(previous: saved, current: offline)
        precondition(!draft.canApply(to: offline))
        let joined = snapshot([sound.id], session: .playing)
        draft = RouteDraft(joined)
        precondition(!draft.canApply(to: joined))
        precondition(draft.canApply(to: snapshot([sound.id], session: .interrupted)))
        precondition(!draft.canApply(to: snapshot([sound.id], session: .starting)))
        draft.source = "disconnected"
        precondition(!draft.canApply(to: saved))
        precondition(!RouteIntent.reclaim(id: sound.id, previous: [sound.id], retry: false, starting: false))
        precondition(RouteIntent.reclaim(id: sound.id, previous: [sound.id], retry: true, starting: false))
        precondition(RouteIntent.reclaim(id: sound.id, previous: [], retry: false, starting: false))
        precondition(RouteIntent.reclaim(id: sound.id, previous: [sound.id], retry: false, starting: true))
        draft = RouteDraft(saved)
        draft.reconcile(previous: saved, current: joined)
        precondition(draft.selected == [sound.id])
        draft.selected = []
        precondition(!draft.canApply(to: joined))

        var volume = VolumeGesture()
        precondition(volume.preview(10, at: 0, slow: false) == 10)
        precondition(volume.preview(15, at: 0.04, slow: false) == nil)
        precondition(volume.preview(19, at: 0.11, slow: false) == 19)
        precondition(volume.preview(24, at: 0.15, slow: false) == nil)
        precondition(volume.finish() == 24 && volume.previewValue == nil)
        for value in 1...80 {
            precondition(volume.preview(value, at: Double(value), slow: true) == nil)
        }
        precondition(volume.finish() == 80)
        precondition(volume.finish() == nil)
        var previews = [Int]()
        for i in 0..<120 {
            if let sent = volume.preview(i * 100 / 119, at: Double(i) / 120, slow: false) { previews.append(sent) }
        }
        if let final = volume.finish() { previews.append(final) }
        precondition(previews.last == 100 && previews.count <= 11)
        print("Volume at 120 input events/s: \(previews.count) writes including the final value")

        var pulse = SignalWindow()
        precondition(pulse.observe(peak: 0, time: 0) == false)
        precondition(pulse.observe(peak: 0.3, time: 1))
        precondition(pulse.observe(peak: 0, time: 2))
        precondition(!pulse.observe(peak: 0, time: 5))
        precondition(!pulse.observe(peak: .nan, time: 6))
        precondition(PanelCadence.interval(visible: false, streaming: false, television: false, discovering: true) == nil)
        precondition(PanelCadence.interval(visible: true, streaming: false, television: false, discovering: false) == nil)
        precondition(PanelCadence.interval(visible: false, streaming: true, television: true, discovering: true)! <= 2)
        precondition(PanelCadence.interval(visible: false, streaming: true, television: false, discovering: true) == nil)
        print("Panel: draft, delayed/offline devices, retry, signed sync, volume coalescing, signal and background cadence passed")
    }
}
