<p align="center"><img src="docs/icon.png" width="80" height="80" alt="TabRelay icon"></p>

# TabRelay

[简体中文](README.zh-CN.md)

Use your computer’s keyboard, trackpad, and mouse to control a phone or tablet over Bluetooth. Press one shortcut to switch to the device and press it again to return. TabRelay is a free alternative to [KeyPad](https://toolbunch.com/). The receiving device just needs Bluetooth keyboard and mouse support.

| Download | Computer | Default shortcut |
| --- | --- | --- |
| [macOS release candidate](https://github.com/ATinyShoe/TabRelay/releases/tag/v0.9.0-rc.4) | macOS 13+, Apple silicon or Intel | Command + Option + P |
| [Windows hardware preview](https://github.com/ATinyShoe/TabRelay/releases/tag/v0.1.0-win-preview.1) | Windows 10 version 2004+ or Windows 11, x64, with a Bluetooth LE peripheral-capable adapter | Ctrl + Alt + P |

## Connect from a Mac

1. Unzip the download, open **TabRelay.app**, and click **Pair device**. Select your Mac in the phone or tablet’s Bluetooth settings and confirm the pairing code on both screens.
2. In TabRelay, click **Refresh** and select the device. Enable **Share trackpad** if you also want to move the pointer, click, drag, and scroll.
3. Press **⌘⌥P** to start sharing. Press it again to return to your Mac. To choose a different shortcut, click the current shortcut in **Connection settings**.

<img src="docs/connection-settings.png" width="460" alt="TabRelay on macOS showing device pairing, the switch shortcut, and the Share trackpad option">

**Map Command to Ctrl** lets you keep using shortcuts such as **⌘A** for Select All and **⌘C** for Copy in apps that use Ctrl shortcuts. Open **Key mappings…** to change individual combinations. Three-finger navigation also needs gesture permission and support from the receiving device.

<img src="docs/key-mappings.png" width="460" alt="The macOS key mapping editor with Command+C on the Mac mapped to Ctrl+C on the device">

## macOS pointer preview

In **Connection settings**, open **Pointer input** before sharing. Choose **Trackpad contacts** for one-finger movement or **Raw mouse** for an external mouse. **System pointer** restores the original behavior. The two alternate modes send measured deltas without splitting a sample for smoothing. If a raw mouse is unavailable, the app uses the system pointer. Each mode uses the same Bluetooth connection.

## Connect from Windows

Unzip the preview, open **TabRelay.exe**, and click **Start Bluetooth**. Pair the PC from the phone or tablet. When the device appears in TabRelay, select it and click **Share input**. Press **Ctrl + Alt + P** to switch back. Switching away from the sharing window also returns control to the PC.

The preview forwards keys, pointer movement, clicks, and scrolling. The build and input report tests run on Windows. Pairing and pointer responsiveness still need testing on physical devices. [Windows setup and build instructions](windows/README.md)

## Build from source

On macOS, install Xcode Command Line Tools and run the following from the repository root.

```sh
sh Tests/run.sh
zsh build.command
open build/TabRelay.app
```
