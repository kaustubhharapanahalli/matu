#!/bin/sh
# One command that decides whether the tree is fit to commit.
# Fails on the first problem; prints what failed.
set -eu
cd "$(dirname "$0")/.."

# With only the Command Line Tools installed, SwiftPM does not always hand the
# Swift Testing macro plugin to the compiler: clean builds then fail with
# "plugin for module 'TestingMacros' not found". Passing the path explicitly
# makes the build independent of what happens to be cached in .build/.
TESTING_PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
SWIFT_FLAGS=""
if [ -d "$TESTING_PLUGINS" ]; then
  SWIFT_FLAGS="-Xswiftc -plugin-path -Xswiftc $TESTING_PLUGINS"
fi

echo "==> build"
# shellcheck disable=SC2086
swift build $SWIFT_FLAGS

echo "==> tests (unit + functional)"
# shellcheck disable=SC2086
swift test $SWIFT_FLAGS

echo "==> markdown formatting"
if command -v prettier >/dev/null 2>&1; then
  # Fail loudly outside a git work tree: an empty file list would otherwise
  # "pass" without checking anything.
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "markdown check needs a git work tree (git ls-files)" >&2
    exit 1
  fi
  files=$(git ls-files --cached --others --exclude-standard '*.md' | grep -v '^journal.md$' || true)
  if [ -n "$files" ]; then
    # shellcheck disable=SC2086
    prettier --check $files
  fi
else
  echo "prettier not installed: npm install -g prettier@3" >&2
  exit 1
fi

echo "==> all checks passed"
