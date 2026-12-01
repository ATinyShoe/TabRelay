#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -Wno-unused-parameter -framework Foundation -framework IOBluetooth \
  app/macos/bluetooth/Keyboard.m app/macos/AppLanguage.m app/macos/bluetooth/DeviceLink.m Tests/KeyboardTests.m -o "$scratch/tests"
"$scratch/tests" "$@"
if [ "$#" -eq 0 ]; then
  xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -framework Cocoa -framework Carbon \
    app/macos/input/Shortcut.m Tests/ShortcutTests.m -o "$scratch/shortcut-tests"
  "$scratch/shortcut-tests"
  xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -framework Cocoa -framework Carbon \
    app/macos/input/KeyMapping.m app/macos/bluetooth/Keyboard.m Tests/MappingTests.m -o "$scratch/mapping-tests"
  "$scratch/mapping-tests"
  xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -Wno-unused-parameter -framework Cocoa \
    app/macos/input/GestureSurface.m Tests/GestureTests.m -o "$scratch/gesture-tests"
  "$scratch/gesture-tests"
  xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -Wno-unused-parameter -framework GameController -framework Cocoa -framework CoreGraphics \
    app/macos/bluetooth/Keyboard.m app/macos/input/PointerCapture.m Tests/PointerTests.m -o "$scratch/pointer-tests"
  "$scratch/pointer-tests"
  xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -Wno-unused-parameter -framework Foundation -framework IOBluetooth \
    app/macos/bluetooth/Keyboard.m app/macos/AppLanguage.m app/macos/bluetooth/DeviceLink.m Tests/LinkTests.m -o "$scratch/link-tests"
  "$scratch/link-tests"
  xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
    -framework GameController -framework Cocoa -framework WebKit -framework Carbon -framework IOBluetooth \
    app/macos/AppLanguage.m app/macos/bluetooth/DeviceLink.m app/macos/input/GestureSurface.m app/macos/bluetooth/Keyboard.m app/macos/input/KeyMapping.m app/macos/settings/MappingEditor.m \
    app/macos/input/PointerCapture.m app/macos/input/Shortcut.m app/macos/settings/SettingsPage.m Tests/ForwardingTests.m -o "$scratch/forwarding-tests"
  cp -R app/macos/locales/*.lproj "$scratch/"
  "$scratch/forwarding-tests"
fi
