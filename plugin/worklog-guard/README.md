# worklog-guard

Keeps a per-session work log alive across auto-compaction, so a long session loses almost nothing when its context is summarized. It also keeps a durable copy of the log for resuming later, and asks sessions to pause near the account's usage limits.

The plugin works alone. With Clauds, the menu bar account switcher in this repository, it also tells Clauds when a session is safe to quit, asks the sessions of the desktop app to pause before an account switch, and continues them after it.

## Install

For yourself, in Claude Code:

```
/plugin install worklog-guard --marketplace codeFi/clauds
```

For everyone in an organization, see [Organization rollout](#organization-rollout-claudeai-team-or-enterprise-owner-role).

## What it does

| When | Hook | What happens |
|---|---|---|
| Context passes a checkpoint (default: shortly before the 1M-context compaction point) | `PostToolUse`, `UserPromptSubmit` | Claude is told to rewrite the work log in full before anything else, starting from the current log. Each checkpoint fires at most once per compaction cycle. |
| Every session start (`startup`, `resume`, `clear`, `compact`) | `SessionStart` (no matcher) | A short standing note announces the work log path and the upcoming warning. After compaction (`compact`) the work log is also injected back into Claude's context and every checkpoint re-arms; after `resume` it is injected once per version. |
| Claude Code is about to auto-compact | `PreCompact` (matcher `auto`) | Backstop: if a warning was delivered but the log was not written since, the compaction is postponed (exit 2), once or twice per cycle and only under the conditions in [Backstop](#backstop). |
| The live log changed | `PostToolUse`, `UserPromptSubmit`, `PreCompact`, `SessionStart` | The hook copies it to the [durable copy](#durable-copy-and-resume). |
| A session starts, works, ends a turn or closes | `SessionStart`, `UserPromptSubmit`, `PostToolUse`, `Stop`, `StopFailure`, `SessionEnd` | The hook records the [session status](#session-status-for-clauds) for Clauds. `SessionEnd` removes it. |
| A session that was asked to pause ends its turn without a new work log | `Stop` | The stop is [blocked once](#the-stop-block) (exit 2), and Claude is asked for the log. |
| A paused session ends its turn, and its new work log says that nothing is left to continue | `Stop` | The [pause ends](#the-stop-block), so nothing continues the session by itself. |
| The account nears a usage limit | hooks module: `tool.call`, `prompt.submit` | Running sessions are asked to save their work and [pause](#usage-limit-pause). |
| Clauds wants to switch accounts | hooks module: `tool.call`, `prompt.submit`, and a check every 15 seconds | Running sessions of the desktop app get the [account switch notice](#account-switch-notice). An idle one that is not `ready` is woken for it. |
| Clauds left a ticket for a paused session | hooks module: `session.start`, and a check every 15 seconds | The session [continues](#continue-after-a-pause) from its work log. |

## Where the log lives

The log is `<scratchpad_dir>/worklog.md`, with the one-version backup `<scratchpad_dir>/worklog.prev.md`. `scratchpad_dir` is a per-session absolute path in the hook input; it does not always contain the session ID, and it stays the same across compaction and resume. Claude Code provides it only when its scratchpad feature is enabled for the user, which is not the case for every install; without it the fallback below is used and, in default permission mode, the Write asks for approval.

**Path stability.** The first event of a session that resolves the location (normally `SessionStart`) records it in `<session-id>.path` in the state directory (written atomically, and it must be an absolute path when read back). Every later event of that session reuses it, so the standing note, the warnings, the backstop and the re-injection always name the same path even if `scratchpad_dir` appears or disappears mid-session. The file survives compaction and is deleted with the other state files after 14 days.

Why the scratchpad: writing under `<project>/.claude/` triggers a permission prompt even in `acceptEdits` mode (it is a protected directory), and a project `.worklogs/` file prompts in default mode. Writing inside the session's scratchpad needs no permission in default or `acceptEdits` mode, so the Write the warning asks for goes through without interrupting the user.

The scratchpad is temporary storage and is cleared with it (for example on reboot), which is why the hook keeps a [durable copy](#durable-copy-and-resume). The log is not a project artifact and is never committed. Nothing else is done there: no `.gitignore`, no pruning (the directory is per session and temporary). If the scratchpad directory is a symlink, the plugin touches nothing in it (no folder creation, no backup); the warning is still sent.

**Fallback.** Only when the hook input has no usable `scratchpad_dir` (missing, empty, or not an absolute path), the log is `<project>/.worklogs/<session-id>.md` (backup `<session-id>.prev.md`). There the plugin writes a self-ignoring `.gitignore` (`*`) on the first warning and deletes files named `<session-uuid>.md` or `<session-uuid>.prev.md` (Claude Code session UUIDs only) that are older than 30 days when a warning fires; other files are never pruned, and the session's own log is kept. It does no housekeeping at all if `.worklogs` is a symlink or does not resolve inside the project directory. Claude is never asked to write under `.claude/`.

## Durable copy and resume

The hook (never Claude) copies the log to `~/.claude/worklogs/<project-slug>/<session-id>.md`, keeping one previous version as `<session-id>.prev.md`. The slug is the project path with every character other than a letter or digit replaced by `-`. The folder is not in `CLAUDE_PLUGIN_DATA`, so uninstalling the plugin keeps it.

- **Saving.** On `PostToolUse`, `UserPromptSubmit`, `PreCompact` and `SessionStart`, for the main thread, whenever the live log differs from the copy, however it was written. Atomic, files `0600`, folders `0700`. A blank, missing or older log never replaces the copy. A symlinked log, `worklogs` folder or project folder is refused (`~/.claude` itself may be a symlink). A session whose project folder changes keeps its first copy.
- **Restoring.** At every `SessionStart`, a missing live log is restored from the copy. If the recorded live folder is gone and the session now resolves to another location, that location is recorded first. A live log that exists is never overwritten.
- **Resume.** On `resume` the log is injected after the standing note, once per version of the log (the post-compaction injection counts), and Claude is told not to start work because of it. A missing, blank or older live log is left as it is and the copy is injected instead, here and after compaction.
- **Pruning.** Copies older than 90 days are deleted on prompt submit, at most once a day, never the current session's; temporary files older than a day and empty project folders go with them.
- **Account change.** This works across accounts used on the same Mac by the same OS user, because they share `~/.claude`.
- **Not covered.** Another computer, cloud sessions, and idle sessions that were never asked for a log. The session transcript stays the full record.

## How it behaves

- **Standing note.** Every session start (about 500 tokens) tells Claude where the session's work log lives, that a worklog-guard hook message will later ask it to rewrite that file, that the message is genuine, and that the only file it ever asks for is that one. It exists because hook context attached to a tool result is otherwise treated as a possible prompt injection: in live testing Claude refused the warning. The warning refers back to the note. Claude is told not to write the log before it is requested. On `clear` the session ID changes, so the note names the new session's path. It also announces the usage limit notice (with [your number](#usage-limit-pause) for the 5-hour limit, as it is when the session starts), the account switch notice, the message that asks Claude to continue, the `Stop` block, this session's own durable copy (with its full path, because Claude does not know its session ID), and the folder with the copies of other sessions. `startup` and `clear` emit only the note, never the log body.
- **Immediately.** The warning asks for the new log before anything else (only an edit already half-applied may be finished first). If there is no log yet, the Write is the very next tool call. If there is one, it is two calls: a Read of the current log, then the Write. In testing, a softer "at the next natural pause" let Claude run one more large read, which triggered compaction before the log existed. The warning says the context size is an estimate.
- **Rewrite, not append.** Claude is asked to replace the log with a self-contained snapshot of at most 6,000 characters (about 900 words): goal and constraints, current state, decisions still in force, files touched, open questions, exact next steps.
- **From one log to the next.** The new log starts from the current one: Claude keeps what the rest of the work still needs, corrects what has changed, and drops what is finished, replaced or no longer relevant. It never drops a constraint of the user, a decision still in force, a promise to the user or an open question because it is old. The Read comes first because a long log does not come back whole after a compaction, and because the Write tool refuses to replace a file that was not read. If the live log is missing, empty or older than the [durable copy](#durable-copy-and-resume), the warning and the `Stop` block name the copy as the log to start from. The usage limit notice and the account switch notice cannot look at the files: for a log that is missing or empty, they point to the copy that the standing note named for this session, if it exists. All of them have the same rules for what to keep.
- **One backup.** Before the warning, the existing log is copied to the backup name (overwritten each time). The warning mentions the backup only if the copy succeeded in that call and the live log is the last one.
- **Re-injection.** After compaction the standing note is followed by the log, injected inside a `<worklog>` block, framed as Claude's own notes (not new instructions) to use together with the compaction summary (the summary wins if it is more recent). Claude Code shows only the first 2 KB of a hook output of more than 10,000 characters, so the note and the log together have at most 9,800 (UTF-16 units). Of a log that does not fit, only the first part is given, and Claude is told to read the full file before any other tool call. (Before 1.6.0 the limit was 24,000 characters: in 444 of 808 real compactions Claude was shown only the start of the note and the log.) If the log is missing, a short "no work log" note is injected, but only if a warning had fired in that cycle.
- **One log per session**, so parallel sessions never overwrite each other.
- **Checkpoint state.** One file per session and checkpoint in `$CLAUDE_PLUGIN_DATA/state` (or `~/.claude/worklog-guard/state`), created atomically, so parallel hooks never duplicate a warning. Each marker stores the transcript usage, the estimated pending part, the message id of the usage record, whether the warning asked for a Read first, and a snapshot of the log (existence, mtime in ns, size) taken at warning time. State files older than 14 days are deleted on prompt submit.
- **The hooks ignore subagents.** Their tool calls are skipped and their usage never counts. Only the main thread is guarded. A subagent's own auto-compaction fires `SessionStart` with the parent's session id and no `agent_id`; it is recognised by its transcript path (`…/subagents/agent-*.jsonl`, while the main thread's transcript is always `<session-id>.jsonl`), so the parent's log is never injected into a subagent and the parent's checkpoints are never cleared by it (fixed in 1.4.2 after it was seen in a real session).
- **Failures are swallowed.** Any error is caught, the hook exits 0, and it prints nothing except its single JSON result. The only non-zero exits are the deliberate exit 2 of the `PreCompact` backstop and of the one `Stop` block. Both print nothing on stdout; their text goes to stderr. Failing to create the log folder or to back up never suppresses the warning.
- **Requires Python 3.8 or newer.** `run.sh` runs `python3` directly (one process per tool call); without `python3` it falls back to a `python` that is 3.8+, and without either the hook silently does nothing. On macOS without Command Line Tools, `/usr/bin/python3` is a stub that shows an install prompt; `run.sh` detects it (`uname` is Darwin, `python3` is `/usr/bin/python3` and `xcode-select -p` fails) and skips it, so the hook does nothing instead of prompting on every tool call. `WORKLOG_GUARD_STUB_PYTHON` overrides the stub path; it exists for the tests.

## Usage limit pause

A function-hooks module (`hooks/limit_guard.ts`) reads the account's usage from Claude Code at each tool call and prompt.

- **Thresholds.** Your number for the 5-hour limit (95% if you set none) or 98% of the weekly limit. Both at once give one notice naming both. An expired or missing reading never triggers it.
- **Your number.** A whole number from 50 to 99. Clauds sets it. Without Clauds, write it in the file `~/.claude/worklog-guard/settings.json`: `{ "v": 1, "five_hour_stop": 90 }`. The number is 95 if there is no such file, if the file cannot be read or is a link or a folder, or if it has another `v` or any other value.
- **Changing it.** The plugin reads the number at each check, so a change counts at once in open sessions. If a lower number is already reached, the notice comes at the next tool call or typed prompt. A higher number takes back no notice. A change alone never gives a second notice in the same window.
- **Once per window.** Each session, and each subagent, gets one notice per limit window of an account; a window not yet notified (a new one, or another account's, told apart by its reset time) notifies once, and switching back does not repeat it. If a reset time cannot be read, a reading 5 points below the threshold re-arms instead, counted from the lower of the number now and the number at the time of the notice. A session or subagent that was asked to pause for a switch is [an exception](#account-switch-notice). `/clear` and resuming another session start the main session over.
- **It asks, it does not force.** Nothing is denied. The main session is asked to save its work log and end the turn, and you see a toast. Subagents get a shorter text asking them to hand back within 5 minutes. Their reports can come after the log was written, so the main session is asked to add each one to the log. Telling Claude to work on overrides it.
- **When a session hears it.** A running session at its next tool call or typed prompt (not a slash command). A usage limit never wakes an idle session. A request for a switch [can](#account-switch-notice).
- **Requires** a Claude Code version with function hooks (`modules` in `hooks.json`). Without them there is no pause: no limit notice, no switch notice, no `Stop` block and no continuing. The work log and the session status still work. The module keeps its memory in the process, so a restarted or resumed session near a limit is told again.

## Account switch notice

Clauds can ask all sessions of the desktop app to pause before it changes the account. The same module delivers this notice, at the next tool call or typed prompt. Only an idle session that holds up the switch gets it as a message of its own.

- **Only in the desktop app.** Only a session whose environment value `CLAUDE_CODE_ENTRYPOINT` is `claude-desktop` hears the request. A switch does not stop a session in a terminal. Limit notices reach both.
- **An idle session that holds up the switch.** In an open session, the status changes only with a turn. So an idle session can stay `background`, `working`, `failed` or `unsaved` although nothing is open in it any more, for example after a restart of the Claude app. Every 15 seconds the plugin looks for a request. If the session is idle but not `ready`, the plugin sends it the notice as one message. This starts a turn, and the end of the turn settles the status. It happens once per request, and again only after a `/clear` or a resume. A session that is `ready`, still works, or asks you something is not woken. After you press Stop, Claude Code can refuse messages of plugins; then Clauds asks you what to do. Claude is told, here and in the prompt that [continues](#continue-after-a-pause) a session, that work that you stopped yourself waits for you.
- **What it asks.** The same as the limit notice: save the work log and end the turn. Claude is also asked to stop background commands that do not need to finish. The others keep running, because the switch waits for them. Claude is asked to cancel scheduled wake-ups of the session and to name them in the log. It schedules them again after the switch, or when you reply. Subagents are asked to hand back within 5 minutes, and the main session adds each late report to the log.
- **Once per switch request**, for each session and each subagent. An expired request is ignored.
- **After a limit notice.** If the pause for a limit still stands, the switch notice is short and names only what is new. A log written after the first notice counts, so Claude writes it again only if something in it is no longer true, if it canceled a wake-up, or if you stopped the work since then. A subagent that already heard of the limit gets a short text too.
- **One notice at a time.** If a limit is reached at the same moment, only the switch notice is given. A limit reached while a pause for a switch stands is not announced; that notice comes after the pause, for example with your next prompt. A subagent that was told of a switch gets no limit notice afterwards.
- **It asks, it does not force.** Telling Claude to work on overrides it.

## The Stop block

A session that was asked to pause should not end its turn without a log. At the end of the turn, the `Stop` hook checks if the work log is newer than the pause.

- If it is not, the hook blocks the stop and asks Claude to write the log.
- If nothing still runs in the session, no wake-up is scheduled or must be scheduled again, and nothing is left to do or only an answer from you is missing, the first line of the log must be exactly `NOTHING TO CONTINUE`. The notices and the block ask Claude for this line. The rest of the log stays below it; if there was no log yet, the line alone is enough.
- If the log is newer and starts with that line, the hook ends the pause and records the status `ready`. Nothing continues the session by itself; reply in it to go on. While background work is still open, the pause stays. It also stays if the log has a time in the future, because an old log can look new after the clock of the Mac goes back.
- The block happens once per pause. If the turn ends again without a new log, or if another hook already made this turn go on, the hook lets it end and records the status `unsaved`.
- A session that was not asked to pause is never blocked. A session with background work still open is not blocked either; its status is `background`.

## Continue after a pause

After the switch, or when the limit has reset, Clauds can leave a ticket for each paused session. The plugin looks for it when the session starts, and every 15 seconds after that. It then sends one prompt that asks Claude to continue from the conversation and the work log. The prompt also asks Claude to schedule again the wake-ups that it canceled for the pause. It says that the plugin sent it, and that it approves nothing.

- Only a paused session with a valid ticket continues. A ticket never starts a session that was not paused, and none starts a session whose pause ended because its log says [`NOTHING TO CONTINUE`](#the-stop-block).
- A ticket waits while Claude still works or asks you something. After 30 minutes it expires; reply in the session then.
- Each ticket works once. An expired ticket is ignored, and so is one that is older than the pause. If the clock of the Mac goes back during a pause, a new ticket can look older too; reply in the session then.
- You can always reply in a paused session. Your prompt ends the pause, unless it brings a new notice. A slash command does not end it, and neither does a message that the running turn still reads. A message that comes too late for that turn starts its own turn and ends the pause.
- Without Clauds there are no tickets: reply in the session to continue.

## Session status for Clauds

The hooks record one status for each session, for the main conversation only. Clauds reads it before it quits Claude.

| Status | Meaning |
|---|---|
| `working` | A turn runs. |
| `background` | The turn ended, but background work or a scheduled wake-up is still open, or the plugin does not know if one is. |
| `failed` | The turn ended with an error, for example at a usage limit. |
| `unsaved` | The session was asked to pause and ended its turn without a new work log. |
| `ready` | Nothing runs, and a pause that was asked for has its log. |

Only `ready` means that the session is safe to quit. A missing status counts as not ready.

After `/clear`, the status is `background` until the next turn ends, because background work of the old conversation goes on. After a resume, it is `ready` only if the last turn that the plugin saw ended with nothing open and no log is missing.

The status, the pauses, the requests and the tickets are small files in `~/.claude/worklog-guard/`. [Safe automatic switch](https://github.com/codeFi/clauds/blob/develop/docs/SAFE-SWITCH.md) describes each file and is the contract with Clauds.

## Two installed copies

A Mac can have a personal copy and an organization copy of this plugin. Only one of them works in a session. The first copy to run at the session start claims the session, and the other one stays silent, so you do not get two notes or two warnings.

- If the folder of the working copy is gone, the other copy takes over.
- After an update, the new version takes over from the old one at its next event. Folders with the same parent folder count as versions of one copy.
- Both copies must be version 1.6.0 or newer. Older versions do not know this rule and always speak.

## Known limits

- In a terminal, `/resume` can move Claude Code from a conversation with an open background command to a quiet one. The status of the quiet one can be `ready` while the command still runs.
- After you press Stop, the status stays `working` until the next turn ends.
- After a turn that ended with an error, the status stays `failed` until the next turn ends, because Claude Code does not report what still runs.
- Fast work can use the rest of a limit after the notice, before the subagents have stopped. The turn then ends at the limit, and Clauds does not count the session as ready to switch. The pause stands, so the session can still continue after a ticket.
- In rare cases a new pause begins in the moment when the plugin sends its message to continue. Claude then gets both and can work on; ask it to pause.
- A pause needs function hooks (`modules`), as described in [Usage limit pause](#usage-limit-pause).

## Checkpoints

Claude Code has no token-threshold hook event, so the script estimates the main-thread context from the session transcript, read backwards from the end (at most 64 MB):

- the usage (input + cache read + cache creation tokens) of the newest real assistant response, reset at each compaction boundary; synthetic and zero-usage records and subagent records are skipped;
- plus, for every `tool_result` recorded after that response, an estimate of its content: text counts its length divided by 3 (measured on mixed text and JSON: 44k characters of tool-result JSON were about 18.6k real tokens, so dividing by 4 underestimated by about 40%; CJK and other non-Latin text is still undercounted). Images count a flat 1,600 tokens (a screenshot is ~188k JSON characters but costs ~1.6k tokens), and so does any string of 10,000 or more characters that looks like base64: base64 characters only, with at most 2% whitespace in both the first and the last 2,000 characters (base64 wraps at most every 76 characters), so short-line lists (numbers, words, SHA-1 hashes) count as text; lists of long lines such as SHA-256 hashes can still look like base64 and be undercounted. Documents (type `document` or `pdf`, or `application/pdf` media) are sized from their data instead, about 1 token per 40 characters of base64 with a floor of 1,600, since multi-page PDFs cost thousands of tokens per page. A real base64 text file would be underestimated, which is accepted. Claude often issues several tool calls in one message and they all share one usage figure, so their results add up before any new usage is recorded. Claude Code writes each parallel tool call as its own assistant record (same message id, same usage), interleaved with the result records, so the backward walk continues through assistant records of that same message id and sums every result of the batch. It stops at an assistant record with a different id, a compaction boundary or the scan cap, and drops results it saw after the last record of the batch, since those belong to older messages already inside the usage. If the newest record has no message id, the walk stops there. The duplicate `toolUseResult` field is not counted;
- plus, for `PostToolUse`, the current `tool_response` (same estimate), unless its `tool_use_id` is already among the recorded results. The transcript is written asynchronously, so the current result may or may not be there yet. Fields Claude never sees are ignored there: `originalFile`, `structuredPatch`, `oldString`, `newString`, and `content` for the `Write` tool (the transcript's own tool result for those tools is short).

Results recorded after a compaction boundary still count; usage before the boundary does not.

**Directly after a compaction.** A message that waited during the compaction reaches the hooks about 0.1 seconds after it, when the transcript can still end with the usage of before it. The hook therefore records the time of each compaction in `<session-id>.compacted` in the state directory, and gives no warning while the newest usage record is older than that. Without this, the plugin asked for the log at the wrong moment and, since each checkpoint fires once per cycle, not again before the next compaction (fixed in 1.6.0 after it was seen in real sessions). A record without a readable time counts as new, and a compaction time in the future (the clock was set back) is ignored.

From v2.1.334, Claude Code defaults to a 400K auto-compact window on current 1M models. The plugin does not see that default: it computes its checkpoint from `CLAUDE_CODE_AUTO_COMPACT_WINDOW` and assumes a 1M window when that is unset, so keep the variable set (see below), or compaction arrives before the warning. Auto-compaction runs roughly 33k tokens below the compaction window (observed, not a documented constant: about 30k below a 100k window in three auto-compactions, about 32k below a 1M window in one), and the warning leaves another margin of 15% of the window, at most 50k:

```
checkpoint = window - 33,000 - min(50,000, 15% of window)
```

The window is `CLAUDE_CODE_AUTO_COMPACT_WINDOW` (capped at 1,000,000) if set, else 1,000,000:

| `CLAUDE_CODE_AUTO_COMPACT_WINDOW` | Checkpoint |
|---|---|
| unset | ~917k |
| `400000` | ~317k |
| `200000` | ~137k |
| `100000` | ~52k |

For any other model or window, set `WORKLOG_WARN_TOKENS` to a comma-separated list of absolute token counts, for example `340000` or `100000,300000`. Invalid entries are ignored; if none is valid, the computed checkpoint is used. When several checkpoints are crossed at once the warning fires once and all crossed ones are marked done.

**Re-arming.** The estimate can overshoot, for example with a large text result that Claude then summarizes. If every marked checkpoint was crossed only because of the estimated results (the real transcript usage stored in the marker was below it), the markers are deleted so the real crossing warns again, but only when both conditions hold: a new API call has measured the context (the newest usage record has a different message id than the one stored in the marker, so a lagging transcript inside one parallel batch cannot re-arm), and both the real usage and the full estimate are at least 20,000 tokens below the lowest marked checkpoint (hysteresis, so usage hovering just under the checkpoint cannot flap). At most 3 re-arms per compaction cycle; compaction clears the counter.

A plugin cannot set environment variables. The compaction window comes from settings: your own `~/.claude/settings.json`, or the managed settings of an organization:

```json
{ "env": { "CLAUDE_CODE_AUTO_COMPACT_WINDOW": "400000" } }
```

## Backstop

A warning is a request, not a guarantee: Claude can still run into compaction before it writes the log. The `PreCompact` hook (matcher `auto`; manual `/compact` and subagents are never touched) then blocks that auto-compaction with exit code 2. Claude Code makes exactly one more API call on the uncompacted context and runs `PreCompact` again before the following call, which gives Claude one more call to save the log. The message printed on stderr is not shown to Claude, and `PreCompact` cannot inject context; the earlier warning already asked for the log before anything else. If that warning asked for a Read of the old log first, one more call is not enough, so there can be a second block: one for the Read, one for the Write.

It blocks only if all of these hold:

1. no valid `WORKLOG_WARN_TOKENS` override is set (an explicit checkpoint means the window is not the 1M the plugin assumes, so the backstop is disabled; a value with no valid entry does not count as an override);
2. a checkpoint was marked in this cycle, meaning a warning was delivered;
3. the work log was not written since that warning: it is missing, or unchanged compared with the snapshot (mtime in ns and size) stored in the newest marker at warning time. There is no clock comparison between the log and the marker; a marker without a snapshot falls back to "log exists and is not older than the marker". If the log path cannot be examined (permission error) the compaction is allowed;
4. no block has happened yet in this cycle (`<session-id>.blk0`), or only one has and the warning asked for a Read first (`<session-id>.blk1`). Each block can add one unbounded round of tool results, so there are never more;
5. the context estimate has reached the computed checkpoint (a compaction much earlier than that means the real window is smaller than assumed, so it is allowed);
6. the estimate plus 150,000 tokens still fits in the 1M window.

Each block costs one extra API call on the uncompacted context. Condition 6 means the backstop never applies with the default 1M compaction window (the checkpoint there is ~917k, so there is no room for one more call), and is useful with a smaller window such as 400k (about 600k of headroom). Compaction clears the block markers together with the checkpoint markers. Compaction is also allowed when the transcript is not readable or the trigger is not `auto`.

## Symlink safety

In the scratchpad nothing is touched if the directory is a symlink. In the project fallback, no `.gitignore` write, backup or pruning happens if `.worklogs` is a symlink or its resolved path is not inside the resolved project directory. The `.gitignore` is created exclusively, so an existing file or a dangling symlink is never written through, and pruning is limited to `<session-uuid>.md` and `<session-uuid>.prev.md` names and never follows symlinks. The warning itself is always sent.

## Organization rollout (claude.ai Team or Enterprise, Owner role)

1. **Build the zip:** run `plugin/build_zip.sh` from the repository root. It writes `build/worklog-guard-<version>.zip`.
2. **Upload it:** an owner opens claude.ai → Organization settings → Plugins & skills → Add → **Upload a plugin**, and uploads the zip.
3. **Set Default access** to **Required** (always on) or **Installed by default** (users can turn it off).
4. **Compaction window:** claude.ai → Organization settings → Claude Code → Managed settings, add the `env` block from [Checkpoints](#checkpoints).

Synced plugins load as `worklog-guard@synced` at each Claude Code start (v2.1.273+) for anyone signed in with a claude.ai account. They do not load with API-key auth, third-party providers, or `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`.

Do not set `allowManagedHooksOnly`: synced plugins are not force-enabled through managed `enabledPlugins`, so it could block this plugin's hooks along with every project's own hooks.

Unverified: whether plugins set to **Required** count as force-enabled with respect to `allowManagedHooksOnly`.

## Develop and test

Run these commands from the repository root:

```bash
(cd plugin/worklog-guard/hooks && python3 -m unittest worklog_guard_test.py)
claude plugin test plugin/worklog-guard
claude plugin validate plugin/worklog-guard
claude plugin validate .
WORKLOG_WARN_TOKENS=1000 claude --plugin-dir plugin/worklog-guard
```

`claude plugin validate .` checks the marketplace file, `.claude-plugin/marketplace.json` (marketplace name `clauds`). The last command fires the warning almost immediately; run `/compact` afterwards to see the log re-injected.

If another copy of the plugin is also installed, only one copy works in the session, and it may not be the one from `--plugin-dir`. Disable the installed copy while developing.

Bump `version` in `plugin/worklog-guard/.claude-plugin/plugin.json` for every release: clients stay on a version until the string changes.

To build the upload zip:

```bash
plugin/build_zip.sh
```

The script takes no argument and writes `build/worklog-guard-<version>.zip`. The zip contains the plugin manifest, `hooks/hooks.json`, `hooks/run.sh`, `hooks/worklog_guard.py`, `hooks/limit_guard.ts`, `hooks/shared_files.ts`, the license and this README. Tests, caches and dotfiles are left out.
