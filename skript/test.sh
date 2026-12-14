#!/bin/bash
# Kör nivå 1 (swift test). Med bara kommandoradsverktygen ligger Swift Testing
# utanför sökvägen, så ramverket pekas ut här. Med full Xcode skadar flaggorna inte.
# Se "Avvikelser" i docs/design.md. Argument skickas vidare till swift test.
set -euo pipefail
cd "$(dirname "$0")/.."
UTV="$(xcode-select -p)"
F="$UTV/Library/Developer/Frameworks"
L="$UTV/Library/Developer/usr/lib"
FLAGGOR=()
if [ -d "$F/Testing.framework" ]; then
  FLAGGOR+=(-Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F")
  [ -d "$L" ] && FLAGGOR+=(-Xlinker -rpath -Xlinker "$L")
fi
exec swift test "${FLAGGOR[@]}" "$@"
