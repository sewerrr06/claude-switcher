#!/bin/sh
set -e
cd "$(dirname "$0")"
OUT="${TMPDIR:-/tmp}/claude-switcher-tests"
mkdir -p "$OUT"
swiftc -module-cache-path "$OUT/modules" -o "$OUT/tests" Sources/Core.swift Tests/main.swift
"$OUT/tests"
