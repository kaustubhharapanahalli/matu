#!/bin/sh
# Check that a version is ready to release, then print its release notes.
#
#   scripts/release-notes.sh 0.2.0 > notes.md
#
# Fails, printing what is wrong, unless:
#   - scripts/bundle.sh builds that VERSION (the app's Info.plist),
#   - MCPServer.serverVersion is the same (what matu-mcp reports), and
#   - CHANGELOG.md has a "## [<version>]" section with something in it.
# The release workflow runs it on the tag's version, so a release cannot ship
# with a stale version number or without notes.
set -eu
cd "$(dirname "$0")/.."

v="${1:?usage: release-notes.sh <version, e.g. 0.2.0>}"
fail=0

bundle=$(sed -n 's/^VERSION=//p' scripts/bundle.sh)
[ "$bundle" = "$v" ] || { echo "scripts/bundle.sh has VERSION=$bundle, not $v" >&2; fail=1; }

mcp=$(sed -n 's/.*static let serverVersion = "\(.*\)".*/\1/p' Sources/MatuCore/MCP/MCPServer.swift)
[ "$mcp" = "$v" ] || { echo "MCPServer.serverVersion is $mcp, not $v" >&2; fail=1; }

# The section runs from its heading to the next "## " heading.
notes=$(awk -v h="## [$v]" '
  index($0, h) == 1 { on = 1; next }
  on && /^## / { exit }
  on { print }
' CHANGELOG.md | sed '/./,$!d')
[ -n "$notes" ] || { echo "CHANGELOG.md has no \"## [$v]\" section, or it is empty" >&2; fail=1; }

[ "$fail" = 0 ] || exit 1
printf '%s\n' "$notes"
