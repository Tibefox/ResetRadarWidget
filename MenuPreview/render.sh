#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Previews .build/Modules
xcrun actool --compile .build --platform macosx --minimum-deployment-target 14.0 --target-device mac Sources/Marks.xcassets >/dev/null
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path .build/Modules -D MENU_SNAPSHOT Sources/{Radar,Quota,QuotaPanel}.swift Tests/SampleData.swift MenuPreview/Render.swift -o .build/renderMenu
.build/renderMenu
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path .build/Modules Sources/{Radar,Quota,QuotaPanel,SmartAlerts}.swift Tests/SampleData.swift MenuPreview/CheckMenu.swift -o .build/menu-layout
.build/menu-layout
