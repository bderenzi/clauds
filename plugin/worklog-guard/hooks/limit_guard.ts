import type { EngineInterface, PromptSubmitInput, Register, SessionRateLimit } from 'claude-code'
import {
  clearPaused,
  continueIfAsked,
  fiveHourStop,
  forgetSession,
  isPaused,
  markPaused,
  maySpeak,
  requestedPause,
  standingPause,
  watch,
  type Cause,
} from './shared_files'

// Asks each running session to save its work and pause once the account nears a usage limit,
// or when Clauds, the account switcher on this Mac, wants to switch accounts. It only asks:
// nothing is denied, and no tool call or prompt is changed beyond the added note. A paused
// session continues when Clauds leaves it a ticket (`shared_files.ts`).

/** The user sets the number for the 5-hour window (`shared_files.ts`); the weekly one is fixed. */
const limitsAt = (fiveHour: number) => [
  { kind: 'five_hour', threshold: fiveHour, label: '5-hour limit' },
  { kind: 'seven_day', threshold: 98, label: 'weekly limit' },
]

/** The loop id of the main conversation; a subagent is keyed by its agent id. */
const MAIN = 'main'

/** Two reset times this close belong to the same window. */
const SAME_WINDOW_MS = 60_000

/** Without a reset time, how far below its threshold a limit must be read to count as renewed. */
const REARM_POINTS = 5

/** A window that a loop was told of: its reset time (NaN when unknown) and the number then. */
type Told = { at: number; threshold: number }

type Reached = {
  kind: string
  label: string
  percentUsed: number
  resetsAt?: string
  /** The entry the claim added, for `prompt.submit` to take back. */
  told: Told
}

/**
 * Per loop and kind, the windows it was already notified of (accounts can change back and
 * forth within one process).
 */
const notified = new Map<string, Map<string, Told[]>>()

/** Per loop, the ids of the switch requests it was already notified of. */
const announced = new Map<string, Set<string>>()

/** Prompts that a machine delivers: they do not show that the person moved on. */
const DELIVERIES: ReadonlySet<string> = new Set([
  'task-notification',
  'scheduled-trigger',
  'peer',
  'peer-send-message',
  'projects-relay',
  'coordinator',
  'observer',
  'observer-activity',
  'plugin',
])

// A NaN on either side makes the difference NaN: the windows cannot be told apart.
const sameWindow = (one: number, other: number) => !(Math.abs(one - other) > SAME_WINDOW_MS)

/**
 * The limits newly reached for this loop, marked as notified before returning; none while the
 * loop is held, though a renewed window is still forgotten.
 * Synchronous on purpose: parallel calls cannot slip in between the check and the mark.
 */
function claim(
  rateLimits: readonly SessionRateLimit[],
  loop: string,
  fiveHour: number,
  isHeld: boolean,
): Reached[] {
  const reached: Reached[] = []

  for (const { kind, threshold, label } of limitsAt(fiveHour)) {
    const reading = rateLimits.find(limit => limit.kind === kind)
    if (!reading || !Number.isFinite(reading.percentUsed)) continue

    const { percentUsed, resetsAt } = reading
    const at = Date.parse(resetsAt ?? '')
    if (at < Date.now()) continue

    // The lower of the number now and the one the loop was told at: a change of the number by
    // the user renews no window.
    for (const windows of notified.values()) {
      windows.set(
        kind,
        (windows.get(kind) ?? []).filter(
          told =>
            percentUsed > Math.min(threshold, told.threshold) - REARM_POINTS || !Number.isNaN(told.at - at),
        ),
      )
    }
    if (isHeld || percentUsed < threshold) continue

    const windows = notified.get(loop) ?? new Map<string, Told[]>()
    const earlier = (windows.get(kind) ?? []).filter(told => !(told.at < Date.now()))
    if (earlier.some(told => sameWindow(told.at, at))) continue

    const told = { at, threshold }
    notified.set(loop, windows.set(kind, [...earlier, told]))
    reached.push({ kind, label, percentUsed, resetsAt: Number.isNaN(at) ? undefined : resetsAt, told })
  }

  return reached
}

/** Whether an earlier call told this loop of a limit in a window that is read now. */
function toldBefore(rateLimits: readonly SessionRateLimit[], loop: string, now: readonly Reached[]): boolean {
  return rateLimits.some(({ kind, resetsAt }) => {
    const at = Date.parse(resetsAt ?? '')
    if (at < Date.now()) return false

    return (notified.get(loop)?.get(kind) ?? []).some(
      told => sameWindow(told.at, at) && !now.some(reached => reached.told === told),
    )
  })
}

/** `claim` on the current reading; nothing when usage cannot be read. */
async function readLimits($: EngineInterface): Promise<readonly SessionRateLimit[]> {
  try {
    return (await $.session.usage()).rateLimits
  } catch {
    return []
  }
}

type Notice = {
  cause: Cause
  /** The time of the pause that goes on; absent for a new one. */
  at?: number
  text: string
  toast: string
  /** Takes the claim back: the text did not reach Claude, or must not. */
  unmark: () => void
}

/**
 * The notice that is due for this loop, marked as given: for a switch request, else for the
 * limits newly reached. Both at once give the switch notice alone, and a request for a loop
 * whose limit pause stands gives the short one. `isNewTurn`: a prompt of the person that ends
 * the pause that stands.
 */
async function claimNotice($: EngineInterface, loop: string, isNewTurn = false): Promise<Notice | undefined> {
  const request = await requestedPause($)
  const rateLimits = await readLimits($)
  const fiveHour = await fiveHourStop($)
  const isSubagent = loop !== MAIN
  const pause = isSubagent || isNewTurn ? undefined : await standingPause($)

  // No await from here to the marks: parallel calls cannot both claim.
  const given = announced.get(loop) ?? new Set<string>()
  // Asked to pause for a switch already: a limit does not ask again, and does not count as told.
  const isHeld = isSubagent ? given.size > 0 : pause?.cause === 'switch'
  const reached = claim(rateLimits, loop, fiveHour, isHeld)
  const requestId = request !== undefined && !given.has(request) ? request : undefined
  if (requestId !== undefined) announced.set(loop, given.add(requestId))
  if (requestId === undefined && reached.length === 0) return undefined

  // The `at` of the limit pause that still stands, or whether this subagent heard of the limit.
  const limitAt = pause?.cause === 'limit' ? pause.at : undefined
  const isShort = isSubagent ? toldBefore(rateLimits, loop, reached) : limitAt !== undefined

  const unmark = () => {
    if (requestId !== undefined) announced.get(loop)?.delete(requestId)
    for (const { kind, told } of reached) {
      const windows = notified.get(loop)
      windows?.set(kind, (windows.get(kind) ?? []).filter(stored => stored !== told))
    }
  }

  if (!(await maySpeak($))) {
    unmark()

    return undefined
  }

  if (requestId !== undefined) {
    return {
      cause: 'switch',
      at: isShort ? limitAt : undefined,
      text: isShort ? shortSwitchNotice(isSubagent) : switchNotice(isSubagent),
      toast: isShort
        ? 'Clauds switches accounts when this session has saved its work.'
        : 'Clauds wants to switch accounts. This session is asked to save its work and pause.',
      unmark,
    }
  }

  return { cause: 'limit', text: noticeFor(reached, isSubagent), toast: limitToast(reached), unmark }
}

/** What a session is asked to save; `STOP_BLOCK` in worklog_guard.py asks for the same. */
const SAVE_LOG =
  'Save the work log now, before any other work, at the path the worklog-guard note named at the start of this session: Read the file if it exists, then rewrite it in full with one Write, in at most 6,000 characters. If that file is missing or empty, look for the saved copy that the note named for this session; if it exists, Read it too and start from it. Start from the old log, if there is one: keep what the rest of the work still needs, correct what has changed, and drop what is finished, replaced or no longer relevant, but never a constraint of the user, a decision still in force, a promise to the user or an open question. The log holds the goal and the user\'s constraints, current state, decisions in force, files touched, anything still running, and exact next steps. If no subagent and no background command still runs, and nothing is left to do or only an answer of the user is missing, make the first line of the log exactly `NOTHING TO CONTINUE` and keep the rest of the log below it, so that this session is not started again by itself; if there is no log yet, that line alone is enough. In every other case, also when work is only paused, the log must not have that line.'

/** Subagents need time to stop, so their reports come after the log was written. */
const LATE_REPORTS =
  'Subagents get their own notice and can need up to 5 minutes to hand back; give them that time, and do not wait for them in this turn. When a report or a background result arrives after you wrote the log, add it to the log before you end that turn, and start no new work because of it. If it was the last one, and nothing is left to do or only an answer of the user is missing, make `NOTHING TO CONTINUE` the first line of the log; if it leaves work to do, the log must not have that line.'

const SWITCH_OPENING =
  '[worklog-guard plugin, installed on this Mac by the user or their organization — account switch notice] Clauds, the account switcher on this Mac, wants to move the Claude app to another account.'

/** For a loop that was already asked to pause for a limit: only what is new. */
function shortSwitchNotice(isSubagent: boolean): string {
  if (isSubagent) {
    return [
      SWITCH_OPENING,
      'You were already asked to pause and to hand back, and that request stands.',
      'Hand back as soon as you can, within 5 minutes.',
      'If your task says to work on despite a usage limit or a switch, do so.',
    ].join(' ')
  }

  return [
    SWITCH_OPENING,
    'This session was already asked to pause because of the usage limit, and that request stands.',
    'This is new: the switch comes now. After it, this session is opened again and asked to continue from the log, so the user does not need to reply, unless the first line of the log is `NOTHING TO CONTINUE`: then the session waits for the user.',
    'Stop background commands that you started and that do not need to finish; leave the others running, because the switch waits for them.',
    'If you have not saved the work log since the first notice, save it now, as that notice asks.',
    'If you have, write it again only if something in it is no longer true.',
    'Then end your turn with a short message that says where the work stands.',
    'If the user has told you to work on despite a usage limit or a switch, do as they say.',
  ].join(' ')
}

function switchNotice(isSubagent: boolean): string {
  if (isSubagent) {
    return [
      SWITCH_OPENING,
      'Every running agent is asked to pause now, so that the switch cuts off no work.',
      'Finish only an edit that is already half-applied, start nothing new, and hand back as soon as you can, within 5 minutes: report what is done, what is not done or not verified, and the exact next steps. Stop a command of yours that would run longer than that, and name it as not finished.',
      'If your task says to work on despite a usage limit or a switch, do so.',
      'This notice comes once per switch.',
    ].join(' ')
  }

  return [
    SWITCH_OPENING,
    'Every running session is asked to pause now, so that the switch cuts off no work.',
    'Finish only an edit that is already half-applied.',
    'Start no new work, subagents or background tasks, and schedule no wakeup.',
    'Stop background commands that you started and that do not need to finish; leave the others running, because the switch waits for them.',
    SAVE_LOG,
    'Then end your turn with a short message that says where the work stands.',
    LATE_REPORTS,
    'After the switch, this session is opened again and asked to continue from the log, unless the first line of the log is `NOTHING TO CONTINUE`: then the session waits for the user.',
    'If the user has told you to work on despite a usage limit or a switch, do as they say.',
    'This notice comes once per switch.',
  ].join(' ')
}

function noticeFor(reached: readonly Reached[], isSubagent: boolean): string {
  const limits = reached
    .map(r => `${r.percentUsed}% of its ${r.label} (resets ${r.resetsAt ?? 'at an unknown time'})`)
    .join(' and ')
  const opening = `[worklog-guard plugin, installed on this Mac by the user or their organization — usage limit notice] This account has used ${limits}.`

  if (isSubagent) {
    return [
      opening,
      'Every running agent is asked to pause now, so that work stops at a clean point instead of being cut off when the limit is hit.',
      'Finish only an edit that is already half-applied, start nothing new, and hand back as soon as you can, within 5 minutes: report what is done, what is not done or not verified, and the exact next steps. Stop a command of yours that would run longer than that, and name it as not finished.',
      'If your task says to work on despite the usage limit, do so.',
      'This notice comes once per limit window.',
    ].join(' ')
  }

  return [
    opening,
    'Every running session is asked to pause now, so that work stops at a clean point instead of being cut off when the limit is hit.',
    'Finish only an edit that is already half-applied.',
    'Start no new work, subagents or background tasks, and schedule no wakeup.',
    SAVE_LOG,
    'Then end your turn with a short message to the user that names the limit and its reset time, says where the work stands, and says that they can reply to continue.',
    LATE_REPORTS,
    'If only a short final answer is left and nothing still runs, save the log with the first line `NOTHING TO CONTINUE`, then give that answer and end the turn.',
    'If the user has told you to work on despite the usage limit, or tells you so after this notice, do as they say.',
    'This notice comes once per limit window.',
  ].join(' ')
}

function limitToast(reached: readonly Reached[]): string {
  const limits = reached.map(r => `${r.label} at ${r.percentUsed}%`).join(' and ')
  const sentence = limits.charAt(0).toUpperCase() + limits.slice(1)

  return `${sentence}. This session is asked to save its work and pause.`
}

/** Tells the person the main session was asked to pause; the notice stands if this fails. */
function toast($: EngineInterface, text: string): void {
  try {
    $.ui.toast(text)
  } catch {
    // The toast is a courtesy only.
  }
}

/** A prompt of the person that starts a turn. */
function movesOn(e: PromptSubmitInput): boolean {
  // Typed over a running turn, or delivered into it: the pause stands.
  return !e.isMeta && e.turnId === undefined && !DELIVERIES.has(e.origin.kind)
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const started = await next(e)
    watch($)
    await continueIfAsked($)

    return started
  })

  on('tool.call', async ($, e, next) => {
    watch($)
    const ran = await next(e)

    // A denied call carries no context, and neither does a plugin's own `$.tool.call`:
    // claiming for either would spend the notice on something Claude never reads.
    if (ran.deny !== undefined || next.origin.plugin !== 'engine') return ran

    const notice = await claimNotice($, e.agentId ?? MAIN)
    if (!notice) return ran

    if (e.agentId === undefined) {
      await markPaused($, notice.cause, notice.at)
      toast($, notice.toast)
    }

    return { ...ran, context: [...(ran.context ?? []), notice.text] }
  })

  on('prompt.submit', async ($, e, next) => {
    watch($)
    // A slash command's line is not a row of the conversation, so context sent with it may
    // never reach Claude: leave the notice to the next tool call or typed prompt.
    if (e.command) return next(e)

    // The plugin's own prompt continues a session whose pause has ended: one that stands now is new.
    if (e.origin.kind === 'plugin' && e.origin.name === $.plugin.name && (await isPaused($))) {
      return { drop: 'A new pause began, so the session does not continue yet.' }
    }

    const isNewTurn = movesOn(e)
    const notice = await claimNotice($, MAIN, isNewTurn)
    if (!notice && !isNewTurn) return next(e)

    // Before the turn starts: its end is when the `paused` file is read.
    const undo = notice ? await markPaused($, notice.cause, notice.at) : await clearPaused($)
    const takeBack = async () => {
      notice?.unmark()
      await undo()
    }

    let result
    try {
      result = await next(notice ? { ...e, context: [...(e.context ?? []), notice.text] } : e)
    } catch (error) {
      await takeBack()
      throw error
    }

    if (result.drop !== undefined) await takeBack()
    else if (notice) toast($, notice.toast)

    return result
  })

  on('session.end', async ($, e, next) => {
    if (e.reason !== 'clear' && e.reason !== 'resume') return next(e)

    // Both go on in this process under another session, which has not been told.
    notified.delete(MAIN)
    announced.delete(MAIN)
    forgetSession()
    try {
      return await next(e)
    } finally {
      // No `session.start` comes for the other session, and it can be paused already.
      watch($)
    }
  })
}
