#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/Modules
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path .build/Modules Sources/{Radar,Quota,SmartAlerts}.swift Tests/Alerts.swift -o .build/alertChecks
.build/alertChecks
