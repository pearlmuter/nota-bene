#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
swiftc Sources/Score.swift Sources/Export.swift Tests/Core.swift -o .build/core
.build/core
xmllint --noout .build/test.musicxml
.venv/bin/python Tests/Audio.py
.venv/bin/python Tests/Workflow.py
swiftc -DTESTING Sources/{Astra,Bridge,Editor,Export,Files,Fretboard,Performance,Score}.swift Tests/Integration.swift -o .build/integration
.build/integration
.venv/bin/python Tests/VerifyExports.py
