#!/bin/sh
# Runs SwiftLint over the whole tree using the house-rule config at the
# repo root (.swiftlint.yml). Agents run this before committing Swift
# changes — the custom comment-hygiene/glyph/Date()/ForEach rules are
# `error` severity here (unlike the Xcode build-phase copy, which
# downgrades everything to warnings so it never blocks a build), so a
# nonzero exit from this script is a real, fixable violation, not noise.
set -e

cd "$(dirname "$0")/.."

if ! command -v swiftlint >/dev/null 2>&1; then
    echo "swiftlint not found — install with 'brew install swiftlint'" >&2
    exit 1
fi

swiftlint lint --config .swiftlint.yml --strict
