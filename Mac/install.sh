#!/bin/zsh
# Builds Voice2Text (Release) and installs it to /Applications, then launches it.
# Signing comes from Config/Local.xcconfig (see Config/Base.xcconfig).
set -euo pipefail
cd "$(dirname "$0")"

xcodegen generate --quiet
xcodebuild -project Voice2Text.xcodeproj -scheme Voice2Text -configuration Release \
  -destination 'platform=macOS' -derivedDataPath DerivedData -allowProvisioningUpdates -quiet build

pkill -x Voice2Text 2>/dev/null && sleep 1 || true
rm -rf /Applications/Voice2Text.app
cp -R DerivedData/Build/Products/Release/Voice2Text.app /Applications/
open /Applications/Voice2Text.app
echo "Installed /Applications/Voice2Text.app"
