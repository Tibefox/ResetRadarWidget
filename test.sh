#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/Modules Previews
xcrun actool --compile .build --platform macosx --minimum-deployment-target 14.0 --target-device mac Sources/Marks.xcassets
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path .build/Modules -D RADAR_TEST Sources/{Radar,Quota,Card,Widget}.swift Tests/{SampleData,Check}.swift -o .build/checks
.build/checks "$@"
