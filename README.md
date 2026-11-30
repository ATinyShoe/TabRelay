<p align="center"><img src="docs/icon.png" width="96" height="96" alt="TabRelay app icon"></p>

# TabRelay

Control your phone or tablet over Bluetooth with your Mac’s keyboard, trackpad, or mouse. TabRelay is a free alternative to [KeyPad](https://toolbunch.com/) for sharing input. Your device pairs with the Mac as a Bluetooth keyboard and mouse, so there’s no companion app to install.

**macOS 13 or later · Apple silicon and Intel** · [Download for macOS](https://github.com/ATinyShoe/TabRelay/releases)

## Get started

1. Unzip the download and open **TabRelay.app**. Click **Pair device** and select your Mac in the phone or tablet’s Bluetooth settings. Confirm the pairing code on both screens.
2. Select the paired device in TabRelay. Enable **Share trackpad** to move the pointer, click, drag, and scroll with your trackpad or mouse.
3. Press **⌘⌥P** to switch input to the device. Press it again to return to your Mac. You can change the shortcut and remap keys in **Connection settings**.

Keyboard and pointer input work on devices that accept Bluetooth HID. Three-finger navigation depends on macOS gesture permissions and the shortcuts supported by the target device.

## Build from source

On a Mac with Xcode Command Line Tools installed, run the following from the repository root. The build produces a locally signed universal app.

```sh
zsh build.command
open build/TabRelay.app
```

To run the offline tests, use `sh Tests/run.sh`.
