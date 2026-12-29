#!/bin/bash
#
# Headless checks over dian's vault layer.
#
# No simulator needed. It compiles dian/Vault/*.swift against a small
# shim standing in for the SwiftUI-side symbols, then runs assertions against a
# real vault in a temp directory.
#
# Extend it whenever you touch the vault layer. swiftc is very slow here on
# large top-level code — keep new checks inside functions.
#
set -u
cd "$(dirname "$0")"
V="$(cd ../../dian/Vault && pwd)"

echo "compiling…"
xcrun swiftc -Onone -swift-version 5 -o vaulttest \
  "$V"/*.swift Shim.swift main.swift > compile.log 2>&1

if [ $? -ne 0 ]; then
  echo "COMPILE FAILED"
  head -40 compile.log
  exit 1
fi

echo "running…"
./vaulttest
