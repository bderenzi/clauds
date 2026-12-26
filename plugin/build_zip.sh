#!/usr/bin/env bash
# Builds worklog-guard-<version>.zip for claude.ai "Upload a plugin". Usage: plugin/build_zip.sh [folder]
# Without a folder, the zip goes to the build folder of the repository. build.sh also takes the plugin in
# the app from this zip, so the rules for its files are only here.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
out_dir="${1:-$root/build}"
mkdir -p "$out_dir"
out_dir=$(cd "$out_dir" && pwd)
cd "$root"
plugin="worklog-guard"
dir="plugin/$plugin"
version=$(plutil -extract version raw -o - "$dir/.claude-plugin/plugin.json")
# Without the claude program (as in CI) there is no validation.
if command -v claude >/dev/null 2>&1; then claude plugin validate "$dir"; fi
out="$out_dir/$plugin-$version.zip"
rm -f "$out"
# Ship only what the plugin needs: no dotfiles/dot-dirs (except .claude-plugin), caches or tests.
(cd "$dir" && find . \( -type d \( -name '__pycache__' -o \( -name '.*' ! -name '.' ! -name '.claude-plugin' \) \) -prune \) \
  -o -type f ! -name '.*' ! -name '*.pyc' ! -name '*_test.py' ! -name '*.test.ts' -print | sed 's|^\./||' | sort | zip -q "$out" -@)
echo "Built $out"
