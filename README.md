<p align="center"><img src="app/assets/tabrelay.png" width="80" height="80" alt="TabRelay icon"></p>

# TabRelay

[简体中文](README.zh-CN.md)

Lend your Mac’s keyboard, trackpad, and mouse to your phone or tablet over Bluetooth. Press one shortcut to switch over, then press it again to come back. All the receiving device needs is Bluetooth keyboard and mouse support.

**[Download for Mac (.dmg)](https://github.com/ATinyShoe/TabRelay/releases/download/v0.9.0-rc.7/TabRelay.dmg)** · macOS 13 or later · Apple silicon and Intel

## I just wanted to play MiSide

I used [KeyPad](https://toolbunch.com/) to connect my Mac’s keyboard and mouse to my tablet, fired up DroidDeck, and started playing [*MiSide*](https://store.steampowered.com/app/2527500/MiSide/?l=english). Three days later, KeyPad asked me to pay to keep using it.

So I picked up a side quest. I wrote a free alternative and called it **TabRelay**.

## Install

Open the disk image, drag **TabRelay.app** into **Applications**, and open it from there. This release candidate is ad-hoc signed and has not been notarized by Apple.

## Connect from a Mac

1. In TabRelay, click **Pair device**. Select your Mac in the phone or tablet’s Bluetooth settings and confirm the pairing code on both screens.
2. In TabRelay, click **Refresh** and select the device. Enable **Share mouse**, **Share trackpad**, or both if you also want to move the pointer, click, drag, and scroll.
3. Press **⌘⌥P** to start sharing. Press it again to return to your Mac. To choose a different shortcut, click the current shortcut in **Connection settings**.

<img src="screenshots/connection-settings.png" width="460" alt="TabRelay on macOS showing device pairing, the switch shortcut, and the Share trackpad option">

**Map Command to Ctrl** lets you keep using shortcuts such as **⌘A** for Select All and **⌘C** for Copy in apps that use Ctrl shortcuts. While sharing, **⌘M** sends Meta+H to open the tablet’s Home screen. Open **Key mappings…** to change individual combinations. In **Trackpad → Gestures**, choose a single or double two-finger tap for Back, or turn the gesture off. Middle-click Back has its own switch. Three-finger navigation is off by default. Enable it to swipe up for Recents or down for Home in the sharing window. If Mission Control or App Exposé uses the same swipe, choose four fingers for that system gesture in Trackpad settings.

<img src="screenshots/key-mappings.png" width="460" alt="The macOS key mapping editor with Command+C on the Mac mapped to Ctrl+C on the device">

## macOS pointer preview

In **Connection settings**, **Mouse** and **Trackpad** each have a movement source option. Turning the option off uses system pointer events for that device. All three options share the same Bluetooth connection. The sharing window shows the active source.

| Input | Movement source | When to use it |
| --- | --- | --- |
| Raw mouse | Relative X/Y movement from the external mouse, with separate normal and fast report intervals | A mouse connected to the Mac via a 2.4 GHz receiver or USB. Falls back to system events when raw movement is unavailable |
| Trackpad contacts | Single-finger travel across the trackpad, scaled by the selected sensitivity | Using the Mac trackpad with independent sensitivity |
| System pointer | Pointer movement events supplied by macOS | Switching between mouse and trackpad, or comparing how system and raw movement feel |

## Project layout

| Directory | Contents |
| --- | --- |
| `app/ui/` | HTML, CSS, and JavaScript for the settings window |
| `app/macos/` | App entry point and bundle metadata. `bluetooth/` handles the connection and HID reports, `input/` handles keyboard and pointer input, and `settings/` hosts the settings UI and mapping editor. |
| `app/macos/locales/` | English and Simplified Chinese strings |
| `Tests/` | Native tests and test runner |
| `app/assets/` | Application icons (ICNS and PNG) |
| `screenshots/` | README images |
| `build/` | Compiled Mac app |

## Build from source

On macOS, install Xcode Command Line Tools and run the following from the repository root.

```sh
sh Tests/run.sh
zsh build.command
open build/TabRelay.app
```

Use `./build.command --dmg` to create the disk image at `build/release/TabRelay.dmg`.
