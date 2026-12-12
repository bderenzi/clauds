# agent-resolve.sh: lets a headless Claude resolve rebase conflicts for jiko's nightly update jobs
# (sure-update, clauds-update, voiceink-update). Sourced, not run. The same file is copied into each job's
# repo (homelab jiko/sure-update/, clauds jiko/, VoiceInk jiko/); keep the copies identical.
#
# The agent never runs a command. This script runs every git command (pinned config: no hooks, no fsmonitor,
# no pager, no external diff or textconv, no editor) and, for each conflict pass, writes the context into a
# pass directory: the stopped commit's patch, the base/upstream/ours versions of each conflicted file and
# upstream's history of it. The agent gets Read/Grep/Glob and Edit only: Edit inside the worktree (not .git,
# .gitattributes, .gitmodules, .claude/, CLAUDE.md) plus the pass's decisions.txt, no Write, no Bash, no MCP.
# It runs:
#   - with its cwd in the pass directory, the worktree added with --add-dir, so no project settings, hooks,
#     CLAUDE.md or .mcp.json from the (upstream-controlled) worktree load; and --restricted, so user and
#     project settings files are ignored as well;
#   - under sandbox-exec: file writes only to the exact conflicted files and the existing, non-conflicted files
#     our commits touch (onto..HEAD plus the commit being replayed; same path rules) (plus the Edit tool's
#     `<file>.tmp.<pid>.<hex>` temp sibling, which must not exist beforehand) and the pass directory; HOME, XDG dirs, TMPDIR and CLAUDE_CONFIG_DIR all point inside the pass
#     directory, so nothing else on the machine (no caches, no build dirs, no Claude config) is writable;
#   - only with the bot's long-lived token (AR_TOKEN_FILE, default ~/.config/studio/agent-claude/oauth-token,
#     made with `claude setup-token`), in a throwaway config dir per pass. Without the token there is no agent
#     run: ar_ready says so and the caller notifies (the owner's own login is never used);
#   - within a wall-clock budget for all passes together (AR_TIMEOUT).
# A pass is refused when a conflicted path is a symlink on any side, sits under a symlinked directory, or has
# a quote, backslash or newline in its name.
# After each pass the script checks: git metadata unchanged (the worktree's .git file, repo and worktree
# config, info/attributes, hooks, every .gitattributes/.gitmodules), no file anywhere in the worktree
# (tracked, untracked or ignored: build dirs included) written since the pass started except the editable
# files, no new untracked or ignored names, the only changed tracked files are editable ones, no
# conflict markers left. Then it does `git add`/`git rm` (changed non-conflicted files are added too and
# folded into the commit being replayed)
# (decisions.txt `DELETE <path>` lines, conflicted paths only) and `git rebase --continue`. A commit that
# would become empty, a protected path (AR_PROTECT) in conflict, or any failed check stops it for a human.
#
# Caller sets: AR_WT (worktree), AR_DIR (where pass directories and transcripts go), AR_JOB (job name),
# AR_BRIEF (what the repo and branch are, what rules apply), AR_UPSTREAM_RANGE (old-base..new-tag, for the
# history files), AR_PROTECT (space-separated path prefixes the agent may never resolve), AR_MODEL (opus),
# AR_TIMEOUT (seconds), AR_MAX_PASSES (15), AR_TOKEN_FILE; and defines log().
# ar_ready prints why an agent cannot run (no token, no claude, no sandbox-exec), or nothing.
# AR_COMMITS: HEAD after each agent pass's `git rebase --continue` (audit). AR_NOT_READY=1: a conflict came up
# but no agent could run (AR_WHY says why; the rebase is still stopped there).
# Then: ar_rebase <git rebase args...>   0 = finished (AR_FILES: files resolved, AR_SUMMARY), 1 = not (AR_WHY;
#                                       AR_QUARANTINE=1 when git metadata changed: run no git in AR_WT).
#       ar_resume                        the same for a rebase that is already stopped on conflicts.
#       ar_git <args...>                 git in the worktree with pinned config.

ar_git() {
    GIT_CONFIG_NOSYSTEM=1 GIT_EDITOR=true GIT_SEQUENCE_EDITOR=true GIT_PAGER=cat PAGER=cat GIT_TERMINAL_PROMPT=0 \
        GIT_EXTERNAL_DIFF= git -c core.fsmonitor=false -c core.hooksPath=/dev/null -c core.pager=cat \
        -c diff.external= -c core.editor=true -c sequence.editor=true -C "$AR_WT" "$@"
}

# Fingerprint of everything that makes git run programs or that points git elsewhere.
ar_fingerprint() {
    local admin common
    admin="$(sed -n 's/^gitdir: //p' "$AR_WT/.git" 2>/dev/null)"
    if [ -n "$admin" ]; then common="$admin/$(cat "$admin/commondir" 2>/dev/null)"; else admin="$AR_WT/.git"; common="$admin"; fi
    {
        echo ".git:"; cat "$AR_WT/.git" 2>/dev/null
        for f in "$admin/config.worktree" "$admin/gitdir" "$common/config" "$common/info/attributes" "$common/info/exclude"; do
            echo "$f:"; cat "$f" 2>/dev/null
        done
        echo "hooks:"; ls -lA "$common/hooks" 2>/dev/null
        find "$AR_WT" -path "$AR_WT/.git" -prune -o \( -name .gitattributes -o -name .gitmodules \) -type f -print0 2>/dev/null \
            | sort -z | xargs -0 shasum 2>/dev/null
    } | shasum | cut -d' ' -f1
}
ar_token_file() { echo "${AR_TOKEN_FILE:-$HOME/.config/studio/agent-claude/oauth-token}"; }
ar_ready() {
    [ -s "$(ar_token_file)" ] || { echo "no bot token at $(ar_token_file): run \`claude setup-token\` and save the token there (mode 600)"; return 1; }
    command -v claude >/dev/null || { echo "claude is not on PATH"; return 1; }
    command -v sandbox-exec >/dev/null || { echo "sandbox-exec is missing"; return 1; }
    return 0
}
ar_sbx_re() { printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g'; }   # a path as a literal sandbox regex
# ar_path_bad <path>: prints why the agent may not edit this path, or nothing (exit 1) when it may.
ar_path_bad() {
    local f="$1" p d
    case "/$f" in */.git*|*/.claude/*|*/CLAUDE.md|*/.mcp.json) echo "an agent may not edit it"; return 0 ;; esac
    for p in ${AR_PROTECT:-}; do
        case "$f" in "$p"|"$p"/*) echo "protected"; return 0 ;; esac
    done
    case "$f" in *'"'*|*\\*|*$'\n'*) echo "path has a quote, backslash or newline"; return 0 ;; esac
    [ -L "$AR_WT/$f" ] && { echo "symlink in the worktree"; return 0; }
    d="${f%/*}"
    while [ "$d" != "$f" ] && [ -n "$d" ]; do
        [ -L "$AR_WT/$d" ] && { echo "under the symlinked directory $d"; return 0; }
        case "$d" in */*) d="${d%/*}" ;; *) break ;; esac
    done
    return 1
}
ar_untracked() { ar_git ls-files --others -z 2>/dev/null | shasum | cut -d' ' -f1; }
ar_unmerged() { ar_git diff --name-only --diff-filter=U 2>/dev/null; }
ar_in_rebase() { [ -d "$(ar_git rev-parse --path-format=absolute --git-path rebase-merge)" ] || [ -d "$(ar_git rev-parse --path-format=absolute --git-path rebase-apply)" ]; }

# ar_rebase <git rebase args...>: start a rebase; on conflicts, hand each stop to the agent.
ar_rebase() {
    AR_FP0="$(ar_fingerprint)"
    ar_newrun || return 1
    ar_git rebase "$@" >"$AR_RUN/rebase.log" 2>&1 && return 0
    ar_loop
}
# ar_resume: a rebase already stopped on conflicts (by git, before this run) goes to the agent.
ar_resume() {
    AR_FP0="$(ar_fingerprint)"
    ar_newrun || return 1
    ar_loop
}
ar_newrun() {
    AR_WHY="" AR_FILES="" AR_SUMMARY="" AR_PASSES=0 AR_QUARANTINE=0 AR_COMMITS="" AR_NOT_READY=0
    AR_RUN="$AR_DIR/$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$AR_RUN" || { AR_WHY="cannot create $AR_RUN"; return 1; }
}
ar_loop() {
    local deadline=$(( $(date +%s) + ${AR_TIMEOUT:-5400} ))
    while ar_in_rebase; do
        AR_PASSES=$((AR_PASSES + 1))
        [ "$AR_PASSES" -le "${AR_MAX_PASSES:-15}" ] || { AR_WHY="more than ${AR_MAX_PASSES:-15} conflict passes"; return 1; }
        [ "$(date +%s)" -lt "$deadline" ] || { AR_WHY="out of time (${AR_TIMEOUT:-5400}s) after $((AR_PASSES - 1)) passes"; return 1; }
        ar_pass "$AR_RUN/pass-$AR_PASSES" "$deadline" "$AR_FP0" || return 1
    done
    return 0
}

# ar_pass <dir> <deadline> <fingerprint>: one conflict stop, resolved by the agent, committed by this script.
ar_pass() {
    local ctx="$1" deadline="$2" fp0="$3" stopped files=() also=() f safe ut0 changed extra rc out cfg tok model why
    mkdir -p "$ctx/files" "$ctx/tmp" "$ctx/cfg"
    stopped="$(ar_git log -1 --format='%h %s' REBASE_HEAD 2>/dev/null)"
    while IFS= read -r f; do [ -n "$f" ] && files+=("$f"); done < <(ar_unmerged)
    [ "${#files[@]}" -gt 0 ] || { AR_WHY="rebase stopped at $stopped without conflicts (an empty commit?); see $AR_RUN/rebase.log"; return 1; }
    for f in "${files[@]}"; do
        why="$(ar_path_bad "$f")" && { AR_WHY="conflict in $f: $why"; return 1; }
        ar_git ls-files -u -- "$f" | awk '$1 == "120000" {bad=1} END {exit !bad}' && { AR_WHY="$f is a symlink on one side"; return 1; }
    done
    # Also editable: files our commits touch (the one being replayed and those already replayed) that are not in
    # conflict, so a resolution that needs a matching change elsewhere in our code can make it. Unsafe paths and
    # files that do not exist as plain files in the worktree are left out (the agent cannot create files).
    local onto; onto="$(cat "$(ar_git rev-parse --path-format=absolute --git-path rebase-merge)/onto" 2>/dev/null)"
    while IFS= read -r f; do
        [ -n "$f" ] || continue
        grep -qxF -- "$f" <<<"$(printf '%s\n' "${files[@]}")" && continue
        ar_path_bad "$f" >/dev/null && continue
        [ -f "$AR_WT/$f" ] && [ ! -L "$AR_WT/$f" ] || continue
        also+=("$f")
    done < <({ ar_git diff-tree --no-commit-id --name-only -r REBASE_HEAD 2>/dev/null
               [ -n "$onto" ] && ar_git diff --name-only "$onto" HEAD 2>/dev/null; } | sort -u | head -n 200)
    local editable=("${files[@]}" ${also[@]+"${also[@]}"})
    # Context for the agent.
    ar_git show --no-ext-diff --no-textconv --stat --patch REBASE_HEAD 2>&1 | head -c 400000 >"$ctx/our-commit.patch"
    for f in "${files[@]}"; do
        safe="${f//\//__}"
        ar_git show ":1:$f" >"$ctx/files/$safe.base" 2>/dev/null || rm -f "$ctx/files/$safe.base"
        ar_git show ":2:$f" >"$ctx/files/$safe.upstream" 2>/dev/null || rm -f "$ctx/files/$safe.upstream"
        ar_git show ":3:$f" >"$ctx/files/$safe.ours" 2>/dev/null || rm -f "$ctx/files/$safe.ours"
        ar_git log --no-ext-diff --no-textconv -p --format='commit %h %an %ad%n%s%n' "$AR_UPSTREAM_RANGE" -- "$f" 2>&1 \
            | head -c 300000 >"$ctx/files/$safe.upstream-history.patch"
    done
    printf '# One line per conflicted file that should be deleted rather than edited: DELETE <path>\n' >"$ctx/decisions.txt"
    {
        echo "# Conflict pass $AR_PASSES"
        echo
        echo "$AR_BRIEF"
        echo
        echo "The rebase stopped while replaying our commit: $stopped"
        echo "Conflicted files (paths relative to the worktree $AR_WT):"
        for f in "${files[@]}"; do echo "- $f"; done
        echo
        echo "In this directory ($ctx):"
        echo "- our-commit.patch: the whole commit being replayed (its intent)."
        echo "- files/<path with / as __>.base / .upstream / .ours: the file at the merge base, on the upstream side"
        echo "  (the new tag plus our commits already replayed) and in our commit. A missing one means the file"
        echo "  does not exist on that side."
        echo "- files/<...>.upstream-history.patch: upstream's commits to that file in $AR_UPSTREAM_RANGE."
        echo "- decisions.txt: add 'DELETE <path>' for a conflicted file that must be deleted."
        if [ "${#also[@]}" -gt 0 ]; then
            echo
            echo "Not in conflict, but our commits touch them, so you may edit them too when the resolution needs it:"
            for f in "${also[@]}"; do echo "- $f"; done
        fi
    } >"$ctx/README.md"
    local prompt="You are resolving git rebase conflicts unattended for jiko's nightly $AR_JOB job; nobody is watching.
Read $ctx/README.md first, then the files it lists. You cannot run commands: you have Read, Grep, Glob and Edit.

Edit each conflicted file in $AR_WT so that it is the correct merge: understand both sides first (upstream's
change and history, and what our commit intends) and keep both behaviours. When upstream now does what our
commit did, keep upstream's version and keep only what ours adds on top. Remove every conflict marker.
Change nothing except the conflicted files, decisions.txt and, only when the correct resolution needs it,
the other files README.md lists as editable (files our commits touch); any other change makes the job reject
the pass. The job then stages your files and continues the rebase itself, builds, and tests.
If you cannot resolve a file safely, leave its conflict markers in and explain why; the job stops for a human.

End with a short summary for Brian: each file, what conflicted, and how you resolved it; name any
non-conflicted file you changed and why."
    # The agent runs as the bot (token only) in a throwaway config dir; HOME, XDG and TMPDIR stay inside $ctx.
    tok="$(ar_token_file)"
    if ! AR_WHY="$(ar_ready)"; then AR_NOT_READY=1; AR_PASSES=$((AR_PASSES - 1)); return 1; fi
    cfg="$ctx/cfg"
    mkdir -p "$cfg" "$ctx/home" "$ctx/xdg/config" "$ctx/xdg/cache" "$ctx/xdg/data" "$ctx/xdg/state" && chmod 700 "$ctx"
    local allow="" ew
    for f in "${editable[@]}"; do
        ew="$(ar_sbx_re "$AR_WT/$f")"
        allow="$allow (literal \"$AR_WT/$f\") (regex #\"^$ew\\.tmp\\.[0-9]+\\.[0-9a-f]+\$\")"
    done
    cat >"$ctx/sandbox.sb" <<SB
(version 1)
(allow default)
(deny file-write*)
(allow file-write* $allow (subpath "$ctx")
    (literal "/dev/null") (regex #"^/dev/fd/") (regex #"^/dev/tty"))
SB
    local edits=() 
    for f in "${editable[@]}"; do edits+=("Edit(/$AR_WT/$f)"); done
    ut0="$(ar_untracked)"
    local claude t0; claude="$(command -v claude)"
    # Claude's Edit writes <file>.tmp.<pid>.<hex> and renames it; none may exist before the agent starts.
    for f in "${editable[@]}"; do
        if ls "$AR_WT/$f".tmp.* >/dev/null 2>&1; then AR_WHY="a leftover $f.tmp.* file exists in the worktree"; return 1; fi
    done
    t0="$(date +%s)"; sleep 1   # the start time stays in this shell, out of the agent's reach
    model="${AR_MODEL:-opus}"
    out="$ctx/transcript.jsonl"
    log "conflict pass $AR_PASSES at $stopped (${files[*]}; also editable: ${#also[@]} files of ours); agent $model (bot), transcript $out"
    local left=$(( deadline - $(date +%s) )); [ "$left" -ge 120 ] || left=120
    ( cd "$ctx" || exit 1
      unset ANTHROPIC_API_KEY
      CLAUDE_CODE_OAUTH_TOKEN="$(cat "$tok")"; export CLAUDE_CODE_OAUTH_TOKEN
      export CLAUDE_CONFIG_DIR="$cfg" TMPDIR="$ctx/tmp" HOME="$ctx/home" XDG_CONFIG_HOME="$ctx/xdg/config" \
          XDG_CACHE_HOME="$ctx/xdg/cache" XDG_DATA_HOME="$ctx/xdg/data" XDG_STATE_HOME="$ctx/xdg/state"
      exec timeout -k 30 "$left" sandbox-exec -f "$ctx/sandbox.sb" \
        "$claude" -p "$prompt" --model "$model" --output-format stream-json --verbose \
        --restricted --strict-mcp-config --permission-mode acceptEdits --add-dir "$AR_WT" \
        --tools "Read,Edit,Grep,Glob" \
        --allowedTools "Read(/$AR_WT/**)" "Read(/$ctx/**)" "Grep" "Glob" "${edits[@]}" "Edit(/$ctx/decisions.txt)" \
        --disallowedTools "Bash" "Write" "WebFetch" "WebSearch" "Edit(/$AR_WT/.git)" "Edit(/$AR_WT/.git/**)" \
            "Read(/$AR_WT/.git/**)" "Edit(/$AR_WT/**/.gitattributes)" "Edit(/$AR_WT/.gitattributes)" \
            "Edit(/$AR_WT/.gitmodules)" "Edit(/$AR_WT/.claude/**)" "Edit(/$AR_WT/**/CLAUDE.md)" "Edit(/$AR_WT/CLAUDE.md)" \
        ) </dev/null >"$out" 2>"$ctx/agent.err"
    rc=$?
    local summary
    summary="$(jq -rs '[.[] | select(.type=="result")] | last | .result // empty' "$out" 2>/dev/null)"
    AR_SUMMARY="$(printf 'Pass %s: %s' "$AR_PASSES" "$summary" | head -c 1500)"   # the latest pass (the one that matters if it stops)
    log "agent exited $rc$([ "$rc" = 124 ] && echo " (out of time)")"
    # The script's checks, before it runs git on anything the agent touched.
    [ "$(ar_fingerprint)" = "$fp0" ] || { AR_WHY="git metadata (.git, config, hooks, .gitattributes) changed during the agent pass; not touching the worktree again (quarantined)"; AR_QUARANTINE=1; return 1; }
    [ "$(ar_untracked)" = "$ut0" ] || { AR_WHY="the agent created files"; return 1; }
    # Anything in the worktree written during the pass (build dirs and ignored files included), bar the conflicted files.
    # /usr/bin/find (BSD) does not take "@epoch"; give it a local date-time. Fail closed if find fails.
    local written
    written="$ctx/written.$$"
    if ! /usr/bin/find "$AR_WT" -path "$AR_WT/.git" -prune -o ! -type d \
            -newermt "$(date -r "$t0" '+%Y-%m-%d %H:%M:%S')" -print >"$written" 2>"$written.err"; then
        AR_WHY="could not scan the worktree for files written during the agent pass: $(head -c 300 "$written.err")"; return 1
    fi
    extra="$(comm -23 <(sed "s|^$AR_WT/||" "$written" | sort -u) \
        <(printf '%s\n' "${editable[@]}" | sort -u) | head -n 5 | tr '\n' ' ')"
    rm -f "$written" "$written.err"
    [ -z "$extra" ] || { AR_WHY="files written during the agent pass that it was not allowed to edit: $extra"; return 1; }
    changed="$(ar_git diff --name-only 2>/dev/null)"
    extra="$(comm -23 <(printf '%s\n' "$changed" | sed '/^$/d' | sort -u) <(printf '%s\n' "${editable[@]}" | sort -u) | tr '\n' ' ')"
    [ -z "$extra" ] || { AR_WHY="the agent changed files it was not allowed to edit: $extra"; return 1; }
    local touched=()   # editable files of ours the agent actually changed
    for f in ${also[@]+"${also[@]}"}; do
        grep -qxF -- "$f" <<<"$(printf '%s\n' "$changed")" && touched+=("$f")
    done
    local dels=() d
    while read -r d f; do
        [ "$d" = DELETE ] || continue
        grep -qxF -- "$f" <<<"$(printf '%s\n' "${files[@]}")" || { AR_WHY="decisions.txt deletes $f, which is not in conflict"; return 1; }
        dels+=("$f")
    done < <(grep -v '^#' "$ctx/decisions.txt")
    for f in "${files[@]}" ${touched[@]+"${touched[@]}"}; do
        grep -qxF -- "$f" <<<"$(printf '%s\n' ${dels[@]+"${dels[@]}"})" && continue
        [ -f "$AR_WT/$f" ] && [ ! -L "$AR_WT/$f" ] || { AR_WHY="$f is missing (or not a plain file) after the agent pass"; return 1; }
        if grep -nE '^(<{7}|>{7})( |$)|^={7}$|^\|{7}( |$)' "$AR_WT/$f" >/dev/null; then
            AR_WHY="conflict markers left in $f"; return 1
        fi
    done
    for f in "${files[@]}" ${touched[@]+"${touched[@]}"}; do
        if grep -qxF -- "$f" <<<"$(printf '%s\n' ${dels[@]+"${dels[@]}"})"; then ar_git rm -q -- "$f" >/dev/null 2>&1 || { AR_WHY="git rm $f failed"; return 1; }
        else ar_git add -- "$f" || { AR_WHY="git add $f failed"; return 1; }; fi
    done
    AR_FILES="$(printf '%s\n' $AR_FILES "${files[@]}" ${touched[@]+"${touched[@]}"} | sed '/^$/d' | sort -u | tr '\n' ' ')"
    local head0; head0="$(ar_git rev-parse HEAD)"
    if ar_git rebase --continue >>"$AR_RUN/rebase.log" 2>&1 || { ar_in_rebase && [ -n "$(ar_unmerged)" ]; }; then
        # The commit made from this pass's resolution: the first commit after head0 on the way to HEAD.
        AR_COMMITS="$AR_COMMITS $(ar_git rev-list --reverse "$head0..HEAD" | head -n 1)"
        return 0                                              # finished, or stopped again: the next pass
    fi
    AR_WHY="git rebase --continue failed after pass $AR_PASSES (an empty commit would mean dropping ours); see $AR_RUN/rebase.log"
    return 1
}
