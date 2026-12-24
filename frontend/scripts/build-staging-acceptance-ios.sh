#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 2 || "$1" != /* || ! "$2" =~ ^[0-9]+$ ]]; then
  echo "Usage: bash scripts/build-staging-acceptance-ios.sh /absolute/build-directory build-number" >&2
  exit 2
fi

build_dir="$1"
build_number="$2"
frontend_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mkdir -p "$build_dir"
build_dir="$(cd "$build_dir" && pwd)"

# Keep the simulator acceptance settings together so a Studio build includes
# the normal entry point, owner-approved pairing, and all local offer options.
defines=(
  ENVIRONMENT=staging
  MERCHANT_DUAL_MODE_PREVIEW=true
  MERCHANT_OWNER_APPROVED_PAIRING=true
  MERCHANT_CENTRAL_PRINT_PREVIEW=false
  OFFERS_TEMPLATE_CATALOG_ENABLED=true
  OFFERS_MULTI_BRANCH_CAMPAIGNS_ENABLED=true
  OFFERS_BUY_GET_ENABLED=true
  OFFERS_MERCHANT_GIFT_ENABLED=true
  OFFERS_MEAL_BUNDLE_ENABLED=true
)
encoded_defines=()
for define in "${defines[@]}"; do
  encoded_defines+=("$(printf '%s' "$define" | /usr/bin/base64 -b 0)")
done
dart_defines="$(IFS=,; printf '%s' "${encoded_defines[*]}")"

printf '%s\n' "${defines[@]}" > "$build_dir/staging-acceptance-defines.txt"
cd "$frontend_dir/ios"
if ! xcodebuild \
  -workspace Runner.xcworkspace \
  -scheme Runner -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$build_dir/DerivedData" \
  -clonedSourcePackagesDirPath "$build_dir/SourcePackages" \
  -disableAutomaticPackageResolution -jobs 2 \
  "DART_DEFINES=$dart_defines" "FLUTTER_BUILD_NUMBER=$build_number" FLUTTER_BUILD_MODE=debug \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build \
  > "$build_dir/build.log" 2>&1; then
  echo "Xcode build failed. See $build_dir/build.log." >&2
  exit 1
fi

app="$build_dir/DerivedData/Build/Products/Debug-iphonesimulator/Runner.app"
grep -Fq "export DART_DEFINES=$dart_defines" "$build_dir/build.log"
actual_build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$app/Info.plist")"
if [[ "$actual_build" != "$build_number" ]]; then
  echo "Expected build $build_number, found $actual_build." >&2
  exit 1
fi
shasum -a 256 "$app/Frameworks/App.framework/App" > "$build_dir/flutter-binary.sha256"
printf '%s\n' "$app"
