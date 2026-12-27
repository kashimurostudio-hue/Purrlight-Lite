#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project Purrlight.xcodeproj -scheme Purrlight -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "${DERIVED_DATA:-$PWD/build}" ARCHS=arm64 CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= ENABLE_CODE_COVERAGE=NO CLANG_ENABLE_CODE_COVERAGE=NO DEAD_CODE_STRIPPING=YES STRIP_INSTALLED_PRODUCT=YES ENABLE_TESTABILITY=NO 'OTHER_SWIFT_FLAGS=$(inherited) -DLOCAL_BACKLIGHT' build
codesign --verify --deep --strict "${DERIVED_DATA:-$PWD/build}/Build/Products/Release/Purrlight.app"
