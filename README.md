<a id="english"></a>
<p align="center">
  <img src="docs/images/icon.png" width="120" alt="SuperSpeaker">
</p>

<h1 align="center">SuperSpeaker · 超级音箱</h1>
<p align="center">Play one Mac audio source through several speakers.<br>Choose the mix, adjust each volume and bring the sound into sync.</p>
<p align="center">
  <a href="#english"><img src="https://img.shields.io/badge/English-Read-183B56" alt="English"></a>
  <a href="#中文"><img src="https://img.shields.io/badge/简体中文-阅读-087079" alt="简体中文"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-24292f?logo=apple" alt="macOS 15+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-087079" alt="Apple Silicon">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-183B56" alt="GPL-3.0-or-later"></a>
</p>
<p align="center">
  <a href="#build">Build from source</a> · <a href="#devices">Device setup</a> · <a href="#quick-start">中文上手</a> · <a href="NOTICE.md">Credits</a>
</p>

Play a song in your favorite music app, add a Bluetooth speaker on your desk, then bring an AirPlay receiver into the same group. SuperSpeaker runs the audio engine and native controls in one Mac app. The interface is currently in Simplified Chinese.

<p align="center"><img src="docs/images/mixer.png" width="746" alt="The native SuperSpeaker mixer with five sample outputs and individual volume controls"></p>

*Example setup rendered by the native app with fictional devices. Your list comes from the audio outputs and receivers available to your Mac.*

## Choose what plays where

| What you want | How to do it |
| --- | --- |
| Music without notification sounds | Pick one running app in **声音来源**. If it quits, streaming stops. |
| The same audio in several rooms | Check the outputs and click **开始投放**. Save a favorite set under **组合**. |
| Turn down just one room | Lower just that speaker. Click its speaker icon to mute or restore its volume. |
| Fix an echo | In **同步调整**, compare two devices at a time and enter a signed offset in milliseconds. |
| Understand a silent output | Check source activity, the device connection, software volume and the macOS mute hint separately. |

### Timing and feedback

<p align="center">
  <img src="docs/images/sync.png" width="54%" alt="Per-speaker signed timing controls and a separate TV wait target">
  <img src="docs/images/compact.png" width="39%" alt="Compact dark layout showing a system mute warning">
</p>

A negative offset brings a speaker earlier relative to the others. If the TV is late, increase **等电视** instead. That value is the target wait for the rest of the group while the TV participates. It already accounts for the network wait. Live TV streaming adds several seconds of buffering and is best suited to music.

<a id="build"></a>
## Build from source

This is a **source distribution** for Apple Silicon. The deployment target is macOS 15. The local build was tested on macOS 27.0.1. Use Xcode with its command line tools, Python 3, Rust with the Apple Silicon standard library and `rust-objcopy` or `llvm-objcopy`. For rustup toolchains, install the `llvm-tools-preview` component. The pinned upstream code requests Rust 1.99. The build also accommodates the tested Homebrew Rust 1.98.1 toolchain via `--ignore-rust-version`.

```sh
git clone https://github.com/QiushanHuang/SuperSpeaker.git
cd SuperSpeaker
./build.sh
open "dist/超级音箱.app"
```

The initial build needs network access for the pinned [AudioSync](https://github.com/yassersutojoyo/audiosync/tree/v0.9.4) and [FFmpeg](https://ffmpeg.org/) archives and Rust dependencies. Both source archives are checked against SHA-256 hashes. Build logs are in `.build/`. Builds are ad hoc signed by default. Set `CODESIGN_IDENTITY` to a local signing identity for stable signing across rebuilds.

<a id="devices"></a>
## Device setup

1. Grant system audio capture when prompted. Enable **局域网发现** for network speakers and allow local network access. Manual alignment works without a microphone.
2. Connect Bluetooth speakers in macOS. Pick **Mac 全部声音** for system audio or choose a running app. For iPhone input, enable AirPlay Receiver on your Mac and select the Mac from your phone.
3. Select outputs, then start streaming. While playing, **应用更改** commits a new group and **撤销更改** discards the draft. Minimize the window to keep listening. Closing it stops the session.

Mac, Bluetooth and discovered AirPlay outputs work without a home profile. Optional pins keep favorite devices visible while offline. The **全屋** shortcut selects only pinned devices and the Mac. See [home profile and TV setup](docs/devices.md) for details.

## Under the hood

- **Native UI** — SwiftUI and AppKit share a single process with the engine. Device rows update independently. Hidden windows stop UI metering while playback and rejoining continue.
- **Signal path** — Core Audio captures a system or app source. The modified AudioSync engine routes local and AirPlay outputs. A nonzero local signal tells you samples reached the renderer. It cannot verify acoustic output.
- **Optional TV path** — a compatible DLNA renderer pulls AAC/HLS from an in-memory rolling window. FFmpeg runs only for TV playback. Only the configured TV address can request the stream.
- **Power management** — process activity notifications and idle AirPlay batching reduce repeated work. Active audio keeps its packet timing.

Run `./Tests/check.sh "$PWD/dist/超级音箱.app"` after building. The tests cover grouping, delay bounds, stale acknowledgments, native UI state, audio process events, TV playback recovery and HTTP streaming over loopback. Physical compatibility and perceived timing still need listening tests on your devices.

---

<a id="中文"></a>
## 超级音箱

**让网易云音乐、浏览器或其他 Mac 应用同时播放到多台音箱。** 在一个窗口里选择音源、组合设备、调整各自音量和同步时间。可以只投放一个应用，也可以把 Mac 接收到的 iPhone 隔空播放音频转给选中的设备。

<a id="quick-start"></a>
### 从源码开始

适用于 Apple 芯片 Mac，最低部署目标为 macOS 15。本机验证环境为 macOS 27.0.1。准备 Xcode 及命令行工具、Python 3、Rust 和 LLVM 工具。使用 rustup 时可运行 `rustup component add llvm-tools-preview`。首次构建需要联网下载并校验依赖。

```sh
git clone https://github.com/QiushanHuang/SuperSpeaker.git
cd SuperSpeaker
./build.sh
open "dist/超级音箱.app"
```

1. **选音源。** 点左上角选择「Mac 全部声音」或某个运行中的应用。按 macOS 提示允许系统音频。需要网络音箱时启用局域网发现。
2. **选设备。** 点击设备名称勾选，右键可只选一台。在「组合」里保存常用设备，点「开始投放」。下次切换前可以预览并撤销更改。
3. **调音量。** 拖动某一行只影响该设备。扬声器图标可静音或恢复。已接通但没有声音时，先检查系统静音、音源活动和设备音量。
4. **校准同步。** 在「同步调整」里选择相近音量的两台设备试听。普通音箱晚响就减小偏移，可输入负数。电视晚响就增大其他设备的等待目标。回车提交本行，Esc 放弃编辑。无需麦克风。

最小化后可继续播放，关闭窗口会停止投放。使用 ⌘R 刷新、⌘Return 应用分组、⌘. 停止。

默认使用本机发现的设备。可以自行配置常用音箱和兼容电视，电视投放默认关闭。电视使用实时 AAC/HLS，缓冲会有数秒延迟。详见[设备与电视配置](docs/devices.md#中文)。

### 开源说明

SuperSpeaker 基于 Yasser Sutojoyo Kusumo 的 AudioSync v0.9.4 开发，集成原生控制面板、独立同步偏移、电视传输与节能调度。项目按 GPL-3.0-or-later 发布，电视编码器采用独立构建的 FFmpeg。详见 [NOTICE](NOTICE.md) 和 [LICENSE](LICENSE)。

[↑ English](#english)
