#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/Modules
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path .build/Modules -D RADAR_TAP_TEST Sources/{App,SmartAlerts,Quota,QuotaPanel,Radar,PanelPlacement,QuotaWindow}.swift Tests/{Taps,PanelChecks}.swift -o .build/tapChecks
.build/tapChecks
