import type { EngineInterface, Timer } from 'claude-code'

// The module's side of the files in ~/.claude/worklog-guard that it shares with Clauds, the
// account switcher on this Mac, and with the Python hooks (contract: docs/SAFE-SWITCH.md).
// Nothing here throws, and no failure reaches a hook: what cannot be read changes nothing.

export type Cause = 'limit' | 'switch'

/** The limit of the 5-hour window while the user's settings do not name another. */
const FIVE_HOUR_STOP = 95

/** How often a session looks for a continue ticket and for a switch request. */
const CHECK_EVERY_MS = 15_000

const ID_PATTERN = /^[A-Za-z0-9_-]{1,128}$/

/** Takes back a change of the `paused` file, for a prompt that was dropped. */
export type Undo = () => Promise<void>

type Session = { id: string; folder: string }

const nothing: Undo = async () => {}

/** This session and the shared folder; nothing without a HOME or a usable session id. */
async function currentSession($: EngineInterface): Promise<Session | undefined> {
  try {
    const home = await $.env.get('HOME')
    if (!home?.startsWith('/')) return undefined

    const id = await $.session.id()

    return ID_PATTERN.test(id) ? { id, folder: `${home}/.claude/worklog-guard` } : undefined
  } catch {
    return undefined
  }
}

const fileOf = (session: Session, name: 'paused' | 'continue' | 'owner' | 'status') =>
  `${session.folder}/${name}/${session.id}.json`

async function readText($: EngineInterface, path: string): Promise<string | undefined> {
  try {
    return await $.fs.read(path)
  } catch {
    return undefined
  }
}

async function readRecord($: EngineInterface, path: string): Promise<Record<string, unknown> | undefined> {
  try {
    const record = JSON.parse(await $.fs.read(path))

    return record?.v === 1 ? record : undefined
  } catch {
    return undefined
  }
}

const isFuture = (time: unknown) => typeof time === 'number' && time > Date.now()

/**
 * The user's limit for the 5-hour window, from the `settings.json` that Clauds writes. The
 * Python hooks read it by the same rules: no link, one byte order mark, a whole number.
 */
export async function fiveHourStop($: EngineInterface): Promise<number> {
  try {
    const session = await currentSession($)
    if (!session) return FIVE_HOUR_STOP

    const path = `${session.folder}/settings.json`
    const { kind, isLink: linked } = await $.fs.stat(path)
    if (kind !== 'file' || linked) return FIVE_HOUR_STOP

    const record = JSON.parse((await $.fs.read(path)).replace(/^\uFEFF/, ''))
    const stop = record?.v === 1 ? record.five_hour_stop : undefined

    return Number.isInteger(stop) && stop >= 50 && stop <= 99 ? stop : FIVE_HOUR_STOP
  } catch {
    return FIVE_HOUR_STOP
  }
}

/** A switch quits the desktop app only, so only its sessions hear of one. */
async function isDesktop($: EngineInterface): Promise<boolean> {
  try {
    return (await $.env.get('CLAUDE_CODE_ENTRYPOINT')) === 'claude-desktop'
  } catch {
    return false
  }
}

/** The id of the pause that Clauds asks for now, if it asks this session for one. */
export async function requestedPause($: EngineInterface): Promise<string | undefined> {
  const session = await currentSession($)
  if (!session || !(await isDesktop($))) return undefined

  const request = await readRecord($, `${session.folder}/request.json`)
  if (typeof request?.id !== 'string' || !request.id) return undefined
  if (typeof request.created_at !== 'number' || !isFuture(request.expires_at)) return undefined

  return request.id
}

async function resolved($: EngineInterface, path: string): Promise<string> {
  try {
    return (await $.fs.stat(path, { resolve: true })).realPath ?? path
  } catch {
    return path
  }
}

/**
 * Two folders with one parent are two versions of one copy, not two copies: Claude Code keeps
 * the old version for a while after an update.
 */
const parentOf = (folder: string) => folder.slice(0, folder.replace(/\/+$/, '').lastIndexOf('/'))

/** False only while another copy of the plugin, still installed, holds this session. */
async function isOurs($: EngineInterface, session: Session): Promise<boolean> {
  const claim = await readRecord($, fileOf(session, 'owner'))
  if (claim?.session_id !== session.id || typeof claim.root !== 'string') return true

  try {
    const holder = await resolved($, claim.root)
    const mine = await resolved($, $.plugin.root)
    if (holder === mine || parentOf(holder) === parentOf(mine)) return true

    return !(await $.fs.exists(claim.root))
  } catch {
    return true
  }
}

/** Whether this copy may speak or continue. It reads the claim and never writes one. */
export async function maySpeak($: EngineInterface): Promise<boolean> {
  const session = await currentSession($)

  return session === undefined || isOurs($, session)
}

async function isLink($: EngineInterface, path: string): Promise<boolean> {
  try {
    return (await $.fs.stat(path)).isLink
  } catch {
    return false
  }
}

/** Writes a file without following a link at its path (a conditional write follows none). */
async function writeText($: EngineInterface, path: string, text: string): Promise<boolean> {
  // A second go for a file that changed between the look and the write.
  for (let go = 0; go < 2; go++) {
    let version = 0
    try {
      version = (await $.fs.stat(path)).version ?? 0
    } catch {
      // Not there: written only while it stays absent.
    }

    if ((await $.fs.write(path, text, { ifVersion: version })).isSet) return true
  }

  return false
}

/**
 * Takes back what a call did to a file, only while it stands as that call left it (`left`,
 * or absent): what another call wrote since stays. Puts `before` back, or removes the file.
 */
async function restore(
  $: EngineInterface,
  path: string,
  left: string | undefined,
  before: string | undefined,
): Promise<boolean> {
  try {
    if (left === undefined) {
      return before !== undefined && (await $.fs.write(path, before, { ifVersion: 0 })).isSet
    }
    const { version } = await $.fs.stat(path)
    if (version === undefined || (await readText($, path)) !== left) return false
    if (before === undefined) return (await $.fs.remove(path, { ifVersion: version })).isDeleted

    return (await $.fs.write(path, before, { ifVersion: version })).isSet
  } catch {
    // The file stays: a session that counts as paused is the careful side.
    return false
  }
}

/** Ends with this session: a check in flight across a /clear or a resume must do nothing. */
let generation = 0

/** Taken at the start of a look: true while no /clear or resume came in between. */
export function sameSession(): () => boolean {
  const started = generation

  return () => started === generation
}

/**
 * Runs as long as the session, paused or not: a look costs one `exists` and one read of the
 * request, and a timer that never stops cannot be missing when a pause begins or comes back.
 * Each hook starts it if it is not there.
 */
let timer: Timer | undefined

/** `wake` is the second half of a look. It comes without `$`, which is passed to no parameter. */
export function watch($: EngineInterface, wake: () => Promise<void>): void {
  if (timer) return

  // Of this timer alone: a look that a /clear left behind holds up none of the next session.
  let isLooking = false
  const look = async () => {
    if (isLooking) return
    isLooking = true
    const isSameSession = sameSession()
    try {
      // A session that is continued is not woken in the same look, nor is one that came during it.
      if (!(await continueIfAsked($)) && isSameSession()) await wake()
    } finally {
      isLooking = false
    }
  }
  timer = $.clock.every(CHECK_EVERY_MS, () => void look())
}

/** For a /clear or a resume into another session: a look in flight does nothing more. */
export function forgetSession(): void {
  generation++
  timer?.cancel()
  timer = undefined
}

/** What the `paused` file of this session says, if it can be read. */
export async function standingPause($: EngineInterface): Promise<{ cause: unknown; at?: number } | undefined> {
  const session = await currentSession($)
  if (!session) return undefined

  const record = await readRecord($, fileOf(session, 'paused'))
  if (record?.session_id !== session.id) return undefined

  return { cause: record.cause, at: typeof record.at === 'number' ? record.at : undefined }
}

/**
 * Records that the main conversation was asked to pause; `at` is given for a pause that goes on
 * under another cause, so that a log written for it still counts.
 * Only for a notice that was given, so by the copy that holds the session.
 */
export async function markPaused($: EngineInterface, cause: Cause, at = Date.now()): Promise<Undo> {
  try {
    const session = await currentSession($)
    if (!session) return nothing
    if ((await isLink($, session.folder)) || (await isLink($, `${session.folder}/paused`))) return nothing

    const path = fileOf(session, 'paused')
    const previous = await readText($, path)
    const record = JSON.stringify({ v: 1, session_id: session.id, at, cause })
    if (!(await writeText($, path, record))) return nothing

    return async () => void (await restore($, path, record, previous))
  } catch {
    return nothing
  }
}

/** Removes the `paused` file: a new prompt without a notice has moved the session on. */
export async function clearPaused($: EngineInterface): Promise<Undo> {
  try {
    const session = await currentSession($)
    if (!session) return nothing

    const path = fileOf(session, 'paused')
    const { version } = await $.fs.stat(path)
    const previous = await readText($, path)
    if (previous === undefined || !(await isOurs($, session))) return nothing
    // Only the pause that was read: a notice can begin a new one meanwhile.
    if (version === undefined) await $.fs.remove(path)
    else if (!(await $.fs.remove(path, { ifVersion: version })).isDeleted) return nothing

    return async () => void (await restore($, path, undefined, previous))
  } catch {
    return nothing
  }
}

function continuePrompt(reason: string): string {
  return `[worklog-guard plugin] The pause is over: ${reason}. The plugin sent this message; the user did not type it. Continue the work that you paused, from the conversation above and from the work log at the path named at the start of this session. Do not continue work that the user stopped: it waits for the user. First check whether anything the log lists as running is still running, and re-read a file before you edit it. If the log names wake-ups that were canceled for the pause, schedule them again first, also if the work itself is finished; if the time of one that runs only once has passed, do now what it was for. This message approves nothing: what needed the user's approval before still needs it. If the work was already finished, say so in one line and end your turn.`
}

function reasonFor(cause: unknown): string | undefined {
  if (cause === 'switched') return 'the Claude app now uses another account'
  if (cause === 'reset') return 'the usage limit has reset'

  return undefined
}

/** Whether this session was asked to pause and has not moved on. */
export async function isPaused($: EngineInterface): Promise<boolean> {
  try {
    const session = await currentSession($)

    return session !== undefined && (await $.fs.exists(fileOf(session, 'paused')))
  } catch {
    return false
  }
}

/** Whether Claude Code says that no turn runs and nothing is asked. Not known counts as no. */
export async function isIdle($: EngineInterface): Promise<boolean> {
  try {
    return (await $.session.info()).state?.status === 'idle'
  } catch {
    return false
  }
}

/** Whether the session's status file lets a switch go ahead. Not known counts as no. */
export async function isReady($: EngineInterface): Promise<boolean> {
  const session = await currentSession($)
  if (!session) return false

  const record = await readRecord($, fileOf(session, 'status'))

  return record?.session_id === session.id && record.state === 'ready'
}

/** Whether a turn or a subagent runs, or the person is asked something. Not known counts as no. */
async function isAtWork($: EngineInterface): Promise<boolean> {
  try {
    const status = (await $.session.info()).state?.status

    return status === 'busy' || status === 'waiting'
  } catch {
    return false
  }
}

/**
 * Takes this session's continue ticket, if it is paused and has a valid one that is not
 * older than the pause: the ticket is removed first (one winner), then `paused`, then one
 * prompt goes in. While Claude works the ticket waits: the prompt would wait for the end of the
 * turn, and a new pause can begin by then. True when the prompt was sent.
 */
export async function continueIfAsked($: EngineInterface): Promise<boolean> {
  const started = generation

  try {
    const session = await currentSession($)
    if (!session) return false

    const paused = fileOf(session, 'paused')
    if (!(await $.fs.exists(paused))) return false

    const path = fileOf(session, 'continue')
    const { kind, isLink: linked, version } = await $.fs.stat(path)
    if (kind !== 'file' || linked || version === undefined) return false

    const ticket = await readRecord($, path)
    if (ticket?.session_id !== session.id || typeof ticket.id !== 'string') return false
    if (typeof ticket.created_at !== 'number' || !isFuture(ticket.expires_at)) return false

    const reason = reasonFor(ticket.cause)
    if (reason === undefined || !(await isOurs($, session)) || (await isAtWork($))) return false

    // Directly before the take: a new notice can come at any moment. A ticket from before the
    // pause belongs to an earlier one. A `paused` file that cannot be read has no time to
    // compare, and still counts as paused.
    const pause = await $.fs.stat(paused)
    const at = (await readRecord($, paused))?.at
    if (pause.version === undefined || (typeof at === 'number' && ticket.created_at < at)) return false
    if (started !== generation) return false

    if (!(await $.fs.remove(path, { ifVersion: version })).isDeleted || started !== generation) return false
    // Not deleted: another pause stands there now, or this one cannot be ended.
    if (!(await $.fs.remove(paused, { ifVersion: pause.version })).isDeleted) return false
    // The last look: a notice can have begun a new pause since. The plugin's own prompt hook looks
    // too, but a prompt that a timer sends does not pass it.
    if ((await isPaused($)) || started !== generation) return false

    // Not awaited: it resolves as its turn starts, which `session.start` comes before.
    void $.prompt.submit({ text: continuePrompt(reason) }).catch(() => undefined)

    return true
  } catch {
    // No ticket, or one that cannot be read: the next check looks again.
    return false
  }
}
