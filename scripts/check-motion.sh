#!/bin/sh
set -eu
cd "$(dirname "$0")/../GeoStemp/GeoStemp"
work=$(mktemp -d "${TMPDIR:-/tmp}/geostamp.motion.XXXXXX")
trap 'rm -rf "$work"' EXIT
xcrun swiftc -parse-as-library -default-isolation MainActor -module-cache-path "$work/cache" \
  Models/Walk.swift Models/GPSPoint.swift Models/MotionObservations.swift Models/WalkObservations.swift \
  Models/DTO/WalkDTOs.swift Models/DTO/WalkRouteDTO.swift ../../scripts/CheckMotion.swift -o "$work/check"
"$work/check" "$work/walk.store"
