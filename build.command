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
cp App/Info.plist "$bundle/Contents/"
COPYFILE_DISABLE=1 rsync -r --exclude='._*' --exclude='.DS_Store' App/Resources/ "$bundle/Contents/Resources/"
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations \
  -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 \
  -framework GameController -framework Cocoa -framework Carbon -framework IOBluetooth \
  App/Sources/*.m -o "$bundle/Contents/MacOS/TabRelay"
codesign --force --sign "${TABRELAY_SIGN_IDENTITY:--}" --timestamp=none "$bundle"
codesign --verify --all-architectures --deep --strict "$bundle"
if [[ "${1:-}" == "--dmg" ]]; then
  ln -s /Applications "$stage/image/Applications"
  hdiutil makehybrid -hfs -hfs-volume-name TabRelay -o "$stage/layout.dmg" "$stage/image"
  hdiutil convert "$stage/layout.dmg" -format UDZO -o "$stage/TabRelay.dmg"
  hdiutil verify "$stage/TabRelay.dmg"
  mkdir -p build/release
  mv -f "$stage/TabRelay.dmg" build/release/TabRelay.dmg
  echo "Built build/release/TabRelay.dmg"
else
  mkdir -p build/TabRelay.app
  COPYFILE_DISABLE=1 rsync -r --delete --exclude='._*' "$bundle/" build/TabRelay.app/
  chmod +x build/TabRelay.app/Contents/MacOS/TabRelay
  codesign --verify --all-architectures --deep --strict build/TabRelay.app
  echo "Built build/TabRelay.app"
fi
