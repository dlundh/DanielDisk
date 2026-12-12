#!/bin/bash
# Prints what each Quick Win would remove and keep on this Mac. Deletes nothing.
set -e
cd "$(dirname "$0")/.."
mkdir -p /tmp/ddqw
SRC=$(ls Sources/DanielDisk/*.swift | grep -v DanielDiskApp.swift)
swiftc -O -swift-version 5 -o /tmp/ddqw/dryrun $SRC Scripts/quickwins_dryrun/main.swift
/tmp/ddqw/dryrun
