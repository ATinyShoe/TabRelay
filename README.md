<p align="center"><img src="app/assets/tabrelay.png" width="80" height="80" alt="TabRelay icon"></p>

# TabRelay

[简体中文](README.zh-CN.md)

(Lent my Mac’s keyboard to a tablet with [KeyPad](https://toolbunch.com/) and played [*MiSide*](https://store.steampowered.com/app/2527500/MiSide/?l=english) for three days. On day four it asked for ¥38 — so I spent two days writing a free one.)

TabRelay is a tool for the Mac: it lends your Mac’s keyboard, trackpad, and mouse to your phone or tablet over Bluetooth. Press one shortcut to switch over, and press it again to come back.

> **macOS only, for now.** If enough people use it and ask for it, a Windows version is on the table.

**[Download for Mac (.dmg)](https://github.com/ATinyShoe/TabRelay/releases/download/v1.0.5/TabRelay.dmg)** · macOS 13 or later · Apple silicon and Intel

If it saves you the ¥38, a [star](https://github.com/ATinyShoe/TabRelay) goes a long way.

## Install

Open the disk image, drag **TabRelay.app** into **Applications**, and open it from there. This build is ad-hoc signed and has not been notarized by Apple.

macOS blocks the first launch and offers **Move to Trash**. Open **System Settings → Privacy & Security**, scroll to the bottom of the window, and click **Open Anyway**, then confirm.

## Connect from a Mac

1. In TabRelay, click **Pair device**. Select your Mac in the phone or tablet’s Bluetooth settings and confirm the pairing code on both screens.
2. In TabRelay, click **Refresh** and select the device.
3. Press **⌘⌥P** to start sharing. Press it again to return to your Mac.

**Map Command to Ctrl** is on by default, so **⌘C** and friends still work on the device. Everything else is in **Key mappings…** and **Trackpad → Gestures**.

<p align="center"><img src="screenshots/connection-settings.png" width="400" alt="The Connection page: target device, switch shortcut, and current input"> <img src="screenshots/keyboard-settings.png" width="400" alt="The Keyboard page: default key mappings"></p>

<p align="center"><img src="screenshots/mouse-settings.png" width="400" alt="The Mouse page: raw movement, report interval, and pointer options"> <img src="screenshots/trackpad-settings.png" width="400" alt="The Trackpad page: sensitivity and the two-finger Back gesture"></p>

## How it works

<img src="screenshots/how-it-works.jpg" width="860" alt="Mouse movement is read on the Mac, encoded as an HID report, and sent to the tablet over Bluetooth">

## Build from source

On macOS, install Xcode Command Line Tools and run the following from the repository root.

```sh
sh Tests/run.sh
zsh build.command
open build/TabRelay.app
```

Use `./build.command --dmg` to create the disk image at `build/release/TabRelay.dmg`.

## License

MIT — see [LICENSE](LICENSE).
