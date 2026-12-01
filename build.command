#!/bin/zsh
set -eu
cd "${0:A:h}"
if (( $# > 1 )) || [[ -n "${1:-}" && "$1" != "--dmg" ]]; then
  echo "Usage: ./build.command [--dmg]" >&2
  exit 2
fi

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/image/TabRelay.app"
mkdir -p "$bundle/Contents"/{MacOS,Resources}
mkdir -p "$bundle/Contents/Resources/assets"
cp app/assets/TabRelay.icns "$bundle/Contents/Resources/"
cp app/assets/tabrelay.png "$bundle/Contents/Resources/assets/"
cp app/macos/Info.plist "$bundle/Contents/"
COPYFILE_DISABLE=1 rsync -r --exclude='._*' --exclude='.DS_Store' app/macos/locales/ "$bundle/Contents/Resources/"
COPYFILE_DISABLE=1 rsync -r --exclude='._*' --exclude='.DS_Store' app/ui/ "$bundle/Contents/Resources/ui/"
xcrun clang -fobjc-arc -Iapp/macos -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
  -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 \
  -framework WebKit -framework GameController -framework Cocoa -framework Carbon -framework IOBluetooth \
  app/macos/*.m app/macos/{bluetooth,input,settings}/*.m -o "$bundle/Contents/MacOS/TabRelay"
codesign --force --sign "${TABRELAY_SIGN_IDENTITY:--}" --timestamp=none "$bundle"
codesign --verify --all-architectures --deep --strict "$bundle"
if [[ "${1:-}" == "--dmg" ]]; then
  ln -s /Applications "$stage/image/Applications"
  hdiutil create -volname TabRelay -fs HFS+ -format UDZO \
    -srcfolder "$stage/image" "$stage/TabRelay.dmg"
  hdiutil verify "$stage/TabRelay.dmg"
  mkdir -p build/release
  mv -f "$stage/TabRelay.dmg" build/release/TabRelay.dmg
  echo "Built build/release/TabRelay.dmg"
else
  mkdir -p build/TabRelay.app
  COPYFILE_DISABLE=1 rsync -r --delete-excluded --delete --exclude='._*' "$bundle/" build/TabRelay.app/
  chmod +x build/TabRelay.app/Contents/MacOS/TabRelay
  codesign --verify --all-architectures --deep --strict build/TabRelay.app
  echo "Built build/TabRelay.app"
fi
