# Safe automatic switch

This page is the contract between two parts:

- **Clauds**, the menu bar app. It knows the limits of all accounts, and it can quit and open Claude.
- **worklog-guard**, the Claude Code plugin in `plugin/worklog-guard`. It runs inside each session. It
  knows if the session works, and it saves the session's work log.

The goal: when an account is near a limit, work continues with a different account, and no session loses
work. Change this page and both parts together.

## Rules that never change

1. Clauds asks a session to pause. It never stops a session that works, unless the user chooses that.
2. What is not known counts as "not ready". This includes a session without a status, an unreadable file,
   a version that is not known, and a session process without a session file.
3. Each part works without the other. Without the plugin, Clauds does not switch by itself while a
   session is open. Without Clauds, the plugin still saves logs and gives its limit notices.
4. No file here holds account names, emails, tokens, prompts, or text from a session.

## Files

All files are in `~/.claude/worklog-guard/`. Folders have mode 0700, and files have mode 0600. Every file
is JSON with `"v": 1`. Times are milliseconds since 1970. A writer writes a temporary file in the same
folder and renames it, except where the table says otherwise. A reader ignores a file that it cannot
read, that has a different `v`, or whose name does not match the id inside it.

| File | Writer | Reader | Content |
| --- | --- | --- | --- |
| `status/<session id>.json` | plugin, Python hooks | Clauds | `session_id`, `state`, `updated_at`, `plugin` (version) |
| `paused/<session id>.json` | plugin, module | plugin, Clauds | `session_id`, `at`, `cause`: `limit` or `switch` |
| `request.json` | Clauds | plugin, module | `id`, `created_at`, `expires_at` |
| `continue/<session id>.json` | Clauds | plugin, module | `session_id`, `id`, `created_at`, `expires_at`, `cause`: `switched` or `reset` |
| `owner/<session id>.json` | plugin, Python hooks | plugin | `session_id`, `root` (folder of the plugin copy), `at` |

The module writes with the plugin interface, which has no rename. A reader that finds an incomplete
`paused` file treats the session as paused.

## Session states

| `state` | Meaning | Ready? |
| --- | --- | --- |
| `working` | A turn runs, or it was interrupted and its end was not reported | no |
| `background` | The turn ended, but a background command, a subagent, a workflow, or a scheduled wake-up is open | no |
| `unsaved` | The session was asked to pause and ended its turn without a new work log | no |
| `ready` | The turn ended, nothing runs, and a pause that was asked for has its log | yes |

How the plugin sets the state, for the main conversation only:

- `SessionStart`: `ready`. With source `compact` the state does not change, because a turn can be running.
- `UserPromptSubmit` and `PostToolUse`: `working`. `PostToolUse` writes only if the state is different.
- `Stop`: `background` if `background_tasks` or `session_crons` has an entry, or if `background_tasks` is
  missing. Then, if a `paused` file exists and the work log is not newer than its `at`: the first time,
  the hook blocks the stop once and asks for the log; the second time, the state is `unsaved`. In all
  other cases `ready`.
- `SessionEnd`: the status file is removed. The `paused` file stays.

Status, paused, and owner files older than 14 days are pruned.

## Pause

The module gives a pause notice once for each loop (the main conversation, or one subagent) and cause:

- at 95% of the 5-hour limit or 98% of the weekly limit, as before;
- when `request.json` is valid, not expired, and its `id` was not announced to this loop.

When the main conversation gets a notice, the module writes the `paused` file. When a new prompt starts
without a notice, the module removes it first: the user, or a continue ticket, has moved on.

## Continue

The module looks for `continue/<session id>.json` when the session starts, and every 15 seconds while the
session is paused. A ticket counts only if it is not expired and the `paused` file exists. The module
removes the ticket first (one winner only), then the `paused` file, and then submits one prompt that asks
Claude to continue from the work log. So a session that was not paused never starts by itself.

## Two copies of the plugin in one session

A Mac can have a personal copy and an organization copy. Only one copy works in a session:

- On `SessionStart`, a hook claims the session in `owner/<session id>.json` under a file lock. It takes the
  claim if there is none, if the claim is its own, if the folder in the claim is gone, or if the claim is
  older than 10 seconds. If not, it stays silent.
- On other events, a copy whose folder is not in the claim stays silent. Without a claim, it takes it.
- The module does the same check when it has something to say, but it never writes a claim.

Versions before 1.6.0 do not know this rule. Clauds does not offer the plugin when an organization copy
exists.

## Clauds: which sessions are open

Clauds reads `~/.claude/sessions/*.json`, which Claude Code writes for each running session. It uses `pid`,
`sessionId`, `hostSessionId`, `entrypoint`, `status`, and nothing else. This format is internal to Claude
Code and can change, so Clauds also lists the running processes whose program is
`claude.app/Contents/MacOS/claude` in a Claude data folder. A process without a readable session file is an
unknown session, and it is not ready.

- Only sessions of the desktop app count (`entrypoint` is `claude-desktop`). A switch does not stop a
  session in a terminal.
- A session is ready if its plugin state is `ready` and Claude Code's own `status` is `idle`. The two must
  agree.

## Clauds: which account is next

This is one pure function: accounts, usage, and time in; one decision out.

Numbers must be live and less than 15 minutes old, for the current account too. If they are not, or if
claude.ai named a limit that Clauds could not read, that account is left out; for the current account the
decision is Stay. A kind of limit that Clauds does not know counts as "could not read" only above 93%, so
that a new kind on claude.ai does not stop every switch. A limit after its reset time is empty, and its
next reset time is not known.

1. **Stay** if no limit of the current account is reached: 95% for the 5-hour limit, 98% for a weekly
   limit, also one for a single model.
2. **Wait** if every reached limit resets within 10 minutes.
3. **Candidates** are the other accounts at 80% or less of the 5-hour limit and 93% or less of every weekly
   limit.
4. **Switch** to the candidate whose weekly allowance would be lost soonest: the highest value of
   `(98 - weekly percent used) / hours until the weekly reset`. The hours are at least 1. Without a known
   reset time they are 168. This uses the weekly limit for all models; if there is none, the fullest
   weekly limit.
5. Candidates within 10% of the best value count as equal. Among those, the one with the most 5-hour room
   wins, then the order in the panel.
6. **Wait** if there is no candidate, until the earliest time at which an account can work again. For each
   account this is the latest reset time among its blocking limits: the reached limits of the current
   account, and the limits of another account that are above the numbers in rule 3. An account with a
   blocking limit and no known reset time is left out. If none is left, Clauds only tells the user.

After a switch or a question, Clauds makes no new one for 20 minutes.

`Clauds --auto-switch-check` tests the decision on fixed numbers. `Clauds --rotation-check` runs this rule
and the rule of version 1.0.1 on the same simulated weeks, and prints the hours without a usable account
and the weekly allowance that was lost.

## Clauds: the switch

| Step | What happens | Next |
| --- | --- | --- |
| Watching | The decision says switch | Asking |
| Asking | Clauds writes `request.json`. It expires after 30 minutes | Waiting |
| Waiting | Clauds looks at all open sessions every 5 seconds | All ready two times in a row: Switching. After 10 minutes: Question |
| Question | Clauds names the number of sessions that are not ready, and why. Choices: Keep Waiting, Switch Now, Cancel | Waiting, Switching, or Watching |
| Switching | Clauds records the paused sessions, checks one last time that all are ready, and quits Claude | Continuing |
| Continuing | Clauds writes one ticket for each paused session, opens Claude, and opens each of these sessions with its `claude://` link | Watching |

- `request.json` is removed when the switch is canceled or not necessary any more, and always before the
  first ticket is written. If it stayed, a session that continues would be asked to pause again.
- If the user cancels, paused sessions stay paused. The user can answer in them to continue.
- **Wait** decisions do not quit Claude. In the mode Switch Automatically, Clauds writes a ticket with the
  cause `reset` for each paused session when the limit is reset.
- In the mode Ask Me First, Clauds asks before the step Asking. In the mode Off, it does nothing.
- The automatic switch needs Share Code Sessions, because the next account must see the same sessions. It
  does not work in Side by Side.
- A switch by hand uses the same check: if a session is not ready, Clauds asks first.

## Clauds: the offer to install the plugin

At the first start, and once after an update that brings a newer plugin, Clauds shows an offer. It never
installs without a yes, and after a no it does not ask again for the same version. The panel has a menu
item for later.

- **Personal:** the plugin is inside the app. Clauds copies it to
  `~/Library/Application Support/Clauds/plugin`, adds that folder as a plugin marketplace, and installs the
  plugin at user scope with the `claude` program that the Claude app brings. All accounts on the Mac share
  this installation.
- **Organization:** only an admin can install it for everyone. Clauds saves the zip and opens claude.ai,
  where the admin uploads it.
- If an organization copy already exists on this Mac, Clauds says that and offers nothing.

## Known limits

- Chats and other work in the Claude app that are not Code sessions are not seen. A switch quits them.
- After the user presses Stop, the state stays `working` until the next turn ends. Clauds then asks.
- A turn can start in the moment between the last check and the quit. Its last saved log is kept.
