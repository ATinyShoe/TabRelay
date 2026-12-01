<p align="center"><img src="app/assets/tabrelay.png" width="80" height="80" alt="TabRelay 图标"></p>

# TabRelay

（我原本用 [KeyPad](https://toolbunch.com/) 把 Mac 的键盘转发到平板上，打开 DroidDeck，玩[《米塔 MiSide》](https://store.steampowered.com/app/2527500/MiSide/?l=schinese)。一切顺利，直到三天后 KeyPad 找我要 38 元，于是我花了两天，给自己做了个自用的平替。）

[English](README.md)

TabRelay 是给 Mac 用的工具：把 Mac 的键盘、触控板和鼠标通过蓝牙借给手机或平板。按一次快捷键切过去，再按一次回到 Mac。接收端只要支持蓝牙键盘和鼠标，配对就能用。

> **目前只支持 macOS。** 如果之后用的人多、确实有需求，会考虑开发 Windows 版。

**[下载 Mac 版（DMG）](https://github.com/ATinyShoe/TabRelay/releases/download/v0.9.0-rc.7/TabRelay.dmg)** · macOS 13 或更高版本 · 支持 Apple 芯片和 Intel

## 安装

打开磁盘映像，把 **TabRelay.app** 拖进 **应用程序**，再从那里启动。此候选版使用临时签名，尚未经过 Apple 公证。

## 从 Mac 连接

1. 在 TabRelay 中点击 **配对新设备**。在手机或平板的蓝牙设置里选择你的 Mac，核对两端的配对码并确认。
2. 回到 TabRelay，点击 **刷新设备**，选中刚配对的设备。如果还想移动光标、点击、拖动或滚动，分别勾选 **共享鼠标**、**共享触控板**，或只启用其中一种。
3. 按 **⌘⌥P** 切到手机或平板，再按一次回到 Mac。点击 **切换快捷键** 右侧的组合键即可重新录制。界面语言可在侧栏底部的 **EN / ZH** 按钮切换。

<img src="screenshots/connection-settings-zh.png" width="460" alt="macOS 中文连接设置：目标设备已连接，切换快捷键为 ⌃⌘K">

**Command → Ctrl** 默认开启。在支持 Ctrl 快捷键的应用里，**⌘A** 可以全选，**⌘C** 可以复制。共享时，**⌘M** 默认回到平板桌面（发送 Meta+H）。要单独调整某个组合键，打开 **自定义键盘映射**。下面的键盘页列出默认映射；在映射编辑器里添加的规则优先于预设。在「触控板 → 手势」里，可以选择双指轻点一次或连点两次来返回，也可以关闭双指返回。鼠标中键返回有独立开关。三指导航默认关闭。开启后，在共享窗口中三指上滑打开最近任务，下滑回到桌面。如果同一手势用于 Mac 的调度中心或应用程序窗口，可在系统设置的「触控板 → 更多手势」里将该系统动作改为四指。

<img src="screenshots/keyboard-settings-zh.png" width="460" alt="键盘页的默认映射：⌘ 发送 Ctrl、Esc 返回上一级、⌘M 回到桌面">

## macOS 蓝牙指针实验版

**连接设置** 中的「鼠标」和「触控板」分别提供原始位移和触点选项。关闭相应选项后，该设备使用系统指针。三种方式都通过同一条蓝牙连接发送，窗口会显示当前使用的来源。

| 输入方式 | 读取的数据 | 适用场景 |
| --- | --- | --- |
| 鼠标原始位移 | 外接鼠标报告的 X/Y 移动量，可设置常规和快速移动的发送间隔 | 通过 2.4 GHz 接收器或 USB 接入 Mac 的鼠标。收不到原始数据时自动使用系统指针 |
| 触控板触点 | 单指在触控板表面滑过的距离，乘以所选灵敏度 | 使用 Mac 触控板并希望单独调整手感 |
| 系统指针 | macOS 提供的指针移动事件 | 鼠标和触控板混用，或对比系统位移与原始位移的手感 |

<img src="screenshots/mouse-settings-zh.png" width="460" alt="鼠标页：原始位移、报告间隔，以及平滑指针移动和 8 位兼容选项">

<img src="screenshots/trackpad-settings-zh.png" width="460" alt="触控板页：按触点移动、灵敏度，以及双指返回手势">

## 项目目录

| 目录 | 内容 |
| --- | --- |
| `app/ui/` | 设置窗口前端，包括 HTML、CSS 和 JavaScript |
| `app/macos/` | 应用入口和配置。`bluetooth/` 负责蓝牙连接与 HID 报告，`input/` 负责键盘、鼠标与触控板输入，`settings/` 承载前端页面与自定义映射窗口。 |
| `app/macos/locales/` | 中英文翻译 |
| `Tests/` | 原生测试与运行脚本 |
| `app/assets/` | 应用图标（ICNS 和 PNG） |
| `screenshots/` | README 引用的图片 |
| `build/` | 编译生成的 Mac 应用 |

## 从源码构建

在 Mac 上安装 Xcode 命令行工具后，在项目根目录运行以下命令。

```sh
sh Tests/run.sh
zsh build.command
open build/TabRelay.app
```

使用 `./build.command --dmg` 生成安装映像 `build/release/TabRelay.dmg`。
