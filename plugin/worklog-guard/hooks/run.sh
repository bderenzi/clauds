#!/bin/sh
# Launcher for worklog_guard.py: python3 if present, else a `python` that is >= 3.8.
# Without either it drains stdin and exits 0, so the hook silently does nothing.
# python3 runs without a version probe (one process per tool call); the script swallows
# its own failures, so an old python3 can only make the hook do nothing.
# macOS without Command Line Tools: /usr/bin/python3 is a stub that shows an install prompt
# on every call, so it is skipped (WORKLOG_GUARD_STUB_PYTHON overrides the stub path; tests).
case "$0" in
  */*) here=${0%/*} ;;
  *) here=. ;;
esac
py3=$(command -v python3 2>/dev/null)
if [ -n "$py3" ] && [ "$py3" = "${WORKLOG_GUARD_STUB_PYTHON:-/usr/bin/python3}" ] \
  && [ "$(uname 2>/dev/null)" = Darwin ] && ! xcode-select -p >/dev/null 2>&1; then
  py3=""
fi
if [ -n "$py3" ]; then
  exec "$py3" -I "$here/worklog_guard.py"
fi
if command -v python >/dev/null 2>&1 \
  && python -c 'import sys; sys.exit(sys.version_info < (3, 8))' </dev/null >/dev/null 2>&1; then
  exec python -I "$here/worklog_guard.py"
fi
cat >/dev/null
exit 0
