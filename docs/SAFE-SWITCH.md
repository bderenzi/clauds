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
| `status/<session id>.json` | plugin, Python hooks | plugin, module; Clauds | `session_id`, `state`, `updated_at`, `plugin` (version) |
| `paused/<session id>.json` | plugin, module | plugin, Clauds | `session_id`, `at`, `cause`: `limit` or `switch` |
| `request.json` | Clauds | plugin, module | `id`, `created_at`, `expires_at` |
| `continue/<session id>.json` | Clauds | plugin, module | `session_id`, `id`, `created_at`, `expires_at`, `cause`: `switched` or `reset` |
| `owner/<session id>.json` | plugin, Python hooks | plugin | `session_id`, `root` (folder of the plugin copy), `at` |
| `settings.json` | Clauds | plugin, Clauds | `five_hour_stop`: a whole number from 50 to 99 |

The module writes with the plugin interface, which has no rename. A reader that finds an incomplete
`paused` file treats the session as paused.

### The limit that the user sets

`five_hour_stop` in `settings.json` is the percent of the 5-hour limit at which sessions pause and Clauds
looks for the next account. In this page, "the stop" is this number. Without the file, or with a value that
is not valid, the stop is 95. The weekly stop is always 98.

- The user sets it in the panel ("Pause at"). Clauds keeps it in `accounts.json` and writes it to
  `settings.json` at each change and at its start. If Clauds has no value and the file has a valid one, Clauds
  takes it over, and writes the file again in its own form. If the file cannot be written, the old value stays.
  So both parts use the same number.
- If you write the file by hand, write plain JSON in UTF-8: the two keys, each one time. Clauds does not read
  some unusual files that the plugin reads, for example a file of more than 64 KB. Then the panel shows 95 until
  you choose a number there.
- The plugin reads the file at each check, so a change counts at once in open sessions. A lower value gives the
  notice at the next tool call or typed prompt. A higher value takes back no notice, and a change alone never
  gives a second notice in the same window.

## Session states

| `state` | Meaning | Ready? |
| --- | --- | --- |
| `working` | A turn runs, or it was interrupted and its end was not reported | no |
| `background` | The turn ended, but a background command, a subagent, a workflow, or a scheduled wake-up is open, or it is not known if one is | no |
| `failed` | The turn ended with an error, for example at a usage limit. Claude Code does not say what still runs | no |
| `unsaved` | The session was asked to pause and ended its turn without a new work log | no |
| `ready` | The turn ended, nothing runs, and a pause that was asked for has its log | yes |

How the plugin sets the state, for the main conversation only:

- `SessionStart`: with source `startup`, `ready`. With `compact` the state does not change, because a turn
  can be running. With `resume`: `unsaved` if a `paused` file exists and the work log is not newer than its
  `at`; if not, `ready`, but only if the last thing the plugin saw in this session was a turn that ended
  with nothing open; if not, `background`, because scheduled wake-ups come back. With any other
  source, such as `clear`, `background`, because background work of the old conversation goes on. The next
  `Stop` settles it.
- `UserPromptSubmit` and `PostToolUse`: `working`. `PostToolUse` writes only if the state is different.
- `Stop`: `background` if `background_tasks` or `session_crons` has an entry, or if `background_tasks` is
  missing. Then, if a `paused` file exists and the work log is not newer than its `at`: the first time,
  the hook blocks the stop once and asks for the log; the second time, the state is `unsaved`. In all
  other cases `ready`. If the log of a pause starts with the line `NOTHING TO CONTINUE`, the hook also removes
  the `paused` file (see below).
- `StopFailure`: `failed`.
- `SessionEnd`: the status file is removed. The `paused` file stays.

Status, paused, and owner files older than 14 days are pruned.

## Pause

The module gives a pause notice once for each loop (the main conversation, or one subagent) and cause:

- at the stop of the 5-hour limit or 98% of the weekly limit;
- when `request.json` is valid, not expired, and its `id` was not announced to this loop. Only sessions of the
  desktop app hear a switch request (`CLAUDE_CODE_ENTRYPOINT` is `claude-desktop`), because a switch does not stop
  a session in a terminal.

A session that is idle has no tool call, so it would not hear a request, and only a turn can change its state. So
every 15 seconds the module looks for a valid request too. If the main conversation has not heard it, Claude Code's
own status is `idle`, and the state is not `ready` (a state that is missing or cannot be read is not `ready`), the
module writes the `paused` file and submits the switch notice as a prompt. The `Stop` of that turn settles the state.
A session is woken once for each request, and never for a limit. A `/clear` or a resume starts that count again. If
Claude Code does not take the prompt, the module takes the `paused` file back and tries again at a later look. A
session that is `ready`, `busy`, or `waiting` is not woken. A session can be idle and not `ready` after a restart of
Claude, after a turn that failed, or while only a background command or a scheduled wake-up is open. Claude Code calls
that `idle` too.

The switch notice asks Claude to cancel the scheduled wake-ups of the session and to name them in the log: a session
with a wake-up is not `ready`, and the log is what continues after the switch. The prompt that continues the session
asks Claude to schedule them again first, also if the work is finished.

Work that the user stopped must not start again because of a switch. The notice that wakes a session tells Claude to
treat it as work that waits for an answer of the user, and the prompt that continues a session tells Claude not to
continue it.

If a switch request reaches a loop whose limit pause still stands, the notice is short and names only what is
new. The `paused` file gets the cause `switch` but keeps its `at`, so a log that was written after the first notice
counts. If a limit is reached while a pause for a switch stands, there is no second notice, and the limit does
not count as told. When a new prompt of the user moves the session on, the next notice is the full one again.

Stopping takes time. A subagent hears the notice at its next tool call, and it can need up to 5 minutes from
then to hand back. The notice gives it that time, and it asks the main conversation to end its turn without
waiting, and to add each report that comes later to the work log. Until the last one is back, the state is
`working` or `background`, so the session is not ready.

When the main conversation gets a notice, the module writes the `paused` file. When a new prompt of the user
starts a turn without a notice, the module removes it first: the user has moved on. A message that the
running turn reads, a slash command, and a message that a machine delivers do not end the pause. A message
that comes too late for the running turn starts its own turn, so it does end the pause.

A pause can also end with the turn. If nothing is left to do, or only an answer of the user is missing, and no
wake-up is scheduled or must be scheduled again, the notice asks Claude to make the first line of the work log
exactly `NOTHING TO CONTINUE`. When the turn ends with such a log and nothing runs, the `Stop` hook removes the
`paused` file and sets `ready`. Then no ticket continues the session, and no work starts that nobody needs. A pause
that a new notice wrote in the meantime stays, and a log with a time in the future ends no pause.

## Continue

The module looks for `continue/<session id>.json` when the session starts, and every 15 seconds after
that. A ticket counts only if it is not expired, the `paused` file exists, and the ticket is
not older than the pause (`created_at` is not before `at`). If the `paused` file has no readable `at`, the
age of the ticket is not compared. A ticket left from an earlier pause does not end a later one. While Claude
Code says that the session is `busy` or `waiting`, the ticket stays where it is until a later check.

The module removes the ticket first (one winner only), then the `paused` file that it looked at, and then
submits one prompt that asks Claude to continue from the work log. If a new notice wrote that file again in
the meantime, or if it cannot be removed, the pause stays and the prompt does not enter. A ticket never
starts a session that was not paused. Only a request for a switch can wake one (see [Pause](#pause)).

## Two copies of the plugin in one session

A Mac can have a personal copy and an organization copy. Only one copy works in a session:

- On `SessionStart`, a hook claims the session in `owner/<session id>.json` under a file lock. It takes the
  claim if there is none, if the claim is its own, if the folder in the claim is gone, or if the claim is
  older than 10 seconds. If not, it stays silent.
- Two folders with the same parent folder are two versions of one copy, not two copies: Claude Code keeps
  the old version for a while after an update. The new version takes the claim at any event.
- On other events, a copy whose folder is not in the claim stays silent. It takes the claim if there is none, or
  if the folder in the claim is gone.
- The module does the same check when it has something to say, but it never writes a claim.

Versions before 1.6.0 do not know this rule. So Clauds installs no personal copy next to an organization copy
that is older than 1.6.0.

## Clauds: which sessions are open

Clauds reads `~/.claude/sessions/*.json`, which Claude Code writes for each running session. It uses `pid`,
`sessionId`, `hostSessionId`, `entrypoint`, `status`, and nothing else. This format is internal to Claude
Code and can change, so Clauds also lists the running processes whose program is
`claude.app/Contents/MacOS/claude` in a Claude data folder. A process without a readable session file is an
unknown session, and it is not ready. If the folder does not exist, there are no session files; the process
list still counts. If the folder is there but cannot be read, nothing is known.

Claude Code also runs its own program for a search inside a shell command. A process that a session started,
directly or through other processes, is a part of that session and not a session of its own. A process that
Clauds itself started, to look for the plugin or to install it, is no session.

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

1. **Stay** if no limit of the current account is reached: the stop for the 5-hour limit (95% if the user set
   nothing), 98% for a weekly limit, also one for a single model.
2. **Wait** if every reached limit resets within 10 minutes.
3. **Candidates** are the other accounts at 80% or less of the 5-hour limit (15 points below the stop, if that is
   less) and 93% or less of every weekly limit. An account that Claude never opened has no data folder and starts at the sign-in screen, so it is
   not a candidate. The user can still switch to it by hand.
4. **Switch** to the candidate whose weekly allowance would be lost soonest: the highest value of
   `(98 - weekly percent used) / hours until the weekly reset`. The hours are at least 1. Without a known
   reset time they are 168. This uses the weekly limit for all models; if there is none, the fullest
   weekly limit.
5. Candidates within 10% of the best value count as equal. Among those, the one with the most 5-hour room
   wins, then the order in the panel.
6. **Wait** if there is no candidate, until the earliest time at which an account can work again. For each
   account this is the latest reset time among its blocking limits: the reached limits of the current
   account, and the limits of another account that are above the numbers in rule 3. An account with a
   blocking limit and no known reset time is left out. If none is left, Clauds does nothing until the
   numbers change.

After a switch or a question, Clauds makes no new one for 20 minutes.

`Clauds --auto-switch-check` tests the decision on fixed numbers. `Clauds --rotation-check` runs this rule
and the rule of version 1.0.1 on the same simulated weeks, and prints the hours without a usable account
and the weekly allowance that was lost.

## Clauds: the switch

| Step | What happens | Next |
| --- | --- | --- |
| Watching | The decision says switch | Asking |
| Asking | Clauds writes `request.json`. It expires after 5 minutes. While Clauds waits, it writes the file again with the same `id` and a later time, so that no request outlives Clauds | Waiting |
| Waiting | Clauds looks at all open sessions every 5 seconds | All ready two times in a row: Switching. After 10 minutes, or at once if only sessions without a status are not ready: Question. The 10 minutes are two times the 5 minutes that a subagent can need to stop |
| Question | Clauds names the number of sessions that are not ready, and why. If all are ready but the usage numbers are too old for a decision, it says that. It goes on looking and keeps the text true; when all are ready and the switch can start, the question closes by itself. Choices: Keep Waiting, Switch Now, Cancel | Waiting, Switching, or Watching |
| Switching | Clauds checks one last time that all are ready, records the paused sessions, removes `request.json`, and quits Claude | Continuing |
| Continuing | With Share Code sessions, Clauds writes one ticket for each recorded session. It opens Claude, and opens each of these sessions with its `claude://` link. A ticket expires after 30 minutes | Watching |

- `request.json` is removed when the switch is canceled or not necessary any more, and always before the
  first ticket is written. If it stayed, a session that continues would be asked to pause again.
- The recorded sessions are the open ones that are paused, the ones that Clauds saw paused while it waited,
  and the ones that an earlier switch left paused when it failed or ended. Each gets one ticket, and only if
  its `paused` file is still there. So a switch that works in the second try continues all of them.
- An account that Claude never opened starts at the sign-in screen, and no session continues there. The
  question says that. Clauds writes no ticket for it and opens no session.
- No time limit ever quits Claude. If sessions are not ready, only the user can choose Switch Now.
- If the user cancels while Clauds waits, paused sessions stay paused. The user can answer in them to
  continue. Cancel in a question that comes before Clauds asked any session changes nothing: sessions that an
  earlier switch left paused still continue later.
- Switch Now in the panel, while Clauds waits, never stops work without a question. If not all sessions are
  ready, it opens the question of the step Question. If a text says that all sessions are ready, its button
  checks that again, directly before the quit.
- While Clauds waits, it makes the decision again after each usage read. If a different account is now the
  best one, that one is the target. If no switch is necessary any more, Clauds stops waiting.
- If the quit or the change of the folders fails, Clauds writes no `switched` ticket and tells the user. The
  folders go back to where they were. If Claude was open and is closed now, Clauds opens it again, and opens
  the recorded sessions with their links, so that a later `reset` ticket finds them. It opens the sessions too
  if the user opened Claude again before the folders moved: they are not open in that Claude.
- If the folders cannot go back, Clauds saves which account's data is in Claude's folder, or that none is. If
  Claude's folder has data that belongs to no saved account, the next switch moves it to its own folder in
  `Profiles` and tells the user. Nothing is deleted.
- From the quit until the sessions are open again, Clauds refuses each other change of the folders: remove an
  account, Side by Side, and Share Code sessions. The mode of auto-switch cannot change either. If the user
  quits Clauds, or an update starts, while Clauds changes folders for any reason, Clauds first finishes that,
  for at most 2 minutes.
- Before a change of Share Code sessions or Side by Side, Clauds copies all session folders. Without a complete
  copy it changes nothing, and also not if `SharedSessions` or its owner record is locked. If the change fails,
  the copy takes the place of the folders, so that everything is exactly as before, and the old settings come
  back. What the failed change left goes to `SharedSessions/_conflicts/failed change`. Clauds opens Claude again
  if it was open, and then shows the error.
  If the copy cannot take the place of the folders, for example because a folder is locked in the Finder, each
  account gets its own files again, one by one. The shared folder gets back the items of its own that are not
  sessions, and the copy stays on the disk.
- Clauds always finishes its own check of the session folders first. If the user opens Claude during that time,
  during the quit, or during the copy, nothing changes, Claude stays open, and Clauds says so.
- A question about Share Code sessions says if Claude quits. If the user opens Claude while the question is on
  the screen, Clauds asks again after the yes, with a text that says so.
- A question that Clauds shows without a click of the user does not take the keyboard. Return in a different
  app can never start a switch.
- A change of the clock of the Mac, or sleep, makes no wait of Clauds shorter or longer: the waits count only
  the time in which the Mac is awake.
- **Wait** decisions do not quit Claude. When the limit of the current account is reset, Clauds writes a
  ticket with the cause `reset` for each paused session, so that it continues without a switch. It does this
  in two cases: in the mode Always after a Wait decision, and for each kind of switch, also by
  hand, when Clauds itself stopped waiting because no switch was necessary or possible any more, or when the
  switch failed. In the second case the sessions paused for a switch that did not happen, and they must not
  stay paused. This is possible because the account stays the same. If a failed switch leaves a different
  account active, the sessions continue there only with Share Code sessions. After a switch by
  hand it does not need usage numbers either: only a limit that is known to be reached holds the ticket back.
  After Cancel, and when the user selects the mode Off during a switch that Clauds started, Clauds writes no
  ticket.
- In the mode Ask, Clauds asks before the step Asking. The choices are Switch Once, Always Switch,
  and Not Now. Always Switch turns on the mode Always, after one more question that names what
  this means. If the user says no there, nothing changes and nothing is switched. If it is not known which
  sessions are open, or none of them has the plugin, none can be asked to save: the question says that their
  unfinished work stops, and Switch Once switches at once. A click does what the question on the screen said:
  if it said that Clauds asks the sessions to save, Switch Once always waits for them. In the mode Off, Clauds
  does nothing. Only the user can turn on the mode Always, and the panel can turn it off again.
- A new installation starts in the mode Ask. An installation that already has saved accounts keeps
  its mode, and Off if none was saved.
- Auto-switch, so both Ask and Always, needs Share Code sessions, because the next
  account must see the same sessions. If sharing is off and the user selects one of these modes, Clauds
  offers to turn sharing on, and selects the mode only if that worked. If the user turns sharing off, the
  mode becomes Off, and the question says that. A saved mode without sharing becomes Off at the start of
  Clauds, with a note in the panel. Auto-switch does not work in Side by Side, so there the mode stays as it
  is, also when sharing is turned off or was off at the start. A switch by hand works without sharing.
- A switch by hand uses the same check. If all sessions are ready, Clauds asks as before. If not, the
  choices are: Save and Switch (the steps from Asking on, with the account that the user chose), Switch Now,
  and Cancel. Save and Switch is not offered if no open session has the plugin, or without Share Code sessions.
  If Claude is closed, there is no question.

## Clauds: the offer to install the plugin

The plugin is inside the app, as a marketplace folder and as a zip. Clauds shows an offer at the first start,
and once after an update that brings a newer plugin. It never installs without a yes. After a no it does not
ask again for the same version. The gear menu always has the item "Work Log Plugin…".

- **Personal:** Clauds copies the folder to `~/Library/Application Support/Clauds/plugin`, adds it as the plugin
  marketplace `clauds`, and installs the plugin at user scope. It does this with the `claude` program that the Claude
  app downloads, after a check that Anthropic signed it. All accounts on the Mac share this installation.
- **Organization:** only an owner can add it for everyone. Clauds shows the zip in the Finder and opens
  claude.ai, where the owner uploads it.
- If a copy from claude.ai exists on this Mac, the offer does not come by itself. The menu item says which
  version is there. Each account has its own copy, and Claude updates it only while that account is in use. So the
  menu item names the newest copy, and also the oldest one if they differ. If some accounts do not have a copy, it
  can also install the personal copy, but only if each copy from claude.ai is 1.6.0 or newer, because older versions
  do not know the rule for two copies.
- The offer does not come while a switch runs or waits, or while a different question of Clauds is open. Then it
  comes later.
- An installation of the old app name, Claude Switcher, keeps its old data folder until a start while Claude is
  closed. Until then Clauds installs nothing, because Claude Code reads the plugin at the path of that folder.

## Known limits

- Chats and other work in the Claude app that are not Code sessions are not seen. A switch quits them.
- If the `Stop` hook of another plugin makes the turn go on, the state can be `ready` too early. Claude
  Code's own `status` is not `idle` then, so Clauds does not count the session as ready.
- In a terminal, `/resume` can move a program from a conversation with an open background command to a
  different, quiet conversation. That conversation can be `ready` while the command still runs. The state
  belongs to a conversation, not to a program. A switch does not quit terminal sessions, so nothing is lost.
- After the user presses Stop, the state stays `working` until the next turn ends. Claude Code can refuse prompts of
  plugins after a Stop. Then the module cannot wake the session, and Clauds asks the user.
- If the user cancels the switch, the wake-ups that Claude canceled for it stay canceled until the user answers in the
  session, or until a later switch continues it. The notice asks Claude to schedule them again then, and the work log
  names them. If the user answers while Clauds still waits, a wake-up that is scheduled again holds up the switch, and
  Clauds asks the user after 10 minutes.
- If the user sends a prompt in the same moment in which the module wakes the session, the notice can come after the
  turn of that prompt. Clauds waits for it.
- If a `/clear` or a resume into a different conversation comes between the submit of the notice and its turn, the
  notice can arrive in the new conversation.
- In a session that also has a copy of version 1.6.0 or 1.7.0, that copy refuses the prompt that wakes the session.
  Clauds then asks the user after 10 minutes.
- A turn that ends at a usage limit before the session was asked to pause leaves the state `failed`. A request for a
  switch wakes that session, but the limit can stop this turn too. Then the state stays `failed`, and Clauds asks the
  user.
- Clauds keeps only in memory that paused sessions must continue after a reset. If Clauds is quit before that,
  they stay paused until the user answers in them.
- After a switch by hand without Share Code sessions, the next account does not see the sessions of this one.
  The question says that, but there is no question if Claude is closed. Paused sessions stay paused until the
  user answers in them.
- A subagent that runs one long command hears the notice only when that command ends. Clauds waits for it, and
  asks the user after 10 minutes.
- If a paused session still works, or has a subagent, for 30 minutes after its ticket was written, the ticket
  expires. The session then stays paused until the user answers in it.
- A new pause can begin after the module's last look, before its prompt starts a turn. The prompt then still
  enters. The new pause stands, and Clauds waits for the session as for each session that works.
- Fast work can use the rest of the limit after the notice, before the subagents have stopped. The turn then
  ends at the limit, and the state is `failed`. Such a session never counts as ready, so Clauds asks the user
  after 10 minutes. The pause stands, so a ticket still continues the session.
- If another plugin drops a prompt of the user while the module takes the ticket, the ticket is used up. The
  session then stays paused until the next ticket, or until the user answers in it.
- If the clock of the Mac goes back during a pause, a new ticket can look older than the pause. The session
  then stays paused until the user answers in it.
- A turn can start in the moment between the last check and the quit. Its last saved log is kept.
