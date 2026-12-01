<p align="center"><img src="docs/icon.png" width="80" height="80" alt="TabRelay 图标"></p>

# TabRelay

[English](README.md)

用 Mac 的键盘、触控板和鼠标，通过蓝牙直接操控手机或平板。按一次快捷键，把输入切到移动设备，再按一次，回到电脑。TabRelay 是 [KeyPad](https://toolbunch.com/) 的免费替代工具。手机或平板只要支持蓝牙键盘和鼠标，配对后就能用，无需安装应用。

**[下载 Mac 版（DMG）](https://github.com/ATinyShoe/TabRelay/releases/download/v0.9.0-rc.6/TabRelay.dmg)** · macOS 13 或更高版本 · 支持 Apple 芯片和 Intel

打开磁盘映像，把 **TabRelay.app** 拖进 **应用程序**，再从那里启动。此候选版使用临时签名，尚未经过 Apple 公证。

## 从 Mac 连接

1. 在 TabRelay 中点击 **配对新设备**。在手机或平板的蓝牙设置里选择你的 Mac，核对两端的配对码并确认。
2. 回到 TabRelay，点击 **刷新设备**，选中刚配对的设备。如果还想移动光标、点击、拖动或滚动，勾选 **共享触控板**。外接鼠标也使用这个选项。
3. 按 **⌘⌥P** 切到手机或平板，再按一次回到 Mac。点击 **切换快捷键** 右侧的组合键即可重新录制。界面语言可在窗口右上角的 **Language / 语言** 菜单切换。

<img src="docs/connection-settings-zh.png" width="460" alt="macOS 中文连接设置实图，可见配对新设备、切换快捷键和共享触控板选项">

**将 Command 映射为 Ctrl** 默认开启。在支持 Ctrl 快捷键的应用里，**⌘A** 可以全选，**⌘C** 可以复制。要单独调整某个组合键，打开 **自定义键盘映射**。下图展示了 Mac 按下 ⌘C、平板收到 Ctrl+C 的规则。三指导航还需要授予手势权限，并取决于接收设备是否支持相应快捷键。

<img src="docs/key-mappings-zh.png" width="460" alt="macOS 中文自定义键盘映射实图，示例规则将 Mac 的 Command+C 映射为平板的 Ctrl+C">

## macOS 蓝牙指针实验版

共享前在 **连接设置** 中打开 **指针输入方式**。用内置触控板时选 **触控板触点**，用外接鼠标时选 **鼠标原始位移**。两种模式都通过原有蓝牙连接发送位移，无需在平板上安装应用。共享窗口会显示实际使用的来源。外接鼠标未识别时自动回到系统指针。选择 **系统指针** 可以和原来的手感对比。

## 从源码构建

在 Mac 上安装 Xcode 命令行工具后，在项目根目录运行以下命令。

```sh
sh Tests/run.sh
zsh build.command
open build/TabRelay.app
```

使用 `./build.command --dmg` 生成安装映像 `build/release/TabRelay.dmg`。
