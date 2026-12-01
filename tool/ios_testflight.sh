#!/bin/sh
# Builds the iPhone app and uploads it to App Store Connect (TestFlight).
#
#   tool/ios_testflight.sh              # build, sign and upload
#   tool/ios_testflight.sh --no-upload  # build and sign only: build/ios_release/ipa
#
# Raise the build number (the +N of `version:` in pubspec.yaml) before each
# upload; App Store Connect refuses a number it already has.
#
# The team has no registered devices, so Xcode cannot make the development
# profile that a signed archive needs. The archive is therefore built
# unsigned and signed for distribution on export (Apple's cloud-managed
# certificate, via the Apple account in Xcode). Firebase's prebuilt
# frameworks keep a leftover linker signature in an unsigned archive, which
# the export would carry over and App Store Connect rejects ("Invalid
# Signature"); it is removed first.
set -eu
cd "$(dirname "$0")/.."

destination=upload
[ "${1:-}" = "--no-upload" ] && destination=export

export LANG=en_US.UTF-8
# CocoaPods (for the printing plugin) is installed with `gem --user-install`.
export PATH="$HOME/.gem/ruby/2.6.0/bin:$PATH"

rm -rf build/ios_release
mkdir -p build/ios_release
archive=build/ios_release/Inventory.xcarchive

# Version, build number and pods from pubspec.yaml.
flutter build ios --release --config-only

xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$archive" CODE_SIGNING_ALLOWED=NO archive

for framework in "$archive"/Products/Applications/Runner.app/Frameworks/*.framework; do
  name=$(basename "$framework" .framework)
  if codesign -dv "$framework" 2>&1 | grep -q '^Identifier=arm64-apple$'; then
    codesign --remove-signature "$framework/$name"
    rm -rf "${framework:?}/_CodeSignature"
  fi
done

sed "s#<string>upload</string>#<string>$destination</string>#" \
  ios/ExportOptions.plist > build/ios_release/ExportOptions.plist
xcodebuild -exportArchive -archivePath "$archive" \
  -exportPath build/ios_release/ipa \
  -exportOptionsPlist build/ios_release/ExportOptions.plist \
  -allowProvisioningUpdates
