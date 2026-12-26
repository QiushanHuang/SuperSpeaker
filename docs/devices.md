# Devices and local preferences

<p align="center">
  <a href="#中文"><img src="badges/chinese.svg" alt="简体中文"></a>
  <a href="../README.md"><img src="badges/back-en.svg" alt="SuperSpeaker"></a>
</p>

Choose the globe → **English** to match this guide.

## Everyday setup

Bluetooth pairing happens in macOS. AirPlay discovery requires local network permission. Open the source picker and choose one running app to share just that app, or choose **All Mac Audio** for system audio. You can save any selection with **Groups → Save Current Group**.

**Only the built-in Mac output is pinned on a fresh installation.** Other discovered speakers remain selectable. To keep an offline row in the main list, quit the public build and set an optional pin by its exact device name. These commands use example names. Substitute your own. Choose distinct names, because pins are matched by transport and case-insensitive name.

```sh
defaults write io.github.qiushanhuang.superspeaker PortableName -string "Travel Speaker"
defaults write io.github.qiushanhuang.superspeaker AirPlayName -string "Living Room"
defaults write io.github.qiushanhuang.superspeaker AirPortName -string "Study AirPort Express"
```

Each pin is optional. **Mac + Bluetooth** uses the pinned portable speaker, or a single unambiguous Bluetooth output. **Home** appears once a second device is pinned. Review the checkmarks before applying. After changing pins, reselect any saved groups that refer to old device IDs.

## Optional TV renderer

This experimental path is for a DLNA renderer that exposes a description at `http://<TV-IP>:49152/description.xml`, supports UPnP AVTransport and RenderingControl v1, and plays live AAC in MPEG-TS over HLS. Some TVs expose DLNA without supporting this combination. A browser on the TV is not required.

With the app closed, supply the TV's private IPv4 address. **Replace the example below with the address of a TV you control.** A stable DHCP lease helps. If it also advertises an AirPlay name, set `TVName` to that exact name to merge the duplicate route.

```sh
defaults write io.github.qiushanhuang.superspeaker TVAddress -string "192.168.0.42"
defaults write io.github.qiushanhuang.superspeaker TVName -string "Living Room TV"
```

Relaunch, enable local network discovery and refresh. SuperSpeaker checks only the configured renderer for this integration. The TV must be able to reach the Mac over the LAN. The stream uses HTTP on a temporary port with a new URL for each session and accepts clients from the configured address. Use a trusted local network.

To turn off TV discovery, quit SuperSpeaker, run `defaults delete io.github.qiushanhuang.superspeaker TVAddress`, then relaunch. Remove individual name pins the same way, substituting the corresponding key.

## Timing and troubleshooting

| Observation | Suggested check |
| --- | --- |
| A local speaker is connected but quiet | Compare its app volume with the macOS mute or low-volume hint. Try the same device directly in macOS. |
| A speaker consistently plays late | Use a smaller offset for that speaker. Negative values move it earlier relative to the group. |
| The TV consistently plays late | Increase the wait target for the **other** outputs. A value of 4000 ms means a four-second target, including existing network delay. |
| Timing wanders over time | Check Bluetooth quality and Wi-Fi stability before editing a fixed offset. |
| A player disappears | Relaunch the source app and apply the group again. |
| The TV stays offline | Check the address, the renderer service and local network permission. |

---

<a id="中文"></a>
## 设备与电视配置

蓝牙设备先在 macOS 配对。允许局域网访问后，应用会列出发现的 AirPlay 音箱。日常使用只需勾选设备，在「组合 → 保存当前组合」里命名即可。

### 固定常用设备

下面的三个 `defaults write` 命令分别固定一台蓝牙音箱、AirPlay 音箱和 AirPort Express。请先退出公开版，替换为自己的设备名称，按需执行。重开后，固定设备在离线时也有对应行。名称按传输方式匹配，忽略大小写，请使用不同的名字。

```sh
defaults write io.github.qiushanhuang.superspeaker PortableName -string "Travel Speaker"
defaults write io.github.qiushanhuang.superspeaker AirPlayName -string "Living Room"
defaults write io.github.qiushanhuang.superspeaker AirPortName -string "Study AirPort Express"
```

「本机与蓝牙」选择已固定的蓝牙音箱，或唯一可识别的蓝牙输出。「全屋」只选择 Mac 和手动固定的设备。更换映射后请检查旧组合，必要时重新保存。

### 可选的电视投放

默认关闭。需要电视提供 `49152/description.xml` 设备描述、UPnP AVTransport 和 RenderingControl v1，并能播放 AAC/MPEG-TS 的实时 HLS 流。电视端无需浏览器。仅支持部分兼容的接收器。

退出应用后，使用下方电视配置命令，将 `TVAddress` 换成自己电视的内网 IPv4 地址。若电视同时广播 AirPlay，可将 `TVName` 设为相同名称以合并重复设备。重开应用并刷新。电视音频通过临时 HTTP 地址在可信局域网中传输，接收端按指定 IP 限制。分片暂存在内存中。

```sh
defaults write io.github.qiushanhuang.superspeaker TVAddress -string "192.168.0.42"
defaults write io.github.qiushanhuang.superspeaker TVName -string "Living Room TV"
```

需要停用电视时，退出应用，执行 `defaults delete io.github.qiushanhuang.superspeaker TVAddress`，再重新打开。单个固定名称也可以用相同方式移除对应键。

### 试听

每次比较两台设备，尽量坐在与两者距离相近的位置。普通音箱晚响就减小偏移，电视晚响就增大其他设备等待时间。若时差持续变化，先检查网络和蓝牙连接。「有输出信号」表示本机渲染出非零样本，实际是否出声仍以现场听感为准。

<p align="center">
  <a href="../README.md#chinese"><img src="badges/back-zh.svg" alt="返回超级音箱"></a>
</p>
