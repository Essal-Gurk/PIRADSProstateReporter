#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/ModuleCache
if [[ -f Resources/PI-RADS-sector-reference.svg ]]; then
  xmllint --noout Resources/PI-RADS-sector-reference.svg
fi
xcrun swiftc \
  -module-cache-path "$PWD/.build/ModuleCache" \
  Sources/Models.swift Sources/SectorGeometry.swift Tests/CoreLogicTests.swift \
  -o .build/CoreLogicTests
.build/CoreLogicTests
xcrun swiftc \
  -module-cache-path "$PWD/.build/ModuleCache" \
  -D REPORTER_TESTS \
  Sources/Models.swift Sources/SectorGeometry.swift Sources/SectorReferenceAsset.swift \
  Sources/ReporterLanguage.swift Sources/ReportPDF.swift Sources/ReportNarrative.swift Tests/ReportPDFSmokeTest.swift \
  -o .build/ReportPDFSmokeTest
.build/ReportPDFSmokeTest
xcrun swiftc \
  -module-cache-path "$PWD/.build/ModuleCache" \
  Sources/ReportDOCX.swift Tests/ReportDOCXSmokeTest.swift \
  -o .build/ReportDOCXSmokeTest
.build/ReportDOCXSmokeTest
