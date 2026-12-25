#!/usr/bin/env bash
# Builds build/worklog-guard-<version>.zip for claude.ai "Upload a plugin". Usage: plugin/build_zip.sh
set -euo pipefail
cd "$(dirname "$0")/.."
plugin="worklog-guard"
dir="plugin/$plugin"
version=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$dir/.claude-plugin/plugin.json")
claude plugin validate "$dir"
mkdir -p build
out="$PWD/build/$plugin-$version.zip"
rm -f "$out"
# Ship only what the plugin needs: no dotfiles/dot-dirs (except .claude-plugin), caches or tests.
(cd "$dir" && find . \( -type d \( -name '__pycache__' -o \( -name '.*' ! -name '.' ! -name '.claude-plugin' \) \) -prune \) \
  -o -type f ! -name '.*' ! -name '*.pyc' ! -name '*_test.py' ! -name '*.test.ts' -print | sed 's|^\./||' | sort | zip -q "$out" -@)
echo "Built $out"
