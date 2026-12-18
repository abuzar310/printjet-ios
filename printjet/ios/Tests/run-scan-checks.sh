#!/bin/sh
# Builds and runs the eSCL (scanning) checks with plain swiftc: capability and status parsing
# against HP samples in Tests/ScanChecks/samples, and the ScanSettings builder. No iOS SDK needed.
set -e
cd "$(dirname "$0")/.."
out="${TMPDIR:-/tmp}/printjet-scan-checks"
swiftc -o "$out" Sources/PrintJet/Scan/ESCL.swift Tests/ScanChecks/main.swift
"$out" Tests/ScanChecks/samples
