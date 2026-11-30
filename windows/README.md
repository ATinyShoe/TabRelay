# TabRelay for Windows

Hardware preview for Windows 10 version 2004 or later and Windows 11 on x64. Requires a Bluetooth adapter with **LE peripheral** support. Pairing and latency still need testing on physical Windows PCs and mobile devices.

1. Unzip the Windows preview and open **TabRelay.exe**. The preview is unsigned.
2. Click **Start Bluetooth**, then find and pair the PC in your phone or tablet’s Bluetooth settings. Confirm any pairing prompts on both devices.
3. Once the phone subscribes to both keyboard and pointer reports, select its ID and click **Share input**. **Ctrl+Alt+P** switches back to the PC. Changing windows also stops sharing.

The focused sharing window forwards ordinary physical keys, mouse movement, buttons, and wheel input. A precision touchpad supplies the pointer and scroll events exposed by Windows. Three-finger navigation and custom key mappings are currently macOS features. If the app reports an unsupported adapter, this preview cannot advertise the keyboard and mouse on that adapter.

## Build and test

Install the .NET 8 SDK on Windows and run these commands from the repository root.

```powershell
dotnet run --project windows/Tests/ReportTests.csproj -c Release
dotnet run --project windows/TabRelay/TabRelay.Windows.csproj -c Release
```
