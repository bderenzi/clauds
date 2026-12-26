<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Clauds icon">
</p>

<h1 align="center">Clauds</h1>

<p align="center">
  <b>Your Code sessions in every account. Automatic switching near a limit.</b><br>
  A macOS menu bar app that switches the Claude desktop app between accounts. Every account stays signed in.
</p>

<p align="center">
  <a href="https://github.com/codeFi/clauds/actions/workflows/build.yml"><img src="https://github.com/codeFi/clauds/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black.svg" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-5.10-orange.svg" alt="Swift 5.10">
</p>

<p align="center">
  <img src="docs/images/film.webp" width="900" alt="A film of Clauds: the 5-hour limit fills up, Clauds suggests the next account, the sessions save their work, Claude opens with that account, and the sessions continue. Then: the work log of a session, and how Clauds and the work log plugin work together">
</p>

> [!IMPORTANT]
> Clauds is an independent project. It is not made, endorsed, or supported by Anthropic.
> "Claude" is a trademark of Anthropic, PBC.

## Contents

- [Why](#why)
- [Your work goes on](#your-work-goes-on)
- [Features](#features)
- [Screenshots](#screenshots)
- [Requirements](#requirements)
- [Install](#install)
- [First use](#first-use)
- [How to use it](#how-to-use-it)
- [Privacy and security](#privacy-and-security)
- [Limits](#limits)
- [Troubleshooting](#troubleshooting)
- [Uninstall](#uninstall)
- [How it works](#how-it-works)
- [Development](#development)
- [Contributing](#contributing)
- [Other systems](#other-systems)
- [License](#license)

## Why

The Claude desktop app holds one login at a time. If you have a work account and a personal
account, you must sign out and sign in again each time, and you wait for an email code each time.

And when one account reaches its limit, your Code sessions stop there, although a different account has room.

Clauds solves both:

- **Your sessions come with you.** All accounts in the same organization can use the same Code sessions. Start a
  session with one account, and continue it with the next one.
- **The switch can happen by itself.** Near a limit, Clauds asks your sessions to save their work, goes to the account
  with room, and continues the sessions there.
- **No account is signed out.** Clauds keeps one Claude data folder for each account. A switch by hand takes one click.

## Your work goes on

This is an automatic switch, from the limit to the next account:

| Step | What happens |
| --- | --- |
| 1 | The account in use is near its limit: 95% of the 5-hour limit, or the number that you set. |
| 2 | Your open Code sessions save a work log and pause. |
| 3 | When all of them are ready, Claude closes and opens again with the account that has room. |
| 4 | The same sessions open there, read their log, and continue. |

To set it up, one time:

1. [Add your accounts](#first-use), and sign in to each one for live usage.
2. In the panel, turn on [**Share Code sessions**](#share-code-sessions), and keep **Side by Side** off.
3. Install [the work log plugin](#the-work-log-plugin): the gear menu, then **Work Log Plugin…**
4. Next to **Near a limit**, choose [**Always** or **Ask**](#near-a-limit-off-ask-or-always).

You stay in control: with **Ask**, nothing switches without your click. Read
[what to know about the terms](#near-a-limit-off-ask-or-always) before you choose **Always**.

### Clauds and the work log plugin

Clauds knows your accounts. The [work log plugin](#the-work-log-plugin) knows what your sessions do. Together they
move your work from one account to the next:

| | Clauds | The work log plugin |
| --- | --- | --- |
| Where it runs | In the menu bar | In each Code session |
| Before a switch | Sees that a limit is near, and tells the sessions | Asks Claude to write down the goal, the state, the decisions, and the next steps, and to pause |
| The switch | Waits until all sessions are ready, then opens the next account | Tells Clauds when a session is ready |
| After the switch | Tells the plugin which sessions can go on | Gives Claude the log back, and the session continues |

What you get:

- **The limit does not cut off your work.** Sessions save it first.
- **You do not have to explain it again.** Each session knows its goal and its next step.
- **You do not have to be there.** With **Always**, the switch and the restart of the work happen by themselves when
  all sessions are ready. If one is not ready after 10 minutes, Clauds asks you.
- **Less repeated work.** Claude does not have to find out everything again. That saves tokens too.
- **Long sessions remember more.** Claude also gets the log back after it shortens a long conversation. This helps
  each day, also if you never switch.

Each one works alone too. Without the plugin, Clauds can still switch, but your sessions cannot save their work first.
So it asks you before it switches while a Code session is open. Without Clauds, the plugin still keeps the log and
pauses near a limit, but nothing switches the account.

## Features

- **Shared Code sessions.** Continue the same Code session from a different account. There are no
  copies: all accounts in the same organization use the same session files.
- **Automatic switching.** Near a limit, the app switches by itself, asks you, or does nothing: **Always**, **Ask**, or
  **Off**. You set at which part of the 5-hour limit this starts.
- **No lost work.** Before a switch, the app looks at your open Code sessions. It asks them to save a work
  log and to pause, waits until they are ready, and continues them after the switch.
- **The next account.** The app names the best account to go to: one that has room, and whose unused weekly
  limit would be lost first. If no account has room, you see which one is back first.
- **One-click switch.** Click an account in the menu bar. Claude opens again with that account.
- **Live usage.** See the 5-hour limit, the weekly limit, and the weekly per-model limit of each account, with
  the reset times, and the day on which each week starts again.
- **An icon that shows your usage.** A star goes around the cloud in the menu bar as your 5-hour limit fills up.
- **Side by Side.** Run one Claude copy for each account, all at the same time. No restart.
- **Session owners.** The app records which account made each session. In Side by Side, each
  account sees only its own sessions (unless you turn on sharing there, which is risky).
- **Work log plugin.** The app comes with [worklog-guard](plugin/worklog-guard/README.md), a plugin for Claude
  Code. It keeps a work log of each session, also when Claude shortens a long conversation.
- **Chat windows.** Open claude.ai for any account in its own window, with its own login.
- **Start at Login.**
- **Self-update.** The app tells you when a new version is ready, shows what is new, and installs
  it when you say so. Each update has a signature that the app checks.
- **Local only.** No server, no analytics, no telemetry. The app does not read your tokens,
  cookies, or passwords.
- **Small.** One Swift package. One dependency (Sparkle, for the updates).

## Screenshots

| Restart mode | Side by Side |
| --- | --- |
| <img src="docs/images/panel-dark.png" width="380" alt="The panel in dark mode: the current account with its limits, two other accounts, and the settings"> | <img src="docs/images/side-by-side-dark.png" width="380" alt="The panel in dark mode with Side by Side on: two open accounts"> |
| <img src="docs/images/panel-light.png" width="380" alt="The panel in light mode"> | <img src="docs/images/side-by-side-light.png" width="380" alt="The panel in light mode with Side by Side on"> |

The pictures use fake accounts. The app makes them itself with `--render-demo`.

## Requirements

- macOS 14 (Sonoma) or later
- The [Claude desktop app](https://claude.ai/download)
- Only if you build the app yourself: Xcode 15.3 or later, or the Swift 5.10 toolchain

## Install

There are two ways. Use only one.

### Way 1: download the app

1. Download `Clauds-2.0.0.dmg` from the
   [latest release](https://github.com/codeFi/clauds/releases/latest).
2. Open the file. Drag **Clauds** to the **Applications** folder.
3. Open **Clauds** from Applications.
4. macOS blocks the first start. Permit the app one time, as the next part shows.

The download works on Apple silicon Macs and on Intel Macs.

#### The app is not notarized

> [!WARNING]
> The download is **not notarized by Apple**. macOS says that it cannot check the app for
> malicious software, and does not open it at the first start. This is expected.

"Notarized" means that the developer has a paid Apple Developer account, and that Apple scanned the
app. This is a free project without such an account. The app has only an ad-hoc signature (a
signature with no identity).

What this means for you:

- macOS cannot tell you who made the app. You must decide if you trust it.
- The full source code is in this repository. You can read it, and you can build the app yourself
  (Way 2). The result is the same app.
- Each release lists the SHA-256 checksum of the file. Compare it to make sure that the download is
  the file that was published:
  `shasum -a 256 ~/Downloads/Clauds-2.0.0.dmg`

To permit the app, one time:

1. Open the app. A warning shows. Click **Done**. Do not click **Move to Trash**.
2. Open **System Settings > Privacy & Security**.
3. Go down to **Security**. Next to "Clauds was blocked", click **Open Anyway**.
4. Click **Open Anyway** again, and type your Mac password.

Or do it in Terminal, one time:

```bash
xattr -dr com.apple.quarantine "/Applications/Clauds.app"
```

This command removes the "downloaded from the internet" mark from the app. Use it only for an app
that you trust.

### Way 2: build the app yourself

This takes about one minute. macOS shows no warning, because the app is made on your Mac.

```bash
git clone https://github.com/codeFi/clauds.git
cd clauds
./build.sh --install
open "/Applications/Clauds.app"
```

`./build.sh --install` builds the app, gives it an ad-hoc signature, and copies it to
`/Applications`. Without `--install`, the app is only in `build/Clauds.app`.

### Updates

The app updates itself.

- At its second start, the app asks if it can look for updates automatically. If you say yes, it
  looks one time each day.
- When a new version is ready, a window shows the release notes and three buttons:
  **Skip This Version**, **Remind Me Later**, and **Install Update**. Nothing installs without your click.
- To look now, use **Check for Updates…** in the gear menu. To turn the automatic check off, use
  **Check for Updates Automatically** there.
- An update keeps your accounts and logins.
- After an update, macOS does not show the "not notarized" warning again.

How it stays safe: each update file has a signature made with a secret key that only the
maintainer has. The app checks the signature and refuses a file that does not match. See
[docs/RELEASING.md](docs/RELEASING.md).

#### If you used "Claude Switcher"

Clauds had the name "Claude Switcher" before. That app cannot update itself to Clauds.

1. Quit Claude Switcher and move `/Applications/Claude Switcher.app` to the Trash.
2. Install Clauds.
3. Quit Claude, then start Clauds one time. It moves your saved accounts from
   `~/Library/Application Support/ClaudeSwitcher` to `~/Library/Application Support/Clauds`.
   While Claude is open, Clauds uses the old folder and moves nothing.
4. Sign in for live usage again: open the … menu of each account, then **Sign In for Live Usage…**.

If you built the app yourself and want to stay on your own build, turn the automatic check off.
An update replaces your build with the release build.

## First use

1. Open the Claude desktop app and sign in to your first account, as usual.
2. Open Clauds. At the first start, it asks if it can start at login. Choose what you want.
   Then it offers the work log plugin: with **Install for Me**, your Code sessions save their work before a
   switch. Read [The work log plugin](#the-work-log-plugin) first if you want to know more.
   Then click the Clauds icon in the menu bar.
3. Click **Save Current Claude Login as Account…** and give it a name. No files move.
4. Click **Add account** and give the second account a name.
5. A sign-in window opens. Sign in to the second account there. This login is for the live usage
   numbers and the chat window. The window closes by itself when the login is good.
6. Click the new account in the list. Claude opens again for it. Sign in there too. This login is for the
   Claude app. With **Side by Side** on, Claude opens for the new account by itself.

You do steps 5 and 6 one time for each account. After that, both logins stay.

> [!NOTE]
> Why two sign-ins? The Claude app keeps its login in its own encrypted store. Clauds does
> not read that store. So the Claude app and the Clauds web views each need a login.

## How to use it

### Switch accounts (restart mode)

Click an account in the list, or click **Switch** next to the suggested account. Claude quits, and opens again
with that account. This takes some seconds.

A quit of Claude stops its running Code sessions. So the app looks at them first:

| Your sessions | What the app does |
| --- | --- |
| All are ready | It asks one time, then switches. |
| One or more still work | It asks what to do: **Save and Switch**, **Switch Now**, or **Cancel**. |

- **Save and Switch** asks each session to save its work log and to pause. The app switches when all of them are
  ready. Background work can need 5 minutes or more to stop. After the switch, the sessions continue by
  themselves.
- **Switch Now** switches at once. Work that is not saved stops.
- While the app waits, the panel has the buttons **Switch Now** and **Cancel**. After 10 minutes, the app asks you
  again. It never quits Claude in the middle of work by itself.

What you see in your sessions during **Save and Switch**:

- A session that works hears the request at its next step. It saves its work log and ends its turn.
- A session that is open but not ready, for example after a restart of Claude, gets a message from the plugin. You did
  not write this message. The session saves its work log and is then ready.
- If Claude planned to wake up later in a session, it is asked to cancel that for the switch, and to plan it again
  after the switch.
- After the switch, a session with open work gets one more message from the plugin, and continues. Work that you stopped
  yourself waits for you, and so does a session that has nothing left to do.

**Save and Switch** needs [the work log plugin](#the-work-log-plugin) and **Share Code sessions**. Chats in the
Claude app are not Code sessions: the app does not see them, and a switch quits them.

### The next account

The card of the current account ends with one line:

- **Next** names the account that has room now, and whose unused weekly limit would be lost first. Use your
  accounts in this order, and you get the most out of all of them.
- **First back** shows if no other account has room. It says which one can work again first, and when.

**When each week starts again** shows the day on which each account gets its full weekly limit back.

### Side by Side

Turn on **Side by Side**.

- Each account gets its own Claude copy. All copies can be open at the same time.
- A click on an account brings its copy to the front, or starts it.
- A green dot shows which accounts have a copy open.
- Each account sees only the Code sessions that it owns.

When you turn this switch on or off, all Claude copies quit one time.

### Share Code sessions

Turn on **Share Code sessions**.

- All accounts in the same organization see the same Code sessions.
- You can start a session with one account and continue it with a different account.
- For a new account: sign in, then use **Share Code Sessions Now (Restarts Claude)** in the gear menu one time.

#### Share Code sessions in Side by Side (risky)

In Side by Side, this switch is off by default. You can turn it on. The app shows a warning first.

With this on, all open Claude copies write the same session files. This can go wrong:

- If the same session is open in two accounts, it can lose messages, split in two, or go back to
  an old state.
- A session that you archive or rename in one copy can come back or change in a different copy.
- A new session can stay hidden in the other copies until they restart.
- The app cannot know which account made a new session. It gives new sessions to the main account.

Rule to stay safe: work on one session in one account at a time.

The conversation text of each session is in `~/.claude/projects`. The app does not change those files.

### Near a limit: Off, Ask, or Always

This setting is in the panel, next to **Near a limit**. It works in restart mode only (Side by Side off), and it
needs **Share Code sessions**, because the next account must see the same sessions.

| Choice | What the app does |
| --- | --- |
| **Off** | Nothing. |
| **Ask** | Shows a question. You click **Switch Once**, **Always Switch**, or **Not Now**. This is the choice of a new installation. |
| **Always** | Switches without a question, when your sessions are ready. |

In each case, sessions with [the work log plugin](#the-work-log-plugin) save their work and pause near a limit.

**Pause at** sets the part of the 5-hour limit at which this starts. It is 95% if you change nothing. With a lower
number, your sessions have more time to save their work. The weekly limits always count from 98%.

The rules:

- The current account must be at your **Pause at** number or more of its 5-hour limit, or at 98% or more of a
  weekly limit (all models, or one model).
- If all these limits reset within 10 minutes, the app does not switch.
- A different account must be at 80% or less of its 5-hour limit, and at 93% or less of each weekly limit. If your
  **Pause at** number is less than 95%, the 80% become 15 points less than your number.
- If more than one account has room, the app divides what is left of the weekly limit (up to 98%) by the
  hours until it resets. The highest value wins, because that account has the most to lose for each hour.
  When values are almost equal, the account with the most 5-hour room wins.
- The app uses only live numbers that are less than 15 minutes old. So all accounts must be signed in for
  live usage. If claude.ai names a limit that the app cannot read, the app does not use that account.
  A new kind of limit, which the app does not know, counts only above 93%.
- The app waits 20 minutes between two questions or two switches.
- Claude must be open. The app does not start Claude for an auto-switch.
- If no account has room, your sessions stay paused. With **Always**, they continue after the reset.

> [!NOTE]
> Anthropic's terms do not say if automatic switching is allowed. Anthropic could restrict an account. Use only
> accounts that are yours, and choose **Off** or **Ask** if you are not sure.

### The work log plugin

[worklog-guard](plugin/worklog-guard/README.md) is a free plugin for Claude Code. It is in the app, and the source is
in this repository. In each Code session, it asks Claude to write down the goal, the state, the decisions, and the
next steps:

- **Near a usage limit.** The session saves its log and pauses, so that the limit does not cut off its work. It pauses at
  your **Pause at** number, or at 98% of a weekly limit.
- **Before an account switch.** See [Switch accounts](#switch-accounts-restart-mode).
- **Before Claude shortens a long conversation.** Claude gets the log back after that, so it forgets less.

After a switch, the session reads its log and continues. This saves tokens too, because Claude does not have to find
out everything again. The plugin asks, and does not force: tell Claude to work on, and it does.

| You want it for | What to do |
| --- | --- |
| Yourself, with all accounts on this Mac | The gear menu, then **Work Log Plugin…**, then **Install for Me**. |
| All members of an organization | The same window, then **For My Organization…**. You upload one file on claude.ai. You need the Owner role. |

**Updates of the plugin.** A new version of Clauds can bring a new version of the plugin.

- If you installed it for yourself, Clauds offers the update.
- If it comes from your organization, an Owner uploads the new file in the same way. Claude updates the plugin of an
  account only while you use that account. So the window can say that an account still has an older version.
- Sessions that are open use the new version after you quit Claude and open it again.

Without the plugin, the app can still switch, but it cannot ask your sessions to save. Then it never switches by
itself while a Code session is open. It asks you first.

### Usage numbers

The card of the current account shows all its limits. The list of the other accounts has one column for each limit:

| Label | Limit |
| --- | --- |
| **5 h** | The 5-hour limit |
| **Week** | The weekly limit for all models |
| **Fable**, for example | The weekly limit for one model |

- Orange means almost full: 80% or more. Red means full: 95% or more.
- For the 5-hour limit, your **Pause at** number is the start of red. Orange starts at 80%, or 15 points below
  your number if that is less.
- Under the name of an account you see **Ready**, **Almost full**, **Full**, or when it is back.
- Put the pointer on an account to see all its limits with their exact reset times.
- The numbers refresh every 2 minutes.
- If an account is not signed in for live usage, its card says so. Use **Sign In for Live Usage…** in the menu of that
  account.

### The menu bar icon

| Icon | Meaning |
| --- | --- |
| <img src="docs/images/menubar-25.png" width="48" alt="Cloud with the star at the top left"> | The star shows how much of your 5-hour limit is used. It starts at the bottom left and goes around with the clock. Here: 25%. |
| <img src="docs/images/menubar-75.png" width="48" alt="Cloud with the star at the bottom right"> | 75% of the 5-hour limit is used. |
| <img src="docs/images/menubar-reached.png" width="48" alt="Solid cloud with an exclamation mark"> | A limit is reached. |
| <img src="docs/images/menubar-resting.png" width="48" alt="Cloud without a reading"> | The usage is not known, or Side by Side is on. |

During a switch, the star goes around until Claude is open again.

### The account menu

Point at an account and click **…**, or right-click the account.

| Item | What it does |
| --- | --- |
| Load Usage Again | Reads the numbers again. Shown only after a failed read. |
| Sign In for Live Usage… | Opens the sign-in window. Shown only when the login is missing or a read failed. |
| Open Chats in Window | Opens claude.ai for this account in its own window. |
| New Chat in Window | Opens a new chat for this account. |
| Rename… / Set Email… | Changes the text on the card. The email is only a label. |
| Move Up / Move Down | Changes the order. |
| Remove… | Moves the account's Claude data to the Trash. Its sessions go to the shared pool first. |

### The gear menu

| Item | What it does |
| --- | --- |
| Share Code Sessions Now (Restarts Claude) | Links the session folders now. |
| Start at Login | Starts Clauds when you log in to the Mac. The app asks one time, at the first start. It does not turn this on without your yes. |
| Work Log Plugin… | Shows if the plugin is installed, and installs or updates it. |
| Check for Updates… | Looks for a new version now, and shows the result. |
| Check for Updates Automatically | On: the app looks one time each day. |
| Show Saved Accounts in Finder | Opens the folder with the saved account data. |
| Open Claude | Opens the Claude app. |
| About Clauds | Shows the version, the license, and the project link. |
| Quit Clauds | Quits the menu bar app. Claude stays open. |

## Privacy and security

- **Everything stays on your Mac.** There is no server, no account, no analytics, and no telemetry.
- **Few network uses.** The app contacts `claude.ai`, through the macOS web view, for the chat
  windows and the live usage numbers. And it contacts GitHub (`raw.githubusercontent.com` and
  `github.com`) to look for updates and to download them. The update check sends no data about
  you or your accounts. You can turn it off.
- **Claude's own program.** When Clauds starts, and when you click **Work Log Plugin…**, it can start the `claude`
  program of the Claude app to see if the work log plugin is there. If an offer has to wait, Clauds looks again when
  the panel closes. If you say yes to the offer, the same program installs the plugin from a folder on your Mac.
  Clauds tells the program not to send usage reports. The program is from Anthropic, and it can contact Anthropic.
- **Signed updates.** The app installs an update only if its signature is valid.
- **No secrets are read.** The app moves whole Claude data folders. It does not open, copy, or store
  passwords, tokens, or cookies, and it does not read the encrypted login store of the Claude app.
- **Private files.** All files and folders that the app makes can be opened only by your macOS user.
- **Nothing is deleted.** When two versions of a session file exist, the newer one wins and the
  older one is kept in a `_conflicts` folder.
- **No sandbox.** The app must rename folders in `~/Library/Application Support`, so it cannot run
  in the App Sandbox. Read the code before you run it.
- **Files for the plugin.** The app and the plugin talk through small files in `~/.claude/worklog-guard`. They hold
  session ids, states, times, your **Pause at** number, and the folder of the plugin. They hold no account names, no emails, and no text from a session. The work logs
  are in `~/.claude/worklogs`. They hold what Claude wrote about your work, and they stay on your Mac.

To report a security problem, read [SECURITY.md](SECURITY.md).

## Limits

- **Desktop app only.** The Claude Code CLI (`~/.claude` and the Keychain) is not switched.
- **Unofficial usage numbers.** The live usage numbers come from the same address that the claude.ai
  website uses. It is not a public interface. Anthropic can change it, and then the live numbers
  stop until the app is updated. The app then shows the older numbers that Claude saves on the Mac.
- **Claude reads sessions at start.** After a layout change, a Claude copy that is open shows the
  new session list only after its next start.
- **Conversation text is shared by design.** Claude keeps the text of Code sessions in
  `~/.claude/projects` for all accounts. Do not send messages to the same session from two open
  copies at the same time.
- **Artifacts are not shared.** A published artifact belongs to one account on Anthropic's servers.
- **Delete is for all.** With shared sessions, a session that you delete is gone for all accounts.
- **Claude updates can break things.** The app depends on how the Claude desktop app stores its
  data. A Claude update can change that.
- **Your Claude plan terms apply.** Use only accounts that are yours.

## Troubleshooting

**Claude did not quit.**
Close Claude yourself (Cmd+Q in each copy), then click the account again.

**A new account shows a blank window in Side by Side.**
Quit that copy and click the account again. If it stays blank, turn Side by Side off and on.

**The card shows old numbers, or "Sign in for live usage".**
Use **Sign In for Live Usage…** in the menu of that account. The window closes by itself after the login.

**The session list looks wrong after a mode change.**
Quit and open that Claude copy. Claude reads the session list only at start.

**The panel says that the app waits, and nothing happens.**
A session still works, or a background command in it still runs. Open the session to see it. **Switch Now** in the
panel does not wait. If work is not saved, it asks you first.

**A session shows a message that I did not write.**
It starts with "worklog-guard plugin". The plugin asks the session to save its work log before a switch, or to continue
after it. The message approves nothing: what needed your yes before still needs it.

**A session does not continue after a switch.**
Open the session and write "continue". Its work log is saved, and Claude reads it.

**"Start at Login" does not stay on.**
Open System Settings > General > Login Items, and permit Clauds. The switch works only
for the copy in `/Applications`.

**I want to see what the app saved.**
Use **Show Saved Accounts in Finder** in the gear menu, or open `~/Library/Application Support/Clauds`.

**Something went wrong with session files.**
Stop. Do not delete anything. Older versions are in
`~/Library/Application Support/Clauds/SharedSessions/_conflicts`. Then open an issue, without
private data.

## Uninstall

Do these steps in this order. They put the session files back in the Claude folders before the app
goes away.

1. Turn off **Side by Side**.
2. Turn off **Share Code sessions**. Each account gets its own session files back.
3. Click the account that you want to keep in the Claude app. It becomes the current account.
4. Turn off **Start at Login** in the gear menu.
5. Quit Clauds and move `/Applications/Clauds.app` to the Trash.
6. If you installed the plugin with Clauds and do not want it any more, write `/plugin uninstall worklog-guard@clauds` in
   Claude Code. Your work logs stay in `~/.claude/worklogs`. If you keep the plugin, also keep the folder
   `~/Library/Application Support/Clauds/plugin`: Claude Code reads the plugin there.

The folder `~/Library/Application Support/Clauds` still holds the saved data of your
other accounts, and sessions that no account owns. Make a backup of it before you delete it:

```bash
tar -czf ~/Clauds-backup.tgz -C ~/Library/"Application Support" Clauds
```

## How it works

In short: Claude keeps its login in `~/Library/Application Support/Claude`. Clauds keeps
one such folder for each account, and renames them (restart mode) or starts Claude with a different
data folder (Side by Side).

The full description, with the session layouts, the owner record, and the data safety rules, is in
[docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md).

## Development

```bash
./build.sh                 # build/Clauds.app
./build.sh --install       # also copy it to /Applications
./build.sh --universal     # build for Apple silicon and Intel
./build.sh --dmg           # universal build, and build/Clauds-<version>.dmg
swift build -c release     # compile only
```

- The version number is in [`VERSION`](VERSION).
- The app draws its own icon. The build also makes a layered icon from
  [`Resources/AppIcon.icon`](Resources/AppIcon.icon), so that macOS 26 and later show the icon with its own
  background. This step needs Xcode 26 or later. Without it, the app uses the plain icon.
- To make the README pictures again:
  `.build/release/Clauds --render-demo docs/images`. To make the film again:
  [`docs/film.sh`](docs/film.sh).
- The plugin is in [`plugin/worklog-guard`](plugin/worklog-guard). `build.sh` puts it into the app. The rules between the
  app and the plugin are in [docs/SAFE-SWITCH.md](docs/SAFE-SWITCH.md).
- The command line hooks for tests are in [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md#command-line-hooks).

Make a backup before you test changes to the switch or the session code:

```bash
tar -czf ~/claude-backup.tgz -C ~/Library/"Application Support" Claude Clauds
```

## Contributing

Bug reports, ideas, and pull requests are welcome.

- [CONTRIBUTING.md](CONTRIBUTING.md): how to build, test safely, and send a pull request
- [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md): how we behave
- [SECURITY.md](SECURITY.md): how to report a security problem in private
- [SUPPORT.md](SUPPORT.md): where to ask for help
- [CHANGELOG.md](CHANGELOG.md): what changed in each version
- [docs/RELEASING.md](docs/RELEASING.md): how a release and its signed update are made

## Other systems

Clauds is for macOS only. Other people port it to other systems:

- **Linux (KDE Plasma):** [Clauds for KDE Plasma](https://github.com/MultiClauds/clauds-kde), a
  system tray app.

A port is a different project with a different maintainer. It is not tested here. Send questions and
bug reports for a port to its own repository.

## Third-party software

- [Sparkle](https://sparkle-project.org) does the self-update. It has the MIT License. Its license
  text is in the app, in `Contents/Resources/Sparkle-LICENSE.txt`.

## License

[MIT](LICENSE) © 2026 [Razvan Tanase](https://github.com/codeFi)

Clauds is not affiliated with Anthropic. "Claude" and "Anthropic" are trademarks of
Anthropic, PBC. You use this software at your own risk.
