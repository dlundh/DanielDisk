#!/bin/bash
# Renders docs/screenshot.png from demo data (Scripts/screenshot/main.swift) using the app's real views.
set -e
cd "$(dirname "$0")/.."
mkdir -p docs /tmp/ddshot
SRC=$(ls Sources/DanielDisk/*.swift | grep -v DanielDiskApp.swift)
swiftc -O -swift-version 5 -o /tmp/ddshot/render $SRC Scripts/screenshot/main.swift
/tmp/ddshot/render docs/screenshot.png
