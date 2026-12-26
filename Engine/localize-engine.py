"""Localize SuperSpeaker's UI on the prepared AudioSync 0.9.4 source tree."""
import hashlib
import re
import sys
from pathlib import Path

sources = Path(sys.argv[1]) / "Sources" / "AudioSync"
loc = sources / "Localization.swift"
strings = loc.read_text()
# Check the entire catalog, including cases in the switches below. A new
# upstream case must be reviewed before this overlay can be applied.
if hashlib.sha256(strings.encode()).hexdigest() != "482fa221bd9c4c2893d44cb627988a124d6eb3cc8a4417b688e868809634affc":
    raise SystemExit("Localization.swift differs from AudioSync 0.9.4")


def replace(text, old, new, count=1):
    if text.count(old) != count:
        raise SystemExit(f"Unexpected AudioSync source around {old[:80]!r}")
    return text.replace(old, new)


def quoted(value):
    # These are Swift literals. Preserve interpolation and escaped newlines.
    return '"' + value + '"'


def bilingual(zh, original, en=None):
    english = quoted(en) if en is not None else original.replace("AudioSync", "SuperSpeaker")
    return f'EngineWords.pick({quoted(zh)}, {english})'


def label(key, zh, en=None):
    global strings
    match = re.search(rf'^    (private )?let {key} = (""".*?"""|[^\n]+(?:\n        \+ [^\n]+)*)$',
                      strings, re.MULTILINE | re.DOTALL)
    if not match:
        raise SystemExit(f"Missing label {key}")
    words = bilingual(zh, match[2], en)
    strings = replace(strings, match[0], f'    {match[1] or ""}var {key}: String {{ {words} }}')


def method(key, transform):
    global strings
    match = re.search(rf'^    (?:private )?func {key}\([^{{]+\{{(.*?)(?: \}}$|^    \}}$)', strings, re.M | re.S)
    if not match:
        raise SystemExit(f"Missing method {key}")
    # One-line methods end on the declaration line. In a multi-line method
    # an inner closure can end a line too, so use the outer indentation.
    start = match.start(1)
    end = strings.index("\n    }", start) if strings[start] == "\n" else match.end(1)
    strings = strings[:start] + transform(strings[start:end]) + strings[end:]


def message(key, zh, en=None):
    method(key, lambda original: ("\n        " if original.startswith("\n") else " ")
           + bilingual(zh, original.strip(), en))


def literals(key, replacements):
    def patch(body):
        for old, zh in replacements.items():
            body = replace(body, quoted(old), bilingual(zh, quoted(old)))
        return body
    method(key, patch)


# Stored UIStrings instances outlive a language switch.
label("appName", "超级音箱", "SuperSpeaker")
label("alertOK", "好")
label("openSettings", "打开设置")
label("cancel", "取消")
label("pair", "配对")
label("pairPINOnlyPlaceholder", "配对码")
label("pairPasswordPlaceholder", "密码")
message("pairTitle", r"与 \(name) 配对")
message("pairPINFieldLabel", r"\(name) 的配对码")
message("pairPasswordFieldLabel", r"\(name) 的密码")
message("pairPasswordMessage", r"\(name) 需要密码。\n请输入在「家庭」App 或音箱设置中设定的密码。取消后将停止向此设备投放。")
message("pairWrongPasswordMessage", r"\(name) 未接受此密码。\n请输入在「家庭」App 或音箱设置中设定的密码。取消后将停止向此设备投放。")
method("nativePairPINMessage", lambda original:
       r'''
        EngineWords.pick("请输入 \(name) 上显示的 4 位配对码。" + (everyTime ? "" : "只需输入一次。") + "取消后将停止向此设备投放。",
            ''' + original.strip() + ")")
message("nativePairWrongPINMessage", r"配对码无效。请输入 \(name) 当前显示的配对码。取消后将停止向此设备投放。")

# Notices and VoiceOver.
for key, zh in {
    "dismissNotice": "关闭提示", "noSpeakerNoticeName": "未启用音箱",
    "microphoneNoticeName": "麦克风访问受限", "waitingForAudioNoticeName": "等待音频",
    "airPlayStoppedNoticeName": "AirPlay 已停止", "ptpPortsNoticeName": "PTP 端口被占用",
    "pairingsNotSavedNoticeName": "未保存配对", "pairingsIgnoredNoticeName": "配对已重置",
    "captureFailedNoticeName": "无法开始采集音频", "sourceNotRunningNote": "未运行",
    "sourceInputDevice": "输入设备", "sourceSeveralApps": "多个应用", "unknownDevice": "未知设备",
    "waitingForAirPlay2": "正在等待空闲的 AirPlay 2 连接",
    "waitingForPtp": "正在等待其他网络上的 AirPlay 2 设备停止播放",
    "inUseByAnotherDevice": "其他设备正在使用", "reconnecting": "正在重新连接…",
    "waitingForPassword": "等待输入密码", "notOnNetwork": "设备已离线，重新联网后会继续播放",
    "notOnNetworkShort": "设备已离线", "castPaused": "音箱已暂停", "castAddedByAddress": "通过地址添加",
}.items():
    label(key, zh)
label("sourceSystem", "Mac 全部声音", "All Mac Audio")
for key, zh in {
    "dismissNotice": r"关闭提示，\(title)", "sourceQuitNoticeName": r"\(app) 已退出",
    "switchFailedNoticeName": r"\(new) 未启动", "speakerFailedNoticeName": r"\(speaker) 启动失败，已停用",
    "speakerLostNoticeName": r"\(speaker) 已断开", "speakerBusyNoticeName": r"\(speaker) 正在使用中",
    "speakerStrugglingNoticeName": r"\(speaker) 连接不稳定", "cantPlayNoticeName": r"\(speaker) 无法播放",
    "airPlayAheadNoticeName": r"AirPlay 比 \(castSpeaker) 快",
    "nativeAirPlayWaitingTitle": r"\(name) 正在等待",
    "nativeAirPlayReconnectingTitle": r"\(name) 正在重新连接",
    "enterCodeShown": r"请输入 \(name) 上显示的配对码",
}.items():
    message(key, zh)
literals("streamingStartNoticeName", {r"\(input) not connected": r"\(input) 未连接"})
literals("sourceStoppedNoticeName", {
    r"\(input) was disconnected, streaming stopped": r"\(input) 已断开，投放已停止",
    "capture stopped": "音频采集已停止",
})
literals("availability", {
    "Asks for a code": "需要配对码", "Asks for a code every time": "每次连接均需配对码",
    "Pairing not supported yet": "暂不支持配对", "AirPlay 2 is off": "AirPlay 2 已关闭", "Not supported": "暂不支持",
})
literals("speakerTag", {"Built-in": "内置扬声器", "Bluetooth": "蓝牙", "Virtual": "虚拟设备",
                        "Aggregate": "聚集设备", "Other": "其他"})
literals("airPlayTargetNote", {
    "Stereo pair": "立体声组合", "Home theater group": "家庭影院组合", ", a speaker is missing": "，缺少一台音箱",
    ", missing ": "，缺少 ", ": ": "，",
})
literals("castNote", {
    "Connecting…": "正在连接…", "Reconnecting…": "正在重新连接…",
    "Muted on the speaker": "音箱已静音", "Muted on the group": "组合已静音",
})
literals("castGroupNote", {"Google Cast group": "Google Cast 组合",
                           "Google Cast group, members unknown": "Google Cast 组合，成员未知",
                           "Google Cast group: ": "Google Cast 组合，"})
literals("listed", {", ": "、", " and ": "和"})

# AirPlay. The standalone panel has no upstream Retry or Forget Pairing controls.
literals("airPlayTurnedOff", {
    " on this Mac": "在这台 Mac 上",
    r"\(name) couldn't be reached, so it's off.\nCheck it's on and on this network, then turn it on again.":
        r"无法连接 \(name)，已停用该设备。\n请确认设备已开机且与 Mac 在同一网络，然后重试。",
    r"\(name) needs pairing with a code, so it's off. Turn it on again\(place) to pair.":
        r"\(name) 需要配对码，已停用该设备。请\(place)重新连接并配对。",
    r"\(name) asks for a password, so it's off. Turn it on again\(place) to enter it.":
        r"\(name) 需要密码，已停用该设备。请\(place)重新连接并输入密码。",
    r"\(name) still asks for a code after pairing, so it's off.\nIn the Home app, set its access to “Anyone on the Same Network”.":
        r"\(name) 配对后仍要求输入配对码，已停用该设备。\n请在「家庭」App 中检查同一网络上的用户能否访问该设备。",
})
for key, zh in {
    "nativeAirPlayNotAccepted": r"\(name) 未接受连接，已停用该设备。请重新连接以重试。",
    "nativeAirPlayBusy": r"\(name) 可能正由其他设备使用。请在设备空闲后重新连接。",
    "nativeAirPlayRefused": r"\(name) 拒绝接收音频，已停用该设备。请重新连接以重试。",
    "nativeAirPlayPairingFailed": r"未能与 \(name) 完成配对。请重新连接并输入设备上显示的配对码。",
    "nativeAirPlayCodeRefused": r"\(name) 拒绝显示配对码。若接收端是 Mac，请在「隔空播放接收器」设置中检查同一网络上的用户能否访问，然后重试。",
    "nativeAirPlayCantPlay": r"无法向 \(name) 投放，已停用该设备。",
    "nativeAirPlayNeedsAirPlay2": r"\(name) 需要 AirPlay 2，但本次启动时未启用此功能。",
    "nativeAirPlayTimingUnavailable": r"\(name) 无法使用 PTP 同步时钟。\n请关闭占用端口 319 或 320 的应用，然后重新连接。",
    "nativeAirPlayTooManyAirPlay2": r"最多可同时向 \(ASC_AIRPLAY2_SESSIONS) 台 AirPlay 2 设备投放。\(name) 正在等待其他设备停止播放。",
    "nativeAirPlayPtpOtherNetwork": r"正在向其他网络上的 AirPlay 2 设备投放。停止向这些设备投放后，\(name) 会开始播放。",
    "nativeAirPlayPlaysThroughSpeakers": r"\(name) 使用的家庭影院组合已在播放。请先停用组合，再单独连接 Apple TV。",
    "nativeAirPlayAppleTVPlays": r"正在向 \(name) 中的 Apple TV 单独投放。请先停止向 Apple TV 投放，再连接组合。",
    "nativeAirPlayMemberNeedsPassword": r"\(target) 中的 \(member) 需要密码。请重新连接 \(target) 并输入密码。",
    "nativeAirPlayPlaysInGroup": r"\(name) 已通过 \(group) 播放，无法单独启用。",
}.items():
    message(key, zh)
message("nativeAirPlayReceiverUnverified",
        r"无法确认 \(name) 是此前配对的设备，已停止连接。请核实设备身份后再配对。",
        r"Couldn’t verify that \(name) is the speaker you paired. Check its identity before pairing again.")
label("nativeAirPlayStopped", "AirPlay 已停止或无法启动。每 10 秒自动重试一次。",
      "AirPlay stopped or failed to start. SuperSpeaker retries every 10 seconds.")
label("nativeAirPlayPtpPortsTaken", "其他应用占用了端口 319 或 320，部分 AirPlay 2 设备无法播放。请关闭占用端口的应用。")
label("nativeAirPlayPairingsNotSaved", "无法保存 AirPlay 配对记录。退出后本次更改将丢失，请检查磁盘剩余空间。")
label("nativeAirPlayPairingsIgnored", "启动时无法读取 AirPlay 配对记录。已配对的设备可能再次要求输入配对码。")
literals("nativeAirPlayRetrying", {
    r"\(name) lost its connection. AudioSync keeps trying to reconnect.": r"\(name) 已断开，正在重新连接。",
    r"\(name) is in use by another device.": r"其他设备正在使用 \(name)。",
    r"\(name) declined the stream. AudioSync tries again shortly.": r"\(name) 拒绝接收音频，稍后将重试。",
    r"\(name) isn't responding. AudioSync keeps trying to reach it.": r"\(name) 无响应，正在尝试重新连接。",
})

# Capture, source transitions, and hardware failures. Direct people to
# System Settings since the upstream window's settings button isn't shown.
label("microphoneDenied", "请在「系统设置 → 隐私与安全性 → 麦克风」中允许超级音箱访问音频输入设备。",
      "Allow SuperSpeaker to use audio inputs in System Settings → Privacy & Security → Microphone.")
label("engineSetupFailed", "音频引擎启动失败，无法投放。请退出并重新打开超级音箱。")
label("inputHandsFree", "不支持采集蓝牙耳机免提麦克风的声音。请选择其他音源。")
label("captureFailed", "无法采集所选音源。请重新投放或选择其他音源。")
label("chooseSpeakerBeforeStart", "请先选择至少一台音箱。", "Select at least one speaker first.")
message("sourceTerminated", r"\(name) 已退出，投放已停止。")
message("sourceSwitchFailed", r"无法启动 \(new)，仍在投放 \(old)。")
message("outputLost", r"\(name) 已断开。重新连接后会继续播放。")
message("outputBusy", r"其他应用正在使用 \(name)。请先关闭占用此设备的应用。")
message("outputLinkStruggling", r"\(name) 连接不稳定。请停用并重新启用此音箱。")
literals("sourceStopped", {
    r"\(deviceName(input)) was disconnected, so streaming has stopped. ": r"\(deviceName(input)) 已断开，投放已停止。",
    "Plug it in again, or pick another source.": "请重新连接或选择其他音源。",
    "AudioSync lost the audio from the selected source, so streaming has stopped. ": "音源已中断，投放已停止。",
    "Turn streaming on again, or pick another source.": "请重新投放或选择其他音源。",
})
literals("captureFailureText", {
    r"\(SourceApps.name(for: bundleID)) is \(sourceNotRunningNote). Open it first, or pick another source.":
        r"\(SourceApps.name(for: bundleID)) 未运行。请先打开该应用或选择其他音源。",
    r"\(listed(bundleIDs.map(SourceApps.name(for:)))) are \(sourceNotRunningNote). ":
        r"\(listed(bundleIDs.map(SourceApps.name(for:)))) 未运行。",
    "Open them first, or pick another source.": "请先打开这些应用或选择其他音源。",
    "AudioSync couldn't capture its own sound to leave it out. Quit AudioSync and open it again.":
        "无法在采集时排除超级音箱自身的声音。请退出并重新打开超级音箱。",
    r"\(deviceName(input)) is not connected. Plug it in, or pick another source.":
        r"\(deviceName(input)) 未连接。请连接设备或选择其他音源。",
})
literals("waitingForAudio", {
    r"Waiting for audio from \($0).": r"正在等待 \($0) 播放音频。",
    "Waiting for audio.": "正在等待音频。",
    r"\nNo sound once it plays? In Privacy & Security → Screen & System Audio Recording, turn on “System Audio Recording Only”.":
        r"\n若播放后仍无声音，请在「隐私与安全性 → 屏幕与系统音频录制」中允许超级音箱录制系统音频。",
    r"Waiting for audio from \(app). Start playback there and it streams right away.":
        r"正在等待 \(app) 播放音频。开始播放后会立即投放。",
    "Waiting for audio. Play something and it streams right away.": "正在等待音频。开始播放后会立即投放。",
})
message("captureNotWorking",
        r'未收到来自\(source ?? "所选音源")的音频。请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中允许超级音箱录制系统音频，然后重新投放。',
        r'No audio from \(source ?? "the selected source"). Allow SuperSpeaker in System Settings → Privacy & Security → Screen & System Audio Recording, then retry.')
method("captureSilenced", lambda _: r'''
        if input {
            return EngineWords.pick("麦克风访问权限已失效。请在「系统设置 → 隐私与安全性 → 麦克风」中允许超级音箱访问，然后重新投放。",
                                    "Allow SuperSpeaker in System Settings → Privacy & Security → Microphone, then retry.")
        }
        return EngineWords.pick("\(source ?? "音源")正在播放，但采集到的音频为静音。请调高音量，或在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中允许超级音箱录制系统音频，然后重新投放。",
                                "\(source ?? "The source") is playing, but SuperSpeaker receives only silence. Turn up the volume or allow SuperSpeaker in System Settings → Privacy & Security → Screen & System Audio Recording, then retry.")''')
method("outputCouldNotStart", lambda original: replace(replace(original,
    'return first + "Close any app using " + (one ? "it" : "them") + ", then " + again',
    r'''return EngineWords.pick("\(deviceName) 启动失败，已停用。请关闭占用设备的应用后重试。",
                                    first + "Close any app using " + (one ? "it" : "them") + ", then " + again)'''),
    'return first + "AudioSync captures',
    r'''return EngineWords.pick("\(deviceName) 启动失败，已停用。当前采样率为 \(kiloHertz(rate))，本机播放最高支持 \(highest)。请在「音频 MIDI 设置」中将 Mac 输出设备或当前输入设备的采样率调至 \(highest) 或更低，然后重试。",
            first + "SuperSpeaker captures''') + ")")

# Cast devices can also appear in the engine's device list.
message("castSenderStopped", r"Google Cast 已停止工作，\(speaker) 已停用。请重新启动超级音箱。")
message("airPlayAheadOfCast", r"AirPlay 最多延迟 20 秒，目前比 \(speaker) 快约 \(tenths / 10).\(tenths % 10) 秒。请减小此设备的延迟。")
literals("castProblem", {
    r"Only one Google Cast speaker can play at a time, so \(name) stays off. Turn the other one off first.":
        r"一次只能向一台 Google Cast 音箱投放。请先停用另一台，再启用 \(name)。",
    r"\(name) isn't responding, so it's off. Check that it's on and on this Mac's network, then turn it on again.":
        r"\(name) 无响应。请确认设备已开机且与 Mac 在同一网络，然后重新连接。",
    r"\(name) declined the stream, so it's off. Turn it on again to try once more.":
        r"\(name) 拒绝接收音频。请重新连接以重试。",
    r"\(name) couldn't reach the stream on this Mac, so it's off.\nAllow AudioSync in System Settings → Network → Firewall.":
        r"\(name) 无法从此 Mac 获取音频。请在「系统设置 → 网络 → 防火墙」中允许超级音箱接收连接。",
    r"\(name) stopped AudioSync's stream, so it's off. Turn it on again to stream to it.":
        r"\(name) 已停止接收音频。请重新连接以继续投放。",
    r"\(name) lost its connection, so it's off. Turn it on again to reconnect.": r"\(name) 已断开。请重新连接。",
    r"AudioSync stopped looking for Google Cast speakers, so \(name) is off. Restart AudioSync to try again.":
        r"Google Cast 搜索已停止，\(name) 已停用。请重新启动超级音箱。",
    r"\(name) couldn't prove it's a genuine Google Cast speaker, so it's off.\nIf you trust it, remove it and add it again.":
        r"无法验证 \(name) 的 Google Cast 身份，已停用该设备。请核实设备身份。",
    r"\(name) didn't prove it's a genuine Google Cast speaker, but plays anyway.\nTurn it off if you don't know it.":
        r"无法验证 \(name) 的 Google Cast 身份，但设备仍在播放。若不认识此设备，请停止投放。",
})

# Render both versions at posting time. This keeps dynamic names, fault
# details and the original date, without storing closures over the engine
# or reposting an accessibility announcement when the language changes.
strings += '''
struct EngineWords: Equatable {
    private let zh: String
    private let en: String
    private static let chinese = TaskLocal<Bool?>(wrappedValue: nil)

    static func pick(_ zh: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
        guard let override = chinese.get() else { return L(zh(), en()) }
        return override ? zh() : en()
    }

    var value: String { Self.pick(zh, en) }

    init(_ make: () -> String) {
        zh = Self.chinese.withValue(true, operation: make)
        en = Self.chinese.withValue(false, operation: make)
    }

    init?(optional make: () -> String?) {
        guard let first = Self.chinese.withValue(true, operation: make),
              let second = Self.chinese.withValue(false, operation: make) else { return nil }
        zh = first
        en = second
    }
}
'''

notices_path = sources / "Notices.swift"
notices = notices_path.read_text()
notices = replace(notices, "    let text: String", """    private let body: EngineWords
    var text: String { body.value }""")
notices = replace(notices, "    var title: String? = nil", """    private let heading: EngineWords?
    var title: String? { heading?.value }""")
notices = replace(notices, "    var shortName: String? = nil", """    private let brief: EngineWords?
    var shortName: String? { brief?.value }

    init(subject: String, text: @autoclosure () -> String, date: Date,
         title: @autoclosure () -> String? = nil, shortName: @autoclosure () -> String? = nil,
         settings: PrivacyPane? = nil, info: Bool = false) {
        self.subject = subject
        body = EngineWords(text)
        self.date = date
        heading = EngineWords(optional: title)
        brief = EngineWords(optional: shortName)
        self.settings = settings
        self.info = info
    }""")
notices = replace(notices, "mutating func post(_ text: String,", "mutating func post(_ text: @autoclosure () -> String,")
notices = replace(notices, "title: String? = nil,", "title: @autoclosure () -> String? = nil,")
notices = replace(notices, "shortName: String? = nil,", "shortName: @autoclosure () -> String? = nil,")
notices = replace(notices, "text: text, date: date, title: title, shortName: shortName,",
                  "text: text(), date: date, title: title(), shortName: shortName(),")

engine_path = sources / "AppDelegate+Engine.swift"
engine = engine_path.read_text()
for name in ("failStart", "notify", "postNotice"):
    engine = replace(engine, f"func {name}(_ message: String,", f"func {name}(_ message: @autoclosure () -> String,")
engine = replace(engine, "shortName: String? = nil", "shortName: @autoclosure () -> String? = nil", 3)
engine = replace(engine, "subject: String, title: String? = nil,", "subject: String, title: @autoclosure () -> String? = nil,")
engine = replace(engine, "notify(message, origin: origin, subject: Notice.start, settings: settings, shortName: shortName)",
                 "notify(message(), origin: origin, subject: Notice.start, settings: settings, shortName: shortName())")
engine = replace(engine, "postNotice(message, subject: subject, shortName: shortName, settings: settings)",
                 "postNotice(message(), subject: subject, shortName: shortName(), settings: settings)")
engine = replace(engine, """        let repeated = appModel.notices.items.contains { $0.subject == subject && $0.text == message }
        appModel.notices.post(message, subject: subject, title: title, shortName: shortName, settings: settings,
                              info: info)
        if !repeated { AccessibilityNotification.Announcement(message).post() }""",
    """        var list = appModel.notices
        let previous = list.items.first { $0.subject == subject }?.text
        list.post(message(), subject: subject, title: title(), shortName: shortName(), settings: settings, info: info)
        appModel.notices = list
        if let current = list.newest?.text, current != previous {
            AccessibilityNotification.Announcement(current).post()
        }""")
# System is a localized label. Keep actual app names (even "All Mac Audio")
# untouched, distinguishing the source by its enum, never by string content.
engine = replace(engine, """            postNotice(text.sourceSwitchFailed(new: new, old: old), subject: Notice.source,
                       shortName: text.switchFailedNoticeName(new))""",
    """            func label(_ original: String, newSource: Bool) -> String {
                guard case .source(let from, let to) = change, (newSource ? to : from) == .system else { return original }
                return text.sourceSystem
            }
            postNotice(text.sourceSwitchFailed(new: label(new, newSource: true), old: label(old, newSource: false)),
                       subject: Notice.source, shortName: text.switchFailedNoticeName(label(new, newSource: true)))""")

# Some AirPlay failures pre-render the optional message before calling notify.
air_path = sources / "AppDelegate+NativeAirPlay.swift"
air = air_path.read_text()
signature = "private func nativeTurnOffText(_ id: String, _ reason: NativeTurnOff, onThisMac: Bool) -> String? {"
air = replace(air, signature, """private func nativeTurnOffText(_ id: String, _ reason: NativeTurnOff, onThisMac: Bool) -> EngineWords? {
        EngineWords(optional: { nativeTurnOffMessage(id, reason, onThisMac: onThisMac) })
    }

    """ + signature.replace("nativeTurnOffText", "nativeTurnOffMessage"))
air = replace(air, "notify(words, origin:", "notify(words.value, origin:", 3)

for path, result in ((loc, strings), (notices_path, notices), (engine_path, engine), (air_path, air)):
    path.write_text(result)
