<a id="english"></a>
<p align="center"><img src="docs/images/icon.png" width="112" alt="SuperSpeaker"></p>
<h1 align="center">SuperSpeaker</h1>
<p align="center"><strong>One music app, several speakers, one Mac.</strong><br>Version 1.3.0 · Apple Silicon · macOS 15+ · Build from source</p>

<p align="center">
  <a href="#english"><img src="docs/badges/english.svg" alt="English"></a>
  <a href="#chinese"><img src="docs/badges/chinese.svg" alt="简体中文"></a>
  <a href="https://github.com/QiushanHuang/SuperSpeaker/archive/refs/heads/main.zip"><img src="docs/badges/zip.svg" alt="Source ZIP"></a>
</p>
<p align="center">
  <a href="#devices"><img src="docs/badges/start.svg" alt="Get started"></a>
  <a href="#build"><img src="docs/badges/build.svg" alt="Build"></a>
  <a href="docs/devices.md"><img src="docs/badges/devices.svg" alt="Device guide"></a>
  <a href="NOTICE.md"><img src="docs/badges/credits.svg" alt="Credits"></a>
  <a href="LICENSE"><img src="docs/badges/license.svg" alt="GPL-3.0+"></a>
</p>

Play NetEase Cloud Music in the kitchen and the study while keeping notification sounds at your desk. Choose the music app as the source, combine your Mac speakers with Bluetooth and AirPlay outputs, then set the volume and timing for each room.

<p align="center"><img src="docs/images/mixer.png" width="746" alt="English mixer with five selected outputs and independent volume sliders"></p>

**Change language while listening.** Click the globe at the top right or open **SuperSpeaker → Language**. Choose **Follow System**, **English** or **简体中文**. The app remembers your choice. Switching languages keeps the current stream, pending selections and timing edits intact. Device names, app names and saved group names stay in their original form.

<a id="devices"></a>
## Get started

1. **Pick a source.** In **Audio Source**, select a running app or **All Mac Audio**. Grant system audio capture when prompted. If the selected app quits, streaming stops. For **iPhone via AirPlay**, enable AirPlay Receiver on the Mac and select the Mac on your phone.
2. **Choose outputs.** Pair Bluetooth speakers in macOS. For network receivers, click **Enable Discovery** and allow local network access. Select devices and click **Start Streaming**. Right-click a device to select it alone.
3. **Save a group.** Choose **Groups → Save Current Group**. During playback, **Apply Changes** switches the source or outputs. **Revert** discards pending selections. Volume changes take effect separately. Click a speaker icon to mute or restore it.
4. **Keep listening.** Minimize the window to continue streaming. Closing it ends the session. Use ⌘R to refresh devices, ⌘Return to apply and ⌘. to stop.

Only the built-in output is pinned by default. Other discovered devices are selectable. The device guide explains how to pin favorites, use **Home** and configure an optional DLNA TV.

### Align speakers by ear

<p align="center">
  <img src="docs/images/sync.png" width="54%" alt="Signed offsets and the separate Wait for TV control">
  <img src="docs/images/compact.png" width="39%" alt="Compact dark view with a macOS mute warning and pending group change">
</p>

| What you hear | What to try |
| --- | --- |
| Two beats instead of one | In **Sync**, listen to two speakers at a time. Reduce the late speaker’s offset. Negative milliseconds are allowed. Press Return to apply or Esc to cancel the edit. |
| The TV plays late | Increase **Wait for TV**. The other outputs wait while the TV is in the group. The target includes existing network delay. Live TV buffering can take several seconds. |
| A connected speaker is silent | Check source activity, the row volume and the macOS mute warning. **Signal detected** means samples reached the local renderer. Listen at the speaker to confirm sound. |

Manual alignment needs no microphone. Screenshots show the native interface with sample devices.

<a id="build"></a>
## Build from source

Use an Apple Silicon Mac with Xcode and its command line tools, Python 3, Rust and `rust-objcopy` or `llvm-objcopy`. With rustup, add `llvm-tools-preview`. AudioSync requests Rust 1.99. The build also supports the tested Homebrew Rust 1.98.1 via `--ignore-rust-version`. The deployment target is macOS 15. Local checks ran on macOS 27.0.1.

```sh
git clone https://github.com/QiushanHuang/SuperSpeaker.git
cd SuperSpeaker
./build.sh
./Tests/check.sh "$PWD/dist/超级音箱.app"
open "dist/超级音箱.app"
```

The first build downloads Rust dependencies and verifies SHA-256 hashes for the AudioSync and FFmpeg archives. Logs are in `.build/`. Signing defaults to ad hoc. Set `CODESIGN_IDENTITY` for a consistent local identity. macOS chooses the language of system permission dialogs.

### Audio path and licensing

SwiftUI and AppKit share a process with the modified AudioSync v0.9.4 engine by Yasser Sutojoyo Kusumo. Core Audio captures the chosen source. Hidden windows suspend UI metering while playback and device recovery continue. For a compatible TV, a separate FFmpeg 8.0.3 process encodes AAC for an in-memory HLS stream restricted to the configured TV address.

The app uses GPL-3.0-or-later. The separate FFmpeg build uses LGPL-2.1-or-later. The tests cover language preferences, UI state, timing, device recovery and loopback streaming. Compatibility and acoustic timing depend on your devices.

---

<a id="chinese"></a>
<a id="中文"></a>
<h2 align="center">超级音箱</h2>
<p align="center"><strong>让多台音箱一起播放同一个 Mac 应用的声音。</strong><br>1.3.0 版 · Apple 芯片 · macOS 15 及以上 · 提供源码构建</p>

<p align="center">
  <a href="#english"><img src="docs/badges/english.svg" alt="English"></a>
  <a href="#chinese"><img src="docs/badges/chinese.svg" alt="简体中文"></a>
  <a href="https://github.com/QiushanHuang/SuperSpeaker/archive/refs/heads/main.zip"><img src="docs/badges/zip-zh.svg" alt="下载源码"></a>
</p>
<p align="center">
  <a href="#setup-zh"><img src="docs/badges/start-zh.svg" alt="快速上手"></a>
  <a href="#quick-start"><img src="docs/badges/build-zh.svg" alt="本机构建"></a>
  <a href="docs/devices.md#中文"><img src="docs/badges/devices-zh.svg" alt="设备与电视"></a>
  <a href="NOTICE.md"><img src="docs/badges/credits-zh.svg" alt="开源致谢"></a>
  <a href="LICENSE"><img src="docs/badges/license.svg" alt="GPL-3.0+"></a>
</p>

想让厨房和书房都能听到网易云音乐，同时把消息提示音留在桌前，可以单独选择网易云音乐作为音源。把 Mac 内置扬声器、蓝牙音箱和 AirPlay 设备编成一组，再按房间分别调整音量和播放时间。

<p align="center"><img src="docs/images/mixer-zh.png" width="746" alt="中文版播放设备面板，五台示例设备各自拥有音量滑杆"></p>

**播放中也能切换语言。** 点右上角的地球图标，或在「超级音箱 → 语言」选择「跟随系统」「简体中文」或「English」。应用会记住选择，当前投放、未提交的勾选和正在编辑的同步值都会保留。设备名、应用名和自定义组合名沿用原名。

<a id="setup-zh"></a>
## 快速上手

1. **选音源。** 点「声音来源」，选择一个运行中的应用或「Mac 全部声音」。按系统提示允许音频录制。单独选中的应用退出时，投放会停止。使用「iPhone 隔空播放」时，先在 Mac 开启隔空播放接收器，再在手机上选择这台 Mac。
2. **选设备。** 先在 macOS 配对蓝牙音箱。使用网络音箱时，点「启用局域网发现」并允许局域网访问。勾选设备，点「开始投放」。右键点一行可以只选这一台。
3. **保存组合。** 在「组合 → 保存当前组合」中命名。播放时点「应用更改」切换音源或设备，点「撤销更改」放弃待提交的选择。音量单独生效，点扬声器图标可静音或恢复。
4. **保持播放。** 最小化窗口可以继续听，关闭窗口会结束投放。用 ⌘R 刷新设备、⌘Return 应用更改、⌘. 停止投放。

首次使用只固定 Mac 内置扬声器，其他已发现的设备也可勾选。上方「设备与电视」介绍如何固定常用音箱、使用「全屋」和配置可选的 DLNA 电视。

### 用耳朵校准同步

<p align="center">
  <img src="docs/images/sync-zh.png" width="54%" alt="同步调整允许输入负数，并为电视单设等待时间">
  <img src="docs/images/compact-zh.png" width="39%" alt="窄窗口深色模式下的系统静音提示与待应用组合">
</p>

| 听到的现象 | 调整方法 |
| --- | --- |
| 一声鼓点听成两声 | 打开「同步调整」，每次只比较两台。晚响的音箱就减小偏移，可输入负毫秒数。按回车提交本行，按 Esc 放弃编辑。 |
| 电视晚响 | 增大「等电视」的数值。电视加入时，其他设备会等待。目标值已包含原有网络等待，电视直播缓冲可能需要数秒。 |
| 显示已接通却无声 | 依次检查音源活动、该行音量和 macOS 静音提示。「有输出信号」表示本机渲染端收到了音频样本，实际是否出声仍需现场确认。 |

手动校准无需麦克风。截图使用原生界面和示例设备。

<a id="quick-start"></a>
## 从源码构建

需要 Apple 芯片 Mac、Xcode 及命令行工具、Python 3、Rust 和 `rust-objcopy` 或 `llvm-objcopy`。使用 rustup 时可添加 `llvm-tools-preview` 组件。AudioSync 要求 Rust 1.99，构建脚本也支持本机验证过的 Homebrew Rust 1.98.1，使用 `--ignore-rust-version`。最低部署目标为 macOS 15，本机验证环境为 macOS 27.0.1。

```sh
git clone https://github.com/QiushanHuang/SuperSpeaker.git
cd SuperSpeaker
./build.sh
./Tests/check.sh "$PWD/dist/超级音箱.app"
open "dist/超级音箱.app"
```

首次构建需联网下载 Rust 依赖和两个上游源码包，并校验源码包的 SHA-256。日志在 `.build/`。默认使用临时签名，可通过 `CODESIGN_IDENTITY` 指定固定的本地签名身份。系统权限弹窗的语言由 macOS 决定。

### 音频链路与开源许可

SwiftUI 和 AppKit 控制面板与音频引擎在同一进程中运行。引擎基于 Yasser Sutojoyo Kusumo 的 AudioSync v0.9.4 修改，通过 Core Audio 采集选中音源。窗口隐藏时暂停界面电平更新，播放和设备重连继续运行。兼容电视加入时，独立的 FFmpeg 8.0.3 进程将声音编码为 AAC，在内存中提供 HLS 流，仅允许指定的电视地址访问。

应用使用 GPL-3.0-or-later，独立构建的 FFmpeg 使用 LGPL-2.1-or-later。测试覆盖语言偏好、面板状态、同步偏移、设备恢复和本机回环传输。设备兼容性和实际同步效果仍需现场试听。

<p align="center">
  <a href="#english"><img src="docs/badges/english.svg" alt="English"></a>
  <a href="#chinese"><img src="docs/badges/back.svg" alt="返回中文开头"></a>
</p>
