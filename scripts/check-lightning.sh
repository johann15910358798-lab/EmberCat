#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$PROJECT_ROOT/.build/ModuleCache"
swiftc -O -swift-version 6 -module-cache-path "$PROJECT_ROOT/.build/ModuleCache" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchFlameAnimation.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchFlameShader.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchMatrixShader.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchLightningShader.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchPendulumShader.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchPendulumMotion.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/AppResources.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchLightningMaterial.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchLightningMotion.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchLightningControls.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchPendulumControls.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/MatrixCodeFlow.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchFlameRenderer.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchFlameSettings.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchDisplayProfile.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchFlameController.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchFlamePaletteEditor.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchMatrixControls.swift" \
    "$PROJECT_ROOT/Sources/EmberCat/NotchFlamePreviewController.swift" \
    "$PROJECT_ROOT/scripts/check-lightning-tuning.swift" \
    "$PROJECT_ROOT/scripts/check-lightning.swift" -o "$PROJECT_ROOT/.build/LightningCheck"
exec "$PROJECT_ROOT/.build/LightningCheck" "$@"
