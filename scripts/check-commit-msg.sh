#!/bin/sh
# commit-msg hook: refuse a message that names an AI coding tool, which also
# catches attribution trailers such as "Co-Authored-By: <tool>". The history records the change and its
# reasons, not the tools used to make it.
#
#   scripts/check-commit-msg.sh <file with the commit message>
set -eu

msg="${1:?usage: check-commit-msg.sh <message file>}"
# Comment lines are stripped by git before the commit is made.
found=$(grep -v '^#' "$msg" \
  | grep -inE 'claude|anthropic|chatgpt|codex|copilot' \
  || true)
if [ -n "$found" ]; then
  echo "commit message names an AI coding tool:" >&2
  echo "$found" >&2
  exit 1
fi
