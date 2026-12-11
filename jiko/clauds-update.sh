#!/bin/bash
# clauds-update: keeps Clauds Local (com.acompahealth.clauds) current with upstream Clauds, on jiko.
# Runs as the studioctl job `clauds-update` (jiko/studio.yaml, daily 04:45). It needs nobody to watch it.
# Same shape as VoiceInk's jiko/voiceink-update.sh.
#
#  1. Fetches upstream (codeFi/clauds) tags. The newest release tag (vX.Y.Z) is the base.
#  2. Nothing to do when `acompa` already contains that tag, was built last time, and that build is installed.
#  3. Otherwise, in its own worktree, it rebases `acompa` onto the tag, builds with scripts/acompa-release.sh
#     --publish (Developer ID, notarized, stapled, Sparkle appcast on svc:apps, so other Macs update themselves)
#     and pushes `acompa` to origin (bderenzi/clauds) with --force-with-lease.
#     When the rebase stops on conflicts, a headless Claude Code agent resolves them through jiko/agent-resolve.sh
#     (shared with sure-update and voiceink-update; read its header): the agent runs no commands, only edits the
#     conflicted files from context the script writes for each pass, sandboxed (sandbox-exec), --restricted, from
#     outside the worktree, as the bot login when ~/.config/studio/agent-claude/oauth-token exists. The script runs
#     every git command (hooks, fsmonitor, external diff off), checks each pass, and at most once per upstream tag
#     (state.json agent_tag), within CLAUDS_AGENT_TIMEOUT (3600 s). Afterwards it checks the result itself:
#     rebase finished, clean tree, the tag is an ancestor, the same commit subjects in the same order, no conflict
#     markers, no file changed against the tag that our commits do not touch, our signing/release tooling (jiko/,
#     acompa/, scripts/acompa-release.sh, release/ExportOptions.acompa.plist) byte-identical to acompa's, and it
#     writes the range-diff (old commits vs resolved) under ~/studio/data/clauds-update/agent/. Only then does it
#     build (the build is the test), push and install, and it sends one kwetu-notify (tag, files, range-diff). If
#     the agent or a check fails: the rebase is aborted, nothing is installed, red status plus one notice with the
#     agent's summary.
#  4. Installs into /Applications only while Clauds Local is not running (it moves Claude's files when it switches
#     accounts, so it is never killed, and no Apple Events are sent: they could raise a macOS prompt). While it
#     runs, the running app offers the same build through Sparkle; the job installs the staged build on a later
#     run if it is still needed. It never launches the app and never touches Claude.app or any data folder.
#
# Any failure (unresolved conflict, build, notarization, push) installs nothing and keeps the old app. It writes
# ~/studio/status/clauds-update.json (jiko.job-status/v1) with ok=false and no snapshot_time, so the dash and the
# menu bar show it red. Logs: `studioctl logs clauds-update`.
#
# Env: CLAUDS_REPO (default ~/src/personal/clauds), CLAUDS_UPDATE_FORCE=1 (rebuild even when up to date),
# CLAUDS_AGENT=0 (no agent: a conflict just goes red and notifies), CLAUDS_AGENT_MODEL (opus),
# CLAUDS_AGENT_TIMEOUT (seconds), CLAUDS_AGENT_CLAUDE_DIR, JIKO_STATUS_DIR.
set -uo pipefail

REPO="${CLAUDS_REPO:-$HOME/src/personal/clauds}"
STATE_DIR="$HOME/studio/data/clauds-update"
WT="$STATE_DIR/worktree"
STATE="$STATE_DIR/state.json"
PRODUCT="Clauds Local"
STAGED="$STATE_DIR/staged/$PRODUCT.app"   # last good notarized build, kept until installed
STATUS_DIR="${JIKO_STATUS_DIR:-$HOME/studio/status}"
STATUS="$STATUS_DIR/clauds-update.json"
APP="/Applications/$PRODUCT.app"
OURS="acompa"
FORCE="${CLAUDS_UPDATE_FORCE:-0}"
AGENT_DIR="$STATE_DIR/agent"
AGENT_TIMEOUT="${CLAUDS_AGENT_TIMEOUT:-3600}"
# Our own files that run with the signing keys or decide what ships: an agent's rebase must leave them as acompa has them.
TOOLING="jiko acompa scripts/acompa-release.sh release/ExportOptions.acompa.plist"

export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:$HOME/.local/bin"
[ -d /Applications/Xcode-27.2.0.app ] && export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-27.2.0.app/Contents/Developer}"

mkdir -p "$STATE_DIR" "$STATUS_DIR"
STARTED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
STATUS_WRITTEN=0
log() { printf '%s %s\n' "$(date '+%H:%M:%S')" "$*"; }

app_field() { [ -f "$1/Contents/Info.plist" ] && /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }

# write_status <exit code> <message>: jiko.job-status/v1. On success snapshot_time = now (the dash's
# freshness rule). On failure there is no snapshot_time, so the dash shows it down (red).
write_status() {
    STATUS_WRITTEN=1
    local code="$1" msg="$2" now
    now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    jq -n --arg started "$STARTED" --arg finished "$now" --argjson code "$code" --arg msg "$msg" \
        --arg tag "${TAG:-}" --arg version "$(app_field "$APP" CFBundleShortVersionString)" \
        --arg build "$(app_field "$APP" CFBundleVersion)" '
        {schema: "jiko.job-status/v1", job: "clauds-update", started_at: $started, finished_at: $finished,
         ok: ($code == 0), exit_code: $code, message: $msg, repo: "bderenzi/clauds (acompa)",
         upstream_tag: $tag, installed_version: $version, installed_build: $build}
        + (if $code == 0 then {snapshot_time: $finished} else {} end)' >"$STATUS.tmp" && mv -f "$STATUS.tmp" "$STATUS"
}
fail() {
    log "FAILED: $*"
    write_status 1 "$*"
    exit 1
}
notify() {   # notify <key> <title> <body>: one kwetu-notify notice per distinct key
    [ "$(state_get notified)" = "$1" ] && return 0
    /usr/local/bin/kwetu-notify --source clauds-update --thread clauds-update "$2" "$3" >/dev/null 2>&1
    log "kwetu-notify exit $? ($2)"
    state_set --arg k "$1" '.notified=$k'
}
trap 'rc=$?; [ "$STATUS_WRITTEN" = 1 ] || [ "$rc" = 0 ] || write_status "$rc" "exited $rc before finishing; see studioctl logs clauds-update"' EXIT

state_get() { [ -f "$STATE" ] && jq -r --arg k "$1" '.[$k] // empty' "$STATE" 2>/dev/null || true; }
state_set() {
    local tmp="$STATE.tmp"
    { [ -f "$STATE" ] && cat "$STATE" || echo '{}'; } | jq "$@" >"$tmp" && mv -f "$tmp" "$STATE"
}
g() { git -C "$REPO" "$@"; }

# Which commit is the real tip of <branch>: the local branch or origin's? A job that pushed but could not
# move the local branch leaves the local one at the pre-rebase sha (recorded as from_<branch>).
source_of() {
    local b="$1" loc org
    loc="$(g rev-parse -q --verify "refs/heads/$b" || true)"
    org="$(g rev-parse -q --verify "refs/remotes/origin/$b" || true)"
    if [ -z "$loc" ]; then echo "$org"; return; fi
    if [ -z "$org" ] || [ "$loc" = "$org" ] || g merge-base --is-ancestor "$org" "$loc"; then echo "$loc"; return; fi
    if g merge-base --is-ancestor "$loc" "$org" || [ "$loc" = "$(state_get "from_$b")" ]; then echo "$org"; return; fi
    echo ""
}

# Moves local <branch> to <sha>: directly when no worktree has it checked out, else with `reset --keep` in that
# worktree when it is clean and still at <old>. Otherwise it leaves it alone (source_of copes next time).
move_local() {
    local b="$1" new="$2" old="$3" wt
    wt="$(g worktree list --porcelain | awk -v ref="refs/heads/$b" '/^worktree /{w=substr($0,10)} $0=="branch "ref{print w}')"
    if [ -z "$wt" ]; then
        g branch -f "$b" "$new" >/dev/null && return
    elif [ -z "$(git -C "$wt" status --porcelain --untracked-files=no)" ] && [ "$(git -C "$wt" rev-parse HEAD)" = "$old" ]; then
        git -C "$wt" reset -q --keep "$new" && return
    fi
    log "note: local $b not moved (checked out with changes in $wt); origin/$b is the new tip"
}

# install_staged: replaces /Applications/Clauds Local.app with the staged build, only while it is not running.
# Returns 1 (not an error) when the app runs.
install_staged() {
    pgrep -f "$APP/Contents/MacOS/" >/dev/null && return 1
    rm -rf "/Applications/.$PRODUCT.app.new"
    ditto "$STAGED" "/Applications/.$PRODUCT.app.new" || return 2
    rm -rf "$APP" && mv "/Applications/.$PRODUCT.app.new" "$APP" || return 2
    return 0
}
# install_or_defer <message on success>
install_or_defer() {
    install_staged; local rc=$?
    case "$rc" in
        0) write_status 0 "$1"; log "installed" ;;
        1) write_status 0 "built $BUILT_BUILD; $PRODUCT is running, so it offers the update itself (Sparkle); install retried next run"
           log "app is running; left to Sparkle" ;;
        *) fail "could not copy the staged build into /Applications" ;;
    esac
}

# 1. What is there to do? ------------------------------------------------------------------------------------------
log "fetching upstream and origin"
g fetch -q upstream --tags --prune || fail "git fetch upstream failed"
g fetch -q origin --prune || fail "git fetch origin failed"
TAG="$(g tag -l 'v[0-9]*' --sort=-v:refname | grep -E '^v[0-9]+(\.[0-9]+)*$' | head -n 1)"
[ -n "$TAG" ] || fail "no upstream release tag found"
O_SRC="$(source_of "$OURS")"; [ -n "$O_SRC" ] || fail "$OURS: local and origin have diverged; sort it out by hand"

BUILT_SHA="$(state_get built_sha)"
BUILT_BUILD="$(state_get built_build)"
INSTALLED_BUILD="$(app_field "$APP" CFBundleVersion)"
NEEDS_REBASE=0
g merge-base --is-ancestor "$TAG" "$O_SRC" || NEEDS_REBASE=1
log "upstream $TAG; $OURS ${O_SRC:0:12}; last built ${BUILT_SHA:0:12} ($BUILT_BUILD); installed ${INSTALLED_BUILD:-none}"

if [ "$NEEDS_REBASE" = 0 ] && [ "$O_SRC" = "$BUILT_SHA" ] && [ "$FORCE" != 1 ]; then
    if [ -n "$BUILT_BUILD" ] && [ "$INSTALLED_BUILD" != "$BUILT_BUILD" ] && [ -d "$STAGED" ]; then
        log "installing the staged build $BUILT_BUILD"
        install_or_defer "installed $BUILT_BUILD (upstream $TAG)"
        exit 0
    fi
    write_status 0 "up to date: upstream $TAG, build ${INSTALLED_BUILD:-?}"
    log "up to date"
    exit 0
fi

# Conflicts -----------------------------------------------------------------------------------------------------------
. "$(cd "$(dirname "$0")" && pwd)/agent-resolve.sh"
AR_WT="$WT" AR_DIR="$AGENT_DIR" AR_JOB="clauds-update" AR_MODEL="${CLAUDS_AGENT_MODEL:-opus}" AR_TIMEOUT="$AGENT_TIMEOUT"
AR_OWNER_DIR="${CLAUDS_AGENT_CLAUDE_DIR:-$HOME/.claude-personal-dimagi}" AR_PROTECT="$TOOLING"
w() { ar_git "$@"; }   # the worktree's git, always with hooks, fsmonitor and external diff off
AGENT_RESOLVED=0 AGENT_FILES=""
# check_agent_rebase: the script's own verdict on the agent's rebase. Prints why not, or nothing.
check_agent_rebase() {
    local n bad extra
    if ar_in_rebase; then echo "the rebase is not finished"; return 1; fi
    [ -z "$(w status --porcelain --untracked-files=no)" ] || { echo "the worktree has uncommitted changes"; return 1; }
    w merge-base --is-ancestor "$TAG" HEAD || { echo "HEAD does not contain $TAG"; return 1; }
    n="$(w rev-list --count "$TAG..HEAD")"
    [ "$n" = "$(g rev-list --count "$OLD_BASE..$O_SRC")" ] || { echo "HEAD carries $n commits, not our $(g rev-list --count "$OLD_BASE..$O_SRC")"; return 1; }
    [ "$(g log --reverse --format=%s "$OLD_BASE..$O_SRC")" = "$(w log --reverse --format=%s "$TAG..HEAD")" ] \
        || { echo "commit subjects differ from $OURS (dropped, reordered or reworded commits)"; return 1; }
    bad="$(w diff --no-ext-diff --no-textconv "$TAG" HEAD | grep -nE '^\+(<{7}|>{7})( |$)|^\+={7}$' | head -n 3)"
    [ -z "$bad" ] || { echo "conflict markers left: $bad"; return 1; }
    extra="$(comm -23 <(w diff --name-only "$TAG" HEAD | sort) <(g diff --name-only "$OLD_BASE" "$O_SRC" | sort) | head -n 5 | tr '\n' ' ')"
    [ -z "$extra" ] || { echo "files changed against $TAG that $OURS never touched: $extra"; return 1; }
    extra="$(w diff --name-only "$O_SRC" HEAD -- $TOOLING | tr '\n' ' ')"
    [ -z "$extra" ] || { echo "release tooling differs from $OURS: $extra"; return 1; }
    return 0
}
resolve_conflicts() {
    local stopped files why=""
    stopped="$(w log -1 --format='%h %s' REBASE_HEAD 2>/dev/null || true)"
    files="$(w diff --name-only --diff-filter=U | tr '\n' ' ')"
    [ "${CLAUDS_AGENT:-1}" = 0 ] && why="CLAUDS_AGENT=0"
    [ -z "$why" ] && [ "$(state_get agent_tag)" = "$TAG" ] && why="an agent already tried $TAG on $(state_get agent_at)"
    [ -z "$why" ] && ! command -v claude >/dev/null && why="claude is not on PATH"
    [ -z "$why" ] && ! command -v sandbox-exec >/dev/null && why="sandbox-exec is missing"
    if [ -n "$why" ]; then
        w rebase --abort
        notify "conflict-$TAG-$O_SRC" "Clauds Local update needs a look" "Rebase of $OURS onto $TAG has conflicts (at: $stopped; files: $files). No agent: $why. Nothing installed."
        fail "rebase of $OURS onto $TAG has conflicts (at: $stopped; files: $files); no agent ($why); nothing installed"
    fi
    state_set --arg t "$TAG" --arg at "$(date '+%Y-%m-%d %H:%M')" '.agent_tag=$t | .agent_at=$at'
    write_status 1 "agent resolving rebase conflicts onto $TAG (started $(date '+%H:%M'); $AGENT_DIR)"; STATUS_WRITTEN=0
    AR_UPSTREAM_RANGE="$OLD_BASE..$TAG"
    AR_BRIEF="The worktree is Brian's fork of Clauds (a Swift macOS menu bar app; upstream codeFi/clauds). The job is
rebasing our $(g rev-list --count "$OLD_BASE..$O_SRC") commits from branch $OURS (the \"Clauds Local\" build: own bundle id,
Developer ID signing, notarization, a Sparkle feed on jiko) from upstream $OLD_BASE onto upstream release $TAG.
Never drop our behaviour; never change jiko/, acompa/, scripts/acompa-release.sh or release/ExportOptions.acompa.plist.
The job builds the app afterwards, so a resolution must compile."
    if ar_resume && why="$(check_agent_rebase)"; then
        AGENT_RESOLVED=1 AGENT_FILES="$AR_FILES"
        w range-diff --no-color --no-ext-diff "$OLD_BASE..$O_SRC" "$TAG..HEAD" >"$AR_RUN/range-diff.txt" 2>&1
        log "agent's rebase accepted after $AR_PASSES pass(es); resolved $AGENT_FILES; range-diff $AR_RUN/range-diff.txt"
        return 0
    fi
    why="${why:-$AR_WHY}"
    if [ "$AR_QUARANTINE" = 1 ]; then
        rm -rf "$WT"; g worktree prune   # git metadata was touched: never run git in it again; next run makes a fresh one
        why="$why; worktree deleted"
    else
        w rebase --abort >/dev/null 2>&1
    fi
    notify "agent-$TAG-$O_SRC" "Clauds Local update needs a look" "The agent did not finish the rebase onto $TAG safely: $why. Nothing installed. Agent: $(printf '%s' "${AR_SUMMARY:-no summary}" | head -c 900) (files in ${AR_RUN:-$AGENT_DIR})"
    fail "agent could not resolve the rebase onto $TAG: $why; nothing installed (${AR_RUN:-$AGENT_DIR})"
}

# 2. Rebase in our own worktree --------------------------------------------------------------------------------------
if [ ! -d "$WT/.git" ] && [ ! -f "$WT/.git" ]; then
    rm -rf "$WT"
    g worktree add -q --detach "$WT" "$O_SRC" || fail "git worktree add failed"
fi
w rebase --abort >/dev/null 2>&1 || true
w reset -q --hard && w clean -q -fdx -e build/ -e .build/ || fail "cannot clean the worktree"
w checkout -q --detach "$O_SRC" || fail "checkout $OURS failed"
if ! w merge-base --is-ancestor "$TAG" HEAD; then
    # Our commits are the ones on top of the last upstream tag that acompa contains.
    OLD_BASE="$(w describe --tags --abbrev=0 --match 'v[0-9]*' HEAD)" || fail "cannot find the upstream tag under $OURS"
    log "rebasing $OURS from $OLD_BASE onto $TAG"
    if ! w rebase -q --onto "$TAG" "$OLD_BASE" >"$STATE_DIR/rebase.log" 2>&1; then
        resolve_conflicts   # an agent finishes it and the checks pass, or it fails (rebase aborted, notified)
    fi
fi
O_NEW="$(w rev-parse HEAD)"
log "$OURS ${O_NEW:0:12}"

# 3. Build, notarize, publish ----------------------------------------------------------------------------------------
log "building, notarizing and publishing"
REL_LOG="$STATE_DIR/release.log"
( cd "$WT" && scripts/acompa-release.sh --publish ) >"$REL_LOG" 2>&1 || fail "release failed: $(grep -m1 '^error:' "$REL_LOG" || tail -n 1 "$REL_LOG") (log: $REL_LOG); nothing installed"
NEW_APP="$WT/build/acompa/notarized/$PRODUCT.app"
NEW_BUILD="$(app_field "$NEW_APP" CFBundleVersion)"
rm -rf "$STAGED" && mkdir -p "$(dirname "$STAGED")" && ditto "$NEW_APP" "$STAGED" || fail "cannot stage the new build"
state_set --arg sha "$O_NEW" --arg build "$NEW_BUILD" --arg tag "$TAG" '.built_sha=$sha | .built_build=$build | .built_tag=$tag'
BUILT_BUILD="$NEW_BUILD"
log "published $NEW_BUILD"

# 4. Push the rebased branch (our own branch only; lease on what we started from) ----------------------------------
org="$(g rev-parse -q --verify "refs/remotes/origin/$OURS" || true)"
if [ "$O_NEW" != "$org" ]; then
    g push -q --force-with-lease="$OURS:$org" origin "$O_NEW:refs/heads/$OURS" \
        || fail "built $NEW_BUILD but pushing $OURS to origin failed (someone else pushed?)"
    state_set --arg k "from_$OURS" --arg v "$O_SRC" '.[$k]=$v'
    move_local "$OURS" "$O_NEW" "$O_SRC"
fi

# 5. Install on jiko -------------------------------------------------------------------------------------------------
log "installing on jiko"
install_or_defer "updated to $(app_field "$STAGED" CFBundleShortVersionString) ($NEW_BUILD) on upstream $TAG; published to svc:apps"
[ "$AGENT_RESOLVED" = 1 ] && notify "agent-built-$O_NEW" "Clauds Local updated; agent resolved conflicts" \
    "Clauds Local $NEW_BUILD on upstream $TAG is published; the agent resolved: $AGENT_FILES (range-diff $AR_RUN/range-diff.txt)."
log "done: $NEW_BUILD"
