#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/Modules Previews
xcrun actool --compile .build --platform macosx --minimum-deployment-target 14.0 --target-device mac Sources/Marks.xcassets >/dev/null
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path .build/Modules Sources/{Radar,Quota,Card}.swift Tests/{SampleData,Demo}.swift -o .build/demo
.build/demo "$@"
