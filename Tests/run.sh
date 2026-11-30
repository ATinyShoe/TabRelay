#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework Foundation -framework IOBluetooth \
  Sources/Keyboard.m Sources/DeviceLink.m Tests/KeyboardTests.m -o "$scratch/tests"
"$scratch/tests" "$@"
if [ "$#" -eq 0 ]; then
  xcrun clang -fobjc-arc -Wall -Wextra -framework Cocoa -framework Carbon \
    Sources/Shortcut.m Tests/ShortcutTests.m -o "$scratch/shortcut-tests"
  "$scratch/shortcut-tests"
  xcrun clang -fobjc-arc -Wall -Wextra -framework Cocoa -framework Carbon \
    Sources/KeyMapping.m Sources/Keyboard.m Tests/MappingTests.m -o "$scratch/mapping-tests"
  "$scratch/mapping-tests"
  xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework Cocoa \
    Sources/GestureSurface.m Tests/GestureTests.m -o "$scratch/gesture-tests"
  "$scratch/gesture-tests"
  xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework GameController -framework Cocoa -framework CoreGraphics \
    Sources/Keyboard.m Sources/PointerCapture.m Tests/PointerTests.m -o "$scratch/pointer-tests"
  "$scratch/pointer-tests"
  xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -framework Foundation -framework IOBluetooth \
    Sources/Keyboard.m Sources/DeviceLink.m Tests/LinkTests.m -o "$scratch/link-tests"
  "$scratch/link-tests"
  xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
    -framework GameController -framework Cocoa -framework Carbon -framework IOBluetooth \
    Sources/DeviceLink.m Sources/GestureSurface.m Sources/Keyboard.m Sources/KeyMapping.m Sources/MappingEditor.m \
    Sources/PointerCapture.m Sources/Shortcut.m Tests/ForwardingTests.m -o "$scratch/forwarding-tests"
  "$scratch/forwarding-tests"
fi
