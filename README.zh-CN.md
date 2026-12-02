<p align="center"><img src="app/assets/tabrelay.png" width="80" height="80" alt="TabRelay 图标"></p>

# TabRelay

[English](README.md)

（用 [KeyPad](https://toolbunch.com/) 把 Mac 键盘借给平板，打了三天[《米塔 MiSide》](https://store.steampowered.com/app/2527500/MiSide/?l=schinese)，第四天它张口就要 38 块。于是我花两天，写了个免费的。）

TabRelay 是给 Mac 用的工具：把 Mac 的键盘、触控板和鼠标通过蓝牙借给手机或平板。按一次快捷键切过去，再按一次回到 Mac。

> **目前只支持 macOS。** 如果之后用的人多、确实有需求，会考虑开发 Windows 版。

**[下载 Mac 版（DMG）](https://github.com/ATinyShoe/TabRelay/releases/download/v1.0.5/TabRelay.dmg)** · macOS 13 或更高版本 · 支持 Apple 芯片和 Intel

如果它替你省下了那 38 块，[点个 Star](https://github.com/ATinyShoe/TabRelay) —— 这对我很重要。

## 安装

打开磁盘映像，把 **TabRelay.app** 拖进 **应用程序**，再从那里启动。此版本使用临时签名，尚未经过 Apple 公证。

首次启动时 macOS 会拦截，弹窗里有 **移到废纸篓**。这时打开 **系统设置 → 隐私与安全性**，一直滑到窗口最下方，点 **仍要打开**，再确认一次即可。

## 从 Mac 连接

1. 在 TabRelay 中点击 **配对新设备**。在手机或平板的蓝牙设置里选择你的 Mac，核对两端的配对码并确认。
2. 回到 TabRelay，点击 **刷新设备**，选中刚配对的设备。
3. 按 **⌘⌥P** 切到手机或平板，再按一次回到 Mac。

**Command → Ctrl** 默认开启，**⌘C** 这类快捷键在平板上照样管用。其余按键和手势分别在 **自定义键盘映射** 和「触控板 → 手势」里改。

<p align="center"><img src="screenshots/connection-settings-zh.png" width="400" alt="连接页：目标设备、切换快捷键和当前输入目标"> <img src="screenshots/keyboard-settings-zh.png" width="400" alt="键盘页：默认按键映射"></p>

<p align="center"><img src="screenshots/mouse-settings-zh.png" width="400" alt="鼠标页：原始位移、报告间隔与指针设置"> <img src="screenshots/trackpad-settings-zh.png" width="400" alt="触控板页：触点灵敏度与双指返回手势"></p>

## 技术原理

<img src="screenshots/how-it-works.jpg" width="860" alt="鼠标位移在 Mac 上被读出并编码为 HID 报告，再经蓝牙发给平板">

## 从源码构建

在 Mac 上安装 Xcode 命令行工具后，在项目根目录运行以下命令。

```sh
sh Tests/run.sh
zsh build.command
open build/TabRelay.app
```

使用 `./build.command --dmg` 生成安装映像 `build/release/TabRelay.dmg`。

## 许可证

MIT，见 [LICENSE](LICENSE)。
