#!/bin/bash
set -e

# Compile Swift app
swiftc -o OnlineCheck OnlineCheck.swift \
    -framework Cocoa \
    -framework Network \
    -target x86_64-apple-macos10.15

echo "Built: OnlineCheck"
echo "Run: ./OnlineCheck"