#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/verification/scroll
swiftc -O Sources/StatsBar/Screenshot/ScrollStitcher.swift Sources/StatsBar/Screenshot/ScrollCaptureSession.swift scripts/verify-scroll.swift -o build/verification/scroll/verify-scroll
build/verification/scroll/verify-scroll | tee build/verification/scroll/harness.log
swiftc -O -parse-as-library Sources/StatsBar/Screenshot/*.swift Sources/StatsBar/Screenshot/Annotation/*.swift Sources/StatsBar/Launcher/HotkeyConfig.swift scripts/verify-scroll-ui.swift -o build/verification/scroll/verify-scroll-ui
build/verification/scroll/verify-scroll-ui | tee build/verification/scroll/ui-check.log
