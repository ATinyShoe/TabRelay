<p align="center"><img src="docs/icon.png" width="80" height="80" alt="TabRelay 图标"></p>

# TabRelay

[English](README.md)

用电脑的键盘、触控板和鼠标，通过蓝牙直接操控手机或平板。按一次快捷键，把输入切到移动设备，再按一次，回到电脑。TabRelay 是 [KeyPad](https://toolbunch.com/) 的免费替代工具。手机或平板只要支持蓝牙键盘和鼠标，配对后就能用，无需安装应用。

| 下载 | 电脑要求 | 默认切换快捷键 |
| --- | --- | --- |
| [macOS 候选版](https://github.com/ATinyShoe/TabRelay/releases/tag/v0.9.0-rc.4) | macOS 13 或更高版本，支持 Apple 芯片和 Intel | ⌘ Command + ⌥ Option + P |
| [Windows 硬件预览版](https://github.com/ATinyShoe/TabRelay/releases/tag/v0.1.0-win-preview.1) | 64 位 Windows 10 2004 或更高版本、Windows 11，蓝牙适配器须支持低功耗蓝牙外设模式 | Ctrl + Alt + P |

## 从 Mac 连接

1. 解压并打开 **TabRelay.app**，点击 **配对新设备**。在手机或平板的蓝牙设置里选择你的 Mac，核对两端的配对码并确认。
2. 回到 TabRelay，点击 **刷新设备**，选中刚配对的设备。如果还想移动光标、点击、拖动或滚动，勾选 **共享触控板**。外接鼠标也使用这个选项。
3. 按 **⌘⌥P** 切到手机或平板，再按一次回到 Mac。点击 **切换快捷键** 右侧的组合键即可重新录制。界面语言可在窗口右上角的 **Language / 语言** 菜单切换。

<img src="docs/connection-settings-zh.png" width="460" alt="macOS 中文连接设置实图，可见配对新设备、切换快捷键和共享触控板选项">

**将 Command 映射为 Ctrl** 默认开启。在支持 Ctrl 快捷键的应用里，**⌘A** 可以全选，**⌘C** 可以复制。要单独调整某个组合键，打开 **自定义键盘映射**。下图展示了 Mac 按下 ⌘C、平板收到 Ctrl+C 的规则。三指导航还需要授予手势权限，并取决于接收设备是否支持相应快捷键。

<img src="docs/key-mappings-zh.png" width="460" alt="macOS 中文自定义键盘映射实图，示例规则将 Mac 的 Command+C 映射为平板的 Ctrl+C">

## macOS 蓝牙指针实验版

共享前在 **连接设置** 中打开 **指针输入方式**。用内置触控板时选 **触控板触点**，用外接鼠标时选 **鼠标原始位移**。两种模式都通过原有蓝牙连接发送位移，无需在平板上安装应用。共享窗口会显示实际使用的来源。外接鼠标未识别时自动回到系统指针。选择 **系统指针** 可以和原来的手感对比。

## 从 Windows 连接

解压并打开 **TabRelay.exe**，点击 **Start Bluetooth**，然后在手机或平板的蓝牙设置里与电脑配对。等设备出现在 TabRelay 列表中，选中它并点击 **Share input**。按 **Ctrl + Alt + P** 可以切回电脑，切换到其他窗口也会结束共享。

预览版支持键盘输入、指针移动、点击和滚动。Windows 构建和输入报告测试已通过，蓝牙配对及光标流畅度仍待真机验证。自定义键盘映射和三指导航目前仅在 macOS 版提供。[Windows 运行和构建说明（英文）](windows/README.md)

## 从源码构建

在 Mac 上安装 Xcode 命令行工具后，在项目根目录运行以下命令。

```sh
sh Tests/run.sh
zsh build.command
open build/TabRelay.app
```
