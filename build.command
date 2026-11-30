#!/bin/zsh
set -eu
cd "${0:A:h}"
app="$PWD/build/TabRelay.app"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
contents="$stage/TabRelay.app/Contents"
mkdir -p "$contents/MacOS"
cp Info.plist "$contents/"
mkdir -p "$contents/Resources"
COPYFILE_DISABLE=1 rsync -r --exclude='._*' Resources/ "$contents/Resources/"
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
  -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 -framework GameController -framework Cocoa -framework Carbon -framework IOBluetooth \
  Sources/*.m -o "$contents/MacOS/TabRelay"
codesign --force --sign "${TABRELAY_SIGN_IDENTITY:--}" --timestamp=none "$stage/TabRelay.app"
mkdir -p "$app/Contents/MacOS"
COPYFILE_DISABLE=1 rsync -r --exclude='._*' "$stage/TabRelay.app/" "$app/"
chmod +x "$app/Contents/MacOS/TabRelay"
codesign --verify --strict "$app"
echo "Built $app"
