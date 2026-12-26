import type { On, SessionRateLimit } from 'claude-code'
import { describe, expect, mock, test, type Engine } from 'claude-code/testing'

const LATER = '2099-01-01T00:00:00.000Z'
const FOREVER = 4_000_000_000_000
/** Later than every pause here, also one that the plugin writes with the real time. */
const AFTER_THE_PAUSE = FOREVER - 1
const HOME = '/home/me'
const DIR = `${HOME}/.claude/worklog-guard`

const REQUEST = `${DIR}/request.json`
const SETTINGS = `${DIR}/settings.json`
const paused = (id = 's1') => `${DIR}/paused/${id}.json`
const ticket = (id = 's1') => `${DIR}/continue/${id}.json`
const owner = (id = 's1') => `${DIR}/owner/${id}.json`

const request = (id = 'r1', fields: object = {}) =>
  JSON.stringify({ v: 1, id, created_at: 1, expires_at: FOREVER, ...fields })

const ticketText = (cause = 'switched', fields: object = {}) =>
  JSON.stringify({ v: 1, session_id: 's1', id: 't1', created_at: AFTER_THE_PAUSE, expires_at: FOREVER, cause, ...fields })

const pausedText = (at = 5) => JSON.stringify({ v: 1, session_id: 's1', at, cause: 'switch' })

const fiveHour = (percentUsed: number, resetsAt = LATER) => ({ kind: 'five_hour', percentUsed, resetsAt })
const weekly = (percentUsed: number) => ({ kind: 'seven_day', percentUsed, resetsAt: LATER })
/** A reading whose window cannot be told apart from another. */
const unknownWindow = (percentUsed: number) => fiveHour(percentUsed, 'soon')

const settings = (stop: unknown, fields: object = {}) => JSON.stringify({ v: 1, five_hour_stop: stop, ...fields })
const limitPause = (at: unknown = 5, fields: object = {}) =>
  JSON.stringify({ v: 1, session_id: 's1', at, cause: 'limit', ...fields })

const PREFIX = '[worklog-guard plugin, installed on this Mac by the user or their organization — '
const SWITCH_MARK = `${PREFIX}account switch notice]`
const LIMIT_MARK = `${PREFIX}usage limit notice]`

const MAIN_SWITCH = `${SWITCH_MARK} Clauds, the account switcher on this Mac, wants to move the Claude app to another account. Every running session is asked to pause now, so that the switch cuts off no work. Finish only an edit that is already half-applied. Start no new work, subagents or background tasks, and schedule no wakeup. Stop background commands that you started and that do not need to finish; leave the others running, because the switch waits for them. Cancel each wake-up that is already scheduled in this session, because the switch waits for it too. Name it in the log with its time and its prompt, and do not use the line \`NOTHING TO CONTINUE\` then. Schedule it again when the pause is over: after the switch, or when the user replies and no new request to pause comes with that reply. Save the work log now, before any other work, at the path the worklog-guard note named at the start of this session: Read the file if it exists, then rewrite it in full with one Write, in at most 6,000 characters. If that file is missing or empty, look for the saved copy that the note named for this session; if it exists, Read it too and start from it. Start from the old log, if there is one: keep what the rest of the work still needs, correct what has changed, and drop what is finished, replaced or no longer relevant, but never a constraint of the user, a decision still in force, a promise to the user or an open question. The log holds the goal and the user's constraints, current state, decisions in force, files touched, anything still running, each wake-up that must be scheduled again, and exact next steps. If no subagent and no background command still runs, no wake-up is scheduled or must be scheduled again, and nothing is left to do or only an answer of the user is missing, make the first line of the log exactly \`NOTHING TO CONTINUE\` and keep the rest of the log below it, so that this session is not started again by itself; if there is no log yet, that line alone is enough. In every other case, also when work is only paused, the log must not have that line. Then end your turn with a short message that says where the work stands. Subagents get their own notice and can need up to 5 minutes to hand back; give them that time, and do not wait for them in this turn. When a report or a background result arrives after you wrote the log, add it to the log before you end that turn, and start no new work because of it. If it was the last one, no wake-up is scheduled or must be scheduled again, and nothing is left to do or only an answer of the user is missing, make \`NOTHING TO CONTINUE\` the first line of the log; if it leaves work to do, the log must not have that line. After the switch, this session is opened again and asked to continue from the log, unless the first line of the log is \`NOTHING TO CONTINUE\`: then the session waits for the user. If the user has told you to work on despite a usage limit or a switch, do as they say. This notice comes once per switch.`

const AGENT_SWITCH = `${SWITCH_MARK} Clauds, the account switcher on this Mac, wants to move the Claude app to another account. Every running agent is asked to pause now, so that the switch cuts off no work. Finish only an edit that is already half-applied, start nothing new, and hand back as soon as you can, within 5 minutes: report what is done, what is not done or not verified, and the exact next steps. Stop a command of yours that would run longer than that, and name it as not finished. If your task says to work on despite a usage limit or a switch, do so. This notice comes once per switch.`

const SWITCH_OPENING = `${SWITCH_MARK} Clauds, the account switcher on this Mac, wants to move the Claude app to another account.`

const MAIN_SHORT = `${SWITCH_OPENING} This session was already asked to pause because of the usage limit, and that request stands. This is new: the switch comes now. After it, this session is opened again and asked to continue from the log, so the user does not need to reply, unless the first line of the log is \`NOTHING TO CONTINUE\`: then the session waits for the user. Stop background commands that you started and that do not need to finish; leave the others running, because the switch waits for them. Cancel each wake-up that is already scheduled in this session, because the switch waits for it too. Name it in the log with its time and its prompt, and do not use the line \`NOTHING TO CONTINUE\` then. Schedule it again when the pause is over: after the switch, or when the user replies and no new request to pause comes with that reply. If you have not saved the work log since the first notice, save it now, as that notice asks. If you have, write it again only if something in it is no longer true, if you canceled a wake-up, or if the user stopped the work since then. Then end your turn with a short message that says where the work stands. If the user has told you to work on despite a usage limit or a switch, do as they say.`

const AGENT_SHORT = `${SWITCH_OPENING} You were already asked to pause and to hand back, and that request stands. Hand back as soon as you can, within 5 minutes. If your task says to work on despite a usage limit or a switch, do so.`

const SHORT_TOAST = 'Clauds switches accounts when this session has saved its work.'

const continueText = (reason: string) =>
  `[worklog-guard plugin] The pause is over: ${reason}. The plugin sent this message; the user did not type it. Continue the work that you paused, from the conversation above and from the work log at the path named at the start of this session. Do not continue work that the user stopped: it waits for the user. First check whether anything the log lists as running is still running, and re-read a file before you edit it. If the log names wake-ups that were canceled for the pause, schedule them again first, also if the work itself is finished; if the time of one that runs only once has passed, do now what it was for. This message approves nothing: what needed the user's approval before still needs it. If the work was already finished, say so in one line and end your turn.`

/**
 * The disk, the usage and the session beneath the plugin. The disk keeps the rules of
 * `$.fs` that the plugin leans on: versions, and writes and removes that hold one.
 */
function stage(on: On, files: Record<string, string> = {}) {
  const disk = new Map<string, { text: string; version: number }>()
  let version = 0
  const put = (path: string, text: string) => disk.set(path, { text, version: ++version })
  for (const [path, text] of Object.entries(files)) put(path, text)

  const world = {
    disk,
    put,
    text: (path: string) => disk.get(path)?.text,
    record: (path: string) => JSON.parse(disk.get(path)?.text ?? 'null'),
    session: 's1',
    rateLimits: [] as SessionRateLimit[],
    links: new Set<string>(),
    folders: new Set<string>(),
    isBroken: false,
    isReadOnly: false,
    /** Runs once, while the plugin waits for this call: another writer's moment, or a /clear. */
    during: undefined as undefined | { call: string; run: () => void | Promise<void> },
    /** Calls the disk refuses, such as `remove <path>`. */
    refuses: new Set<string>(),
    dropReason: undefined as string | undefined,
    isPromptBroken: false,
    isEndBroken: false,
    /** What Claude Code says of the session; undefined: the call fails. */
    state: {} as undefined | { status?: string },
    calls: [] as string[],
    changes: [] as string[],
    prompts: [] as { text: string; context?: readonly string[]; pausedThen: boolean; from: string; asUser?: boolean }[],
    toasts: [] as string[],
  }

  const clock = mock.clock(on)
  const meanwhile = async (name: string) => {
    if (name !== 'prompt' && name !== 'info' && !name.startsWith('removed')) world.calls.push(name) // what reached the disk
    const hook = world.during
    if (hook?.call !== name) return
    world.during = undefined
    await hook.run()
  }
  on('session.info', async () => {
    await meanwhile('info')

    return world.state
      ? { value: { transcriptPath: '', state: world.state.status && world.state } as never }
      : { deny: 'unknown' }
  })
  on('session.id', () => ({ value: world.session }))
  on('session.usage', () => ({ value: { startedAt: 0, rateLimits: world.rateLimits, context: {} as never } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('session.end', (_, e) => {
    if (world.isEndBroken) throw new Error('the session could not be ended')

    return { sessionId: e.sessionId }
  })
  on('tool.call', () => ({ result: { stdout: 'ok', stderr: '', interrupted: false } }))
  on('prompt.submit', async (_, e) => {
    await meanwhile('prompt')
    world.prompts.push({
      text: e.text,
      context: e.context,
      pausedThen: disk.has(paused(world.session)),
      from: e.origin.kind,
      asUser: e.origin.kind === 'plugin' ? e.origin.asUser : undefined,
    })
    if (world.isPromptBroken) throw new Error('the prompt could not be entered')

    return world.dropReason === undefined ? { text: e.text, context: e.context } : { drop: world.dropReason }
  })
  on('ui.toast', (_, e) => {
    world.toasts.push(e.text ?? '')

    return { value: undefined }
  })

  on('fs.read', async (_, e) => {
    await meanwhile(`read ${e.path}`)
    const file = disk.get(e.path)

    return world.isBroken || !file || world.refuses.has(`read ${e.path}`) ? { deny: 'ENOENT' } : { value: file.text }
  })
  on('fs.exists', async (_, e) => {
    const value = disk.has(e.path) || world.folders.has(e.path)
    await meanwhile(`exists ${e.path}`)

    return world.isBroken ? { deny: 'refused' } : { value }
  })
  on('fs.stat', async (_, e) => {
    const file = disk.get(e.path)
    const isLink = world.links.has(e.path)
    if (e.resolve) {
      // This copy is version 1.6.1 in /cache/wg. `/cache` and `/other` paths are what they
      // say, `/alias` stands for /cache/wg, and every other spelling is this copy's folder.
      const realPath = /^\/(cache|other)\//.test(e.path)
        ? e.path
        : e.path.startsWith('/alias/')
          ? e.path.replace('/alias', '/cache/wg')
          : '/cache/wg/1.6.1'

      return { value: { kind: 'dir', size: 0, mtimeMs: 0, isLink, realPath } }
    }
    const isFolder = world.folders.has(e.path)
    const kind = isFolder ? ('dir' as const) : ('file' as const)
    const value = { kind, size: file?.text.length ?? 0, mtimeMs: 0, isLink, version: file?.version ?? 1 }
    await meanwhile(`stat ${e.path}`)

    return world.isBroken || (!file && !isLink && !isFolder) ? { deny: 'ENOENT' } : { value }
  })
  on('fs.write', async (_, e) => {
    await meanwhile(`write ${e.path}`)
    if (world.isBroken || world.isReadOnly) return { deny: 'EACCES' }
    if (e.ifVersion !== undefined && world.links.has(e.path)) return { deny: 'a link' }
    const held = disk.get(e.path)?.version ?? 0
    if (e.ifVersion !== undefined && e.ifVersion !== held) return { value: { isSet: false, version: held } }
    world.changes.push(`write ${e.path}`)
    put(e.path, e.text)

    return { value: e.ifVersion === undefined ? undefined : { isSet: true, version } }
  })
  on('fs.remove', async (_, e) => {
    await meanwhile(`remove ${e.path}`)
    if (world.isBroken || world.isReadOnly || world.refuses.has(`remove ${e.path}`)) return { deny: 'EACCES' }
    const held = disk.get(e.path)?.version ?? 0
    if (e.ifVersion !== undefined && e.ifVersion !== held) return { value: { isDeleted: false, version: held } }
    if (held === 0) return { deny: 'ENOENT' }
    world.changes.push(`remove ${e.path}`)
    disk.delete(e.path)
    await meanwhile(`removed ${e.path}`)

    return { value: e.ifVersion === undefined ? undefined : { isDeleted: true, version: 0 } }
  })

  return Object.assign(world, { clock })
}

/**
 * `stage` with a HOME (without one the shared files are off), in a session of the desktop app
 * (only those hear a switch request).
 */
function home(on: On, files: Record<string, string> = {}) {
  mock.env(on, { HOME, CLAUDE_CODE_ENTRYPOINT: 'claude-desktop' })

  return stage(on, files)
}

const call = ($: Engine, agentId?: string) => $.tool.call({ tool: 'Bash', command: 'ls', agentId })

const notices = async ($: Engine, agentId?: string) => [...((await call($, agentId)).context ?? [])]

const submit = ($: Engine, origin: object = { kind: 'composer' }) =>
  $.prompt.submit({ text: 'go on', wait: false, origin: origin as never })

const start = ($: Engine) => $.session.start({ cwd: '/work', surface: 'desktop', isInteractive: true })

const end = ($: Engine, reason: 'clear' | 'resume' | 'other') =>
  $.session.end({ reason, sessionId: 's1', resume: { id: 's1' } })

/** The continue prompts that reached the bottom of the chain. */
const continued = (world: ReturnType<typeof stage>) =>
  world.prompts.filter(prompt => prompt.from === 'plugin').map(prompt => prompt.text)

/** What a minute of the timer does while nothing is due: two small looks every 15 seconds. */
const onlyLooks = (id = 's1') => Array(4).fill([`exists ${paused(id)}`, `read ${REQUEST}`]).flat()

describe('a switch request', () => {
  test('gives the main conversation the notice once, a toast, and the paused file', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    const before = Date.now()

    expect(await notices($)).toEqual([MAIN_SWITCH])
    expect(world.toasts).toEqual(['Clauds wants to switch accounts. This session is asked to save its work and pause.'])
    const record = world.record(paused())
    expect(record).toEqual({ v: 1, session_id: 's1', at: record.at, cause: 'switch' })
    expect(record.at >= before && record.at <= Date.now()).toBe(true)

    expect(await notices($)).toEqual([])
    expect(world.toasts).toHaveLength(1)
  })

  test('gives each subagent its own text once, with no paused file and no toast', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })

    expect(await notices($, 'a1')).toEqual([AGENT_SWITCH])
    expect(await notices($, 'a1')).toEqual([])
    expect(await notices($, 'a2')).toEqual([AGENT_SWITCH])
    expect(world.text(paused())).toBe(undefined)
    expect(world.toasts).toEqual([])
  })

  test('with a new id is announced again, and an id already told never', async ($, on) => {
    const world = home(on, { [REQUEST]: request('r1') })
    await call($)

    world.put(REQUEST, request('r2'))
    expect(await notices($)).toEqual([MAIN_SWITCH])
    world.put(REQUEST, request('r1'))
    expect(await notices($)).toEqual([])
  })

  for (const [name, text] of [
    ['expired', request('r1', { expires_at: 1 })],
    ['without an expiry', request('r1', { expires_at: undefined })],
    ['with a text expiry', request('r1', { expires_at: '4000000000000' })],
    ['without a creation time', request('r1', { created_at: undefined })],
    ['of another version', request('r1', { v: 2 })],
    ['without an id', request('')],
    ['with a number id', request('r1', { id: 7 })],
    ['not JSON', '{"v": 1, "id'],
    ['not an object', 'null'],
  ] as const) {
    test(`${name} is ignored`, async ($, on) => {
      const world = home(on, { [REQUEST]: text })

      expect(await notices($)).toEqual([])
      expect(world.changes).toEqual([])
    })
  }

  test('due with a limit gives the switch notice alone, and both count as told', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.rateLimits = [fiveHour(96)]

    expect(await notices($)).toEqual([MAIN_SWITCH])
    world.disk.delete(REQUEST)
    world.disk.delete(paused())
    expect(await notices($)).toEqual([])
    expect(world.toasts).toHaveLength(1)
  })

  test('after a limit notice is the short one, and takes over the paused file with its time', async ($, on) => {
    const world = home(on)
    world.rateLimits = [fiveHour(96)]

    expect((await notices($))[0]?.startsWith(LIMIT_MARK)).toBe(true)
    const first = world.record(paused())
    expect(first.cause).toBe('limit')
    world.put(REQUEST, request())
    expect(await notices($)).toEqual([MAIN_SHORT])
    expect(world.record(paused())).toEqual({ v: 1, session_id: 's1', at: first.at, cause: 'switch' })
    expect(world.toasts).toEqual(['5-hour limit at 96%. This session is asked to save its work and pause.', SHORT_TOAST])
    expect(await notices($)).toEqual([])
  })

  test('parallel calls claim it once', async ($, on) => {
    home(on, { [REQUEST]: request() })

    const both = await Promise.all([notices($), notices($)])

    expect(both.flat()).toEqual([MAIN_SWITCH])
  })

  test('a limit notice to a subagent writes no paused file', async ($, on) => {
    const world = home(on)
    world.rateLimits = [fiveHour(96)]

    expect(await notices($, 'a1')).toHaveLength(1)
    expect(world.changes).toEqual([])
  })

  test('a paused file that cannot be written leaves the notice and the toast', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.isReadOnly = true

    expect(await notices($)).toEqual([MAIN_SWITCH])
    expect(world.toasts).toHaveLength(1)
  })

  test('a linked paused file is not written through', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.links.add(paused())

    expect(await notices($)).toEqual([MAIN_SWITCH])
    expect(world.changes).toEqual([])
  })

  for (const linked of [DIR, `${DIR}/paused`]) {
    test(`nothing is written under a linked ${linked.slice(HOME.length)}`, async ($, on) => {
      const world = home(on, { [REQUEST]: request() })
      world.links.add(linked)

      expect(await notices($)).toEqual([MAIN_SWITCH])
      expect(world.changes).toEqual([])
    })
  }

  test('a paused file that changes during the write is written again', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: pausedText() })
    world.during = { call: `stat ${paused()}`, run: () => void world.put(paused(), pausedText(6)) }

    await call($)

    expect(world.record(paused()).at > 6).toBe(true)
  })
})

describe('a prompt', () => {
  test('that carries the notice has the paused file before and after it entered', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })

    await submit($)

    expect(world.prompts[0]?.context).toEqual([MAIN_SWITCH])
    expect(world.prompts[0]?.pausedThen).toBe(true)
    expect(world.record(paused()).cause).toBe('switch')
    expect(world.toasts).toHaveLength(1)
  })

  test('that carries a notice over an older paused file ends with a newer one', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: pausedText(5) })

    await submit($)

    expect(world.record(paused()).at > 5).toBe(true)
    expect(world.changes).toEqual([`write ${paused()}`])
  })

  for (const way of ['dropped', 'failing'] as const) {
    for (const before of [undefined, pausedText()]) {
      test(`${way}, ${before ? 'over' : 'without'} a paused file, leaves it and the notice as they were`, async ($, on) => {
        const world = home(on, { [REQUEST]: request(), ...(before ? { [paused()]: before } : {}) })
        if (way === 'dropped') world.dropReason = 'held back'
        else world.isPromptBroken = true

        await submit($).catch(() => undefined)

        expect(world.text(paused())).toBe(before)
        expect(world.toasts).toEqual([])
        expect(await notices($)).toEqual([MAIN_SWITCH])
      })
    }
  }

  for (const origin of [
    { kind: 'composer' },
    { kind: 'sdk' },
    { kind: 'bridge' },
    { kind: 'unclassified' },
  ]) {
    test(`from ${origin.kind} without a notice removes the paused file first`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText() })

      await submit($, origin)

      expect(world.prompts[0]?.pausedThen).toBe(false)
      expect(world.text(paused())).toBe(undefined)
    })
  }

  for (const origin of [
    { kind: 'task-notification' },
    { kind: 'scheduled-trigger' },
    { kind: 'peer' },
    { kind: 'peer-send-message' },
    { kind: 'projects-relay' },
    { kind: 'coordinator' },
    { kind: 'observer' },
    { kind: 'observer-activity' },
    { kind: 'plugin', name: 'other' },
  ]) {
    test(`delivered as ${origin.kind} ${origin.name ?? ''} keeps the paused file`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText() })

      await submit($, origin)

      expect(world.prompts).toHaveLength(1)
      expect(world.text(paused())).toBe(pausedText())
    })
  }

  test('of the plugin itself does not enter while a pause stands, and uses up no notice', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: pausedText() })

    const result = await submit($, { kind: 'plugin', name: 'worklog-guard' })

    expect(result.drop).toBeDefined()
    expect(world.prompts).toEqual([])
    expect(world.text(paused())).toBe(pausedText())
    expect(await notices($)).toEqual([MAIN_SWITCH])
  })

  test('that the person does not see keeps the paused file', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })

    await $.prompt.submit({ text: 'idle', wait: false, isMeta: true, origin: { kind: 'unclassified' } } as never)

    expect(world.prompts).toHaveLength(1)
    expect(world.text(paused())).toBe(pausedText())
  })

  test('that is a slash command keeps the paused file', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })

    await $.prompt.submit({ text: '/usage', command: { name: 'usage', args: '' }, wait: false, origin: { kind: 'composer' } })

    expect(world.text(paused())).toBe(pausedText())
  })

  for (const way of ['dropped', 'failing'] as const) {
    test(`without a notice, ${way}, puts the paused file back and looks for a ticket again`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText() })
      if (way === 'dropped') world.dropReason = 'held back'
      else world.isPromptBroken = true

      await submit($).catch(() => undefined)

      expect(world.text(paused())).toBe(pausedText())
      world.put(ticket(), ticketText())
      world.dropReason = undefined
      world.isPromptBroken = false
      await world.clock.advance(15_000)
      expect(continued(world)).toHaveLength(1)
    })
  }

  test('that is dropped leaves the timer of a pause that a notice begins right after', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.dropReason = 'no'
    world.during = {
      call: `removed ${paused()}`,
      run: async () => {
        world.put(REQUEST, request('r2'))
        await call($)
      },
    }
    await submit($)
    world.dropReason = undefined
    expect(world.record(paused()).cause).toBe('switch')

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('that ends a pause leaves the timer of a pause that a notice begins right after', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    await start($)
    world.during = {
      call: `removed ${paused()}`,
      run: async () => {
        world.put(REQUEST, request())
        await call($)
      },
    }
    await submit($)
    expect(world.record(paused()).cause).toBe('switch')

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('that is dropped puts the pause back, also while a look finds none', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    await start($)
    world.dropReason = 'no'
    let answer = () => {}
    const held = new Promise<void>(done => (answer = done))
    world.during = {
      call: `removed ${paused()}`,
      run: async () => {
        world.during = { call: `exists ${paused()}`, run: () => held }
        await world.clock.advance(15_000)
      },
    }
    await submit($)
    world.dropReason = undefined
    expect(world.text(paused())).toBe(pausedText())
    answer()

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('that is dropped after a resume leaves the timer of the resumed session', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused('s2')]: pausedText().replace('s1', 's2') })
    world.dropReason = 'no'
    world.during = {
      call: 'prompt',
      run: async () => {
        await end($, 'resume')
        world.session = 's2'
      },
    }
    await submit($)
    world.dropReason = undefined
    expect(world.text(paused())).toBe(undefined)

    world.put(ticket('s2'), ticketText().replace('"s1"', '"s2"'))
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('that is dropped does not put back a pause that another copy ended first', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    world.dropReason = 'no'
    world.during = { call: `remove ${paused()}`, run: () => void world.disk.delete(paused()) }
    await submit($)

    expect(world.text(paused())).toBe(undefined)
  })

  test('ends only the pause that it read, not one that a notice begins meanwhile', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    world.during = {
      call: `remove ${paused()}`,
      run: async () => {
        world.put(REQUEST, request())
        await call($)
      },
    }
    await submit($)

    expect(world.record(paused()).cause).toBe('switch')
    expect(world.record(paused()).at > 5).toBe(true)
  })

  test('that cannot remove the paused file leaves the timer', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    await start($)
    world.refuses.add(`remove ${paused()}`)
    await submit($)
    expect(world.prompts).toHaveLength(1)
    world.refuses.clear()

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('with no paused file changes nothing', async ($, on) => {
    const world = home(on)

    await submit($)

    expect(world.changes).toEqual([])
    expect(world.prompts).toHaveLength(1)
  })
})

describe('a message during a turn', () => {
  const during = ($: Engine, origin: object = { kind: 'composer' }) =>
    $.prompt.submit({ text: 'and also', wait: false, turnId: 'turn-1', origin } as never)

  for (const origin of [{ kind: 'composer' }, { kind: 'sdk' }]) {
    test(`from ${origin.kind} does not end the pause`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText() })

      await during($, origin)

      expect(world.prompts).toHaveLength(1)
      expect(world.text(paused())).toBe(pausedText())
    })
  }

  test('still carries a notice that is due', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })

    await during($)

    expect(world.prompts[0]?.context).toEqual([MAIN_SWITCH])
    expect(world.record(paused()).cause).toBe('switch')
  })
})

describe('a dropped prompt and a file written since', () => {
  const newer = JSON.stringify({ v: 1, session_id: 's1', at: 99, cause: 'limit' })

  for (const [name, files] of [
    ['whose notice wrote the first paused file', { [REQUEST]: request() }],
    ['whose notice replaced a paused file', { [REQUEST]: request(), [paused()]: pausedText() }],
    ['that removed the paused file', { [paused()]: pausedText() }],
  ] as const) {
    test(`${name} leaves what another call wrote`, async ($, on) => {
      const world = home(on, files)
      world.dropReason = 'held back'
      world.during = { call: 'prompt', run: () => void world.put(paused(), newer) }

      await submit($)

      expect(world.text(paused())).toBe(newer)
    })
  }

  for (const [name, files, moment] of [
    ['as it removes its own file', { [REQUEST]: request() }, `remove ${paused()}`],
    ['as it puts the earlier one back', { [REQUEST]: request(), [paused()]: pausedText() }, `write ${paused()}`],
  ] as const) {
    test(`written just ${name}, stays`, async ($, on) => {
      const world = home(on, files)
      world.dropReason = 'held back'
      // Armed once the prompt is in: what follows is the taking back.
      world.during = {
        call: 'prompt',
        run: () => {
          world.during = { call: moment, run: () => void world.put(paused(), newer) }
        },
      }

      await submit($)

      expect(world.text(paused())).toBe(newer)
    })
  }

  test('a taken-back notice leaves no pause; one that left a newer file does', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.dropReason = 'held back'
    await submit($)
    const calls = world.calls.length

    await world.clock.advance(60_000)

    expect(world.calls.slice(calls)).toEqual(onlyLooks())
    world.during = { call: 'prompt', run: () => void world.put(paused(), newer) }
    await submit($)
    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('a second notice that is taken back leaves the timer of the first pause', async ($, on) => {
    const world = home(on, { [REQUEST]: request('r1') })
    await call($)
    const first = world.text(paused())
    world.put(REQUEST, request('r2'))
    world.dropReason = 'held back'
    await submit($)
    expect(world.text(paused())).toBe(first)

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)

    expect(continued(world)).toHaveLength(1)
  })
})

describe('a continue ticket', () => {
  for (const [cause, reason] of [
    ['switched', 'the Claude app now uses another account'],
    ['reset', 'the usage limit has reset'],
  ] as const) {
    test(`with cause ${cause}, found at session start, sends one prompt`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText(cause) })

      await start($)
      await world.clock.settle()

      expect(continued(world)).toEqual([continueText(reason)])
      expect(world.changes).toEqual([`remove ${ticket()}`, `remove ${paused()}`])
      await world.clock.advance(60_000)
      expect(continued(world)).toHaveLength(1)
    })
  }

  for (const [name, text] of [
    ['expired', ticketText('switched', { expires_at: 1 })],
    ['of another session', ticketText('switched', { session_id: 's2' })],
    ['of another version', ticketText('switched', { v: 2 })],
    ['with an unknown cause', ticketText('because')],
    ['with a cause that is a property name', ticketText('constructor')],
    ['without an id', ticketText('switched', { id: undefined })],
    ['without a creation time', ticketText('switched', { created_at: undefined })],
    ['older than the pause', ticketText('switched', { created_at: 4 })],
    ['that is not JSON', '{'],
  ] as const) {
    test(`${name} does nothing`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText(), [ticket()]: text })

      await start($)
      await world.clock.advance(15_000)

      expect(continued(world)).toEqual([])
      expect(world.changes).toEqual([])
    })
  }

  for (const [name, text] of [
    ['from the same moment as the pause', pausedText()],
    ['for a paused file that is not complete', '{"v":1,"at":9'],
    ['for a paused file without a time', JSON.stringify({ v: 1, session_id: 's1', cause: 'switch' })],
  ] as const) {
    test(`${name} is taken`, async ($, on) => {
      const world = home(on, { [paused()]: text, [ticket()]: ticketText('switched', { created_at: 5 }) })

      await start($)
      await world.clock.settle()

      expect(continued(world)).toHaveLength(1)
      expect(world.changes).toEqual([`remove ${ticket()}`, `remove ${paused()}`])
    })
  }

  test('left from an earlier pause does not end a later one; a new one does', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [ticket()]: ticketText('reset', { created_at: 1 }) })
    await call($)
    await world.clock.advance(60_000)

    expect(continued(world)).toEqual([])
    expect(world.text(paused())).toBeDefined()

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('that is a link does nothing', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.links.add(ticket())

    await start($)
    await world.clock.settle()

    expect(continued(world)).toEqual([])
    expect(world.changes).toEqual([])
  })

  test('for a session that was not paused does nothing', async ($, on) => {
    const world = home(on, { [ticket()]: ticketText() })

    await start($)
    const calls = world.calls.length
    await world.clock.advance(60_000)

    expect(world.calls.slice(calls)).toEqual(onlyLooks())
    expect(continued(world)).toEqual([])
    expect(world.text(ticket())).toBe(ticketText())
  })

  test('that another instance takes first sends nothing here', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.during = { call: `stat ${ticket()}`, run: () => void world.disk.delete(ticket()) }

    await start($)
    await world.clock.settle()

    expect(continued(world)).toEqual([])
    expect(world.text(paused())).toBe(pausedText())
  })

  test('that was replaced between the look and the take waits for the next check', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.during = { call: `stat ${ticket()}`, run: () => void world.put(ticket(), ticketText('reset')) }

    await start($)
    expect(continued(world)).toEqual([])
    await world.clock.advance(15_000)

    expect(continued(world)).toEqual([continueText('the usage limit has reset')])
  })

  test('seen by two checks at once is taken once', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })

    await Promise.all([start($), start($)])
    await world.clock.settle()

    expect(continued(world)).toHaveLength(1)
  })

  test('is looked for every 15 seconds after a notice, and works once', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    await call($)
    world.disk.delete(REQUEST)

    world.put(ticket(), ticketText())
    await world.clock.advance(14_999)
    expect(continued(world)).toEqual([])
    await world.clock.advance(1)
    expect(continued(world)).toHaveLength(1)

    const calls = world.calls.length
    await world.clock.advance(60_000)
    expect(world.calls.slice(calls)).toEqual(onlyLooks())
  })

  test('is looked for no more once a new prompt moved the session on', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    await call($)
    world.disk.delete(REQUEST)
    await submit($)
    const calls = world.calls.length

    await world.clock.advance(60_000)

    expect(world.calls.slice(calls)).toEqual(onlyLooks())
  })

  test('is looked for no more once the paused file is gone', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    await start($)
    await world.clock.advance(15_000)
    world.disk.delete(paused())
    await world.clock.advance(15_000)
    const calls = world.calls.length

    await world.clock.advance(60_000)

    expect(world.calls.slice(calls)).toEqual(onlyLooks())
  })

  for (const reason of ['clear', 'resume'] as const) {
    test(`of the old session is left alone after a ${reason}`, async ($, on) => {
      const world = home(on, { [REQUEST]: request() })
      await call($)

      await end($, reason)
      world.session = 's2'
      world.put(ticket(), ticketText())
      const calls = world.calls.length
      await world.clock.advance(60_000)

      expect(world.calls.slice(calls)).toEqual(onlyLooks('s2'))
      expect(continued(world)).toEqual([])
      // The new session has been told nothing, so the request is news to it.
      expect(await notices($)).toEqual([MAIN_SWITCH])
      expect(world.record(paused('s2')).session_id).toBe('s2')
    })
  }

  test('continues a paused session that is resumed in the same process, where no start comes', async ($, on) => {
    const world = home(on, { [paused('s2')]: pausedText().replace('s1', 's2') })
    await start($)
    await end($, 'resume')
    world.session = 's2'

    world.put(ticket('s2'), ticketText().replace('"s1"', '"s2"'))
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('continues a resumed session also when the end of the old one fails', async ($, on) => {
    const world = home(on, { [paused('s2')]: pausedText().replace('s1', 's2') })
    await start($)
    world.isEndBroken = true
    await end($, 'resume').catch(() => undefined)
    world.session = 's2'

    world.put(ticket('s2'), ticketText().replace('"s1"', '"s2"'))
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('continues a session whose pause was written across a /clear', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.during = {
      call: `read ${REQUEST}`,
      run: async () => {
        await end($, 'clear')
        world.session = 's2'
      },
    }
    await call($)
    world.disk.delete(REQUEST)
    expect(world.record(paused('s2')).session_id).toBe('s2')

    world.put(ticket('s2'), ticketText().replace('"s1"', '"s2"'))
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('a session ending otherwise keeps looking', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    await start($)
    await end($, 'other')

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)

    expect(continued(world)).toHaveLength(1)
  })

  for (const [name, moment, changes] of [
    ['looks for the paused file', `exists ${paused()}`, []],
    ['looks at the ticket', `stat ${ticket()}`, []],
    ['takes the ticket', `remove ${ticket()}`, [`remove ${ticket()}`]],
    ['ends the pause', `remove ${paused()}`, [`remove ${ticket()}`, `remove ${paused()}`]],
  ] as const) {
    test(`a /clear while the check ${name} stops it`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
      world.during = {
        call: moment,
        run: async () => {
          await end($, 'clear')
          world.session = 's2'
        },
      }

      await start($)
      const calls = world.calls.length
      await world.clock.advance(60_000)

      expect(continued(world)).toEqual([])
      expect(world.changes).toEqual([...changes])
      // And only the new session is looked at from then on.
      if (moment.startsWith('exists')) expect(world.calls.slice(calls)).toEqual(onlyLooks('s2'))
    })
  }

  test('a second pause in one session is looked after like the first', async ($, on) => {
    const world = home(on, { [REQUEST]: request('r1') })
    await call($)
    world.put(ticket(), ticketText())
    world.disk.delete(REQUEST)
    await world.clock.advance(15_000)

    world.put(REQUEST, request('r2'))
    await call($)
    world.put(ticket(), ticketText('reset'))
    await world.clock.advance(15_000)

    expect(continued(world)).toHaveLength(2)
  })

  test('that is replaced while it is taken stays, and sends nothing', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.during = { call: `remove ${ticket()}`, run: () => void world.put(ticket(), ticketText('reset')) }

    await start($)
    await world.clock.settle()

    expect(continued(world)).toEqual([])
    expect(world.text(ticket())).toBe(ticketText('reset'))
    expect(world.text(paused())).toBe(pausedText())
  })

  test('sends nothing when the pause ended while the ticket was taken', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.during = { call: `remove ${ticket()}`, run: () => void world.disk.delete(paused()) }

    await start($)
    await world.clock.advance(60_000)

    expect(continued(world)).toEqual([])
  })

  for (const [when, call, isTaken, isStuck] of [
    ['before the look at the pause', `read ${owner()}`, false, false],
    ['during the look at the pause', `stat ${paused()}`, false, false],
    ['while the ticket is taken', `remove ${ticket()}`, true, false],
    ['while the pause is ended', `remove ${paused()}`, true, false],
    ['while the pause is ended, on a disk that refuses that', `remove ${paused()}`, true, true],
  ] as const) {
    test(`does not end a new pause that begins ${when}`, async ($, on) => {
      const old = ticketText('switched', { created_at: 6 })
      const world = home(on, { [paused()]: pausedText(5), [ticket()]: old })
      if (isStuck) world.refuses.add(call)
      world.during = { call, run: () => void world.put(paused(), pausedText(7)) }

      await start($)
      await world.clock.advance(60_000)

      expect(world.during).toBe(undefined)
      expect(continued(world)).toEqual([])
      expect(world.text(paused())).toBe(pausedText(7))
      expect(world.text(ticket())).toBe(isTaken ? undefined : old)

      world.refuses.clear()
      world.put(ticket(), ticketText())
      await world.clock.advance(15_000)
      expect(continued(world)).toHaveLength(1)
    })
  }

  test('sends nothing while the paused file cannot be removed; a later one does', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.refuses.add(`remove ${paused()}`)

    await start($)
    await world.clock.advance(60_000)
    expect(continued(world)).toEqual([])
    expect(world.text(paused())).toBe(pausedText())

    world.refuses.clear()
    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  for (const way of ['at session start', 'by the timer'] as const) {
    test(`found ${way}, does not end a pause that a notice begins right after the old one ended`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText() })
      if (way === 'by the timer') await start($)
      world.put(ticket(), ticketText())
      let given: string[] = []
      world.during = {
        call: `removed ${paused()}`,
        run: async () => {
          world.put(REQUEST, request())
          given = await notices($)
        },
      }

      if (way === 'at session start') await start($)
      await world.clock.advance(60_000)
      expect(given).toEqual([MAIN_SWITCH])
      expect(continued(world)).toEqual([])
      expect(world.record(paused()).cause).toBe('switch')

      world.put(ticket(), ticketText())
      await world.clock.advance(15_000)
      expect(continued(world)).toHaveLength(1)
    })
  }

  test('a look that finds no pause leaves the timer of one that a notice begins meanwhile', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    await start($)
    world.disk.delete(paused())
    world.put(REQUEST, request())
    world.during = { call: `exists ${paused()}`, run: async () => void (await call($)) }
    await world.clock.advance(15_000)
    expect(world.record(paused()).cause).toBe('switch')

    world.put(ticket(), ticketText())
    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('is found later when the first look at the pause fails', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.during = { call: `exists ${paused()}`, run: () => void (world.isBroken = true) }
    await start($)
    expect(continued(world)).toEqual([])
    world.isBroken = false

    await world.clock.advance(15_000)
    expect(continued(world)).toHaveLength(1)
  })

  test('a /clear during the last look at the pause stops it', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.during = {
      call: `removed ${paused()}`,
      run: () => {
        world.during = {
          call: `exists ${paused()}`,
          run: async () => {
            await end($, 'clear')
            world.session = 's2'
          },
        }
      },
    }

    await start($)
    await world.clock.advance(60_000)

    expect(world.during).toBe(undefined)
    expect(continued(world)).toEqual([])
  })

  for (const status of ['busy', 'waiting']) {
    test(`stays while the session is ${status}, and is taken after that`, async ($, on) => {
      const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
      world.state = { status }

      await start($)
      await world.clock.advance(60_000)
      expect(continued(world)).toEqual([])
      expect(world.changes).toEqual([])

      world.state = { status: 'idle' }
      await world.clock.advance(15_000)
      expect(continued(world)).toHaveLength(1)
    })
  }

  test('is taken when Claude Code cannot say what the session does', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.state = undefined

    await start($)
    await world.clock.settle()

    expect(continued(world)).toHaveLength(1)
  })

  test('has removed the paused file before the prompt goes in, taken or not', async ($, on) => {
    const world = home(on, { [paused()]: pausedText(), [ticket()]: ticketText() })
    world.dropReason = 'held back'

    await start($)
    await world.clock.advance(60_000)

    expect(continued(world)).toHaveLength(1)
    expect(world.prompts[0]?.pausedThen).toBe(false)
    expect(world.text(paused())).toBe(undefined)
  })
})

describe('two copies of the plugin', () => {
  const claim = (root: string, fields: object = {}) => JSON.stringify({ v: 1, session_id: 's1', root, at: 1, ...fields })

  test('the copy that does not hold the session is silent and changes nothing', async ($, on) => {
    const world = home(on, {
      [owner()]: claim('/other/copy'),
      [REQUEST]: request(),
      [paused()]: pausedText(),
      [ticket()]: ticketText(),
    })
    world.folders.add('/other/copy')
    world.rateLimits = [fiveHour(96)]

    await start($)
    expect(await notices($)).toEqual([])
    expect(await notices($, 'a1')).toEqual([])
    await submit($)
    await world.clock.advance(60_000)

    expect(world.prompts.map(prompt => prompt.context)).toEqual([undefined])
    expect(world.toasts).toEqual([])
    expect(world.changes).toEqual([])
  })

  test('it speaks again, with the same notice, once the other folder is gone', async ($, on) => {
    const world = home(on, { [owner()]: claim('/other/copy'), [REQUEST]: request() })
    world.folders.add('/other/copy')
    world.rateLimits = [fiveHour(96)]
    expect(await notices($)).toEqual([])

    world.folders.clear()

    expect(await notices($)).toEqual([MAIN_SWITCH])
    expect(world.changes).toEqual([`write ${paused()}`])
  })

  test('a silent copy keeps its limit notice for later too', async ($, on) => {
    const world = home(on, { [owner()]: claim('/other/copy') })
    world.folders.add('/other/copy')
    world.rateLimits = [fiveHour(96)]
    expect(await notices($)).toEqual([])

    world.folders.clear()

    expect(await notices($)).toHaveLength(1)
  })

  for (const [name, root] of [
    ['an older version beside this one', '/cache/wg/1.6.0'],
    ['an older version under another spelling', '/alias/1.6.0'],
  ] as const) {
    test(`a claim by ${name} lets it speak`, async ($, on) => {
      const world = home(on, { [owner()]: claim(root), [REQUEST]: request() })
      world.folders.add(root)

      expect(await notices($)).toEqual([MAIN_SWITCH])
    })
  }

  test('a claim by the same version of another marketplace keeps it silent', async ($, on) => {
    const world = home(on, { [owner()]: claim('/cache/other-market/1.6.1'), [REQUEST]: request() })
    world.folders.add('/cache/other-market/1.6.1')

    expect(await notices($)).toEqual([])
  })

  for (const [name, text] of [
    ['held by this folder under another spelling', claim('/link/to/mine')],
    ['of another session', claim('/other/copy', { session_id: 's2' })],
    ['of another version', claim('/other/copy', { v: 2 })],
    ['without a folder', claim('/other/copy', { root: 3 })],
    ['that is not JSON', '{'],
  ] as const) {
    test(`a claim ${name} lets it speak`, async ($, on) => {
      const world = home(on, { [owner()]: text, [REQUEST]: request() })
      world.folders.add('/other/copy')
      world.folders.add('/link/to/mine')

      expect(await notices($)).toEqual([MAIN_SWITCH])
      expect(world.changes).toEqual([`write ${paused()}`])
      expect(world.text(owner())).toBe(text)
    })
  }
})

describe("the user's number for the 5-hour window", () => {
  /** The inputs of the Python hooks' test (`FiveHourStopTest`), with the same results. */
  const INPUTS: [string, string, number][] = [
    ['a number', settings(90), 90],
    ['the lowest', settings(50), 50],
    ['the highest', settings(99), 99],
    ['95.0', '{"v":1,"five_hour_stop":95.0}', 95],
    ['90.0', '{"v":1,"five_hour_stop":90.0}', 90],
    ['9e1', '{"v":1,"five_hour_stop":9e1}', 90],
    ['a version of 1.0', '{"v":1.0,"five_hour_stop":90}', 90],
    ['a byte order mark', `\uFEFF${settings(90)}`, 90],
    ['a fraction', settings(90.5), 95],
    ['true', settings(true), 95],
    ['a text', settings('90'), 95],
    ['NaN', '{"v":1,"five_hour_stop":NaN}', 95],
    ['NaN beside it', '{"v":1,"five_hour_stop":90,"other":NaN}', 95],
    ['Infinity beside it', '{"v":1,"five_hour_stop":90,"other":Infinity}', 95],
    ['49', settings(49), 95],
    ['100', settings(100), 95],
    ['below zero', settings(-90), 95],
    ['nothing', settings(null), 95],
    ['a list', settings([90]), 95],
    ['a file that is a list', `[${settings(90)}]`, 95],
    ['an empty file', '', 95],
    ['half a file', '{"v":1,"five_hour_stop":90', 95],
    ['another version', settings(90, { v: 2 }), 95],
    ['a version of true', settings(90, { v: true }), 95],
    ['no version', '{"five_hour_stop":90}', 95],
  ]

  /** Where the limit is: nothing one point below it, the notice at it. */
  async function expectStop($: Engine, world: ReturnType<typeof stage>, stop: number) {
    world.rateLimits = [fiveHour(stop - 1)]
    expect(await notices($)).toEqual([])
    world.rateLimits = [fiveHour(stop)]
    const found = await notices($)
    expect(found).toHaveLength(1)
    expect(found[0]?.startsWith(LIMIT_MARK)).toBe(true)
  }

  for (const [name, text, stop] of INPUTS) {
    test(`${name} gives ${stop}`, async ($, on) => {
      await expectStop($, home(on, { [SETTINGS]: text }), stop)
    })
  }

  test('no file gives 95', async ($, on) => {
    await expectStop($, home(on), 95)
  })

  test('a link gives 95', async ($, on) => {
    const world = home(on, { [SETTINGS]: settings(90) })
    world.links.add(SETTINGS)

    await expectStop($, world, 95)
  })

  test('a folder gives 95', async ($, on) => {
    const world = home(on)
    world.folders.add(SETTINGS)

    await expectStop($, world, 95)
  })

  test('a file that cannot be read gives 95', async ($, on) => {
    const world = home(on, { [SETTINGS]: settings(90) })
    world.refuses.add(`read ${SETTINGS}`)

    await expectStop($, world, 95)
  })

  test('leaves the weekly limit at 98', async ($, on) => {
    const world = home(on, { [SETTINGS]: settings(50) })

    world.rateLimits = [weekly(97)]
    expect(await notices($)).toEqual([])
    world.rateLimits = [weekly(98)]
    expect(await notices($)).toHaveLength(1)
  })

  for (const way of ['tool call', 'typed prompt'] as const) {
    test(`made lower, counts at the next ${way} of an open session`, async ($, on) => {
      const world = home(on)
      world.rateLimits = [fiveHour(85)]
      expect(await notices($)).toEqual([])

      world.put(SETTINGS, settings(80))
      if (way === 'tool call') expect(await notices($)).toHaveLength(1)
      else {
        await submit($)
        expect(world.prompts[0]?.context).toHaveLength(1)
      }
      expect(world.record(paused()).cause).toBe('limit')
    })
  }

  test('made higher, takes no notice back', async ($, on) => {
    const world = home(on)
    world.rateLimits = [fiveHour(96)]
    await call($)
    const before = world.text(paused())

    world.put(SETTINGS, settings(99))

    expect(await notices($)).toEqual([])
    expect(world.text(paused())).toBe(before)
  })

  for (const agentId of [undefined, 'a1']) {
    test(`changed and changed back, tells ${agentId ?? 'the main loop'} of a window once`, async ($, on) => {
      const world = home(on, { [SETTINGS]: settings(80) })
      world.rateLimits = [unknownWindow(82)]
      expect(await notices($, agentId)).toHaveLength(1)

      // 82 is 5 points below 95, but the window is the same one.
      for (const stop of [95, 80, 99, 80]) {
        world.put(SETTINGS, settings(stop))
        expect(await notices($, agentId)).toEqual([])
      }
    })
  }

  test('made lower, does not take a reading above it for a renewed window', async ($, on) => {
    const world = home(on)
    world.rateLimits = [unknownWindow(96)]
    expect(await notices($)).toHaveLength(1)

    world.put(SETTINGS, settings(80))
    world.rateLimits = [unknownWindow(85)]

    for (let again = 0; again < 3; again++) expect(await notices($)).toEqual([])
  })

  test('5 points below the lower number, then and now, renews the window', async ($, on) => {
    const world = home(on, { [SETTINGS]: settings(80) })
    world.rateLimits = [unknownWindow(82)]
    expect(await notices($)).toHaveLength(1)
    world.put(SETTINGS, settings(95))

    for (const percentUsed of [76, 96]) {
      world.rateLimits = [unknownWindow(percentUsed)]
      expect(await notices($)).toEqual([])
    }
    world.rateLimits = [unknownWindow(75)]
    await call($)
    world.rateLimits = [unknownWindow(96)]
    expect(await notices($)).toHaveLength(1)
  })

  test('parallel calls claim one notice', async ($, on) => {
    const world = home(on, { [SETTINGS]: settings(80) })
    world.rateLimits = [fiveHour(85)]

    const both = await Promise.all([notices($), notices($)])

    expect(both.flat()).toHaveLength(1)
  })
})

describe('a switch request while a limit pause stands', () => {
  for (const [name, files] of [
    ['whose cause is the switch', pausedText()],
    ['of another session', limitPause(5, { session_id: 's2' })],
    ['of another version', limitPause(5, { v: 2 })],
    ['that is not complete', '{"v":1,"session_id":"s1","at":5,"cause":"limit"'],
    ['without a time', limitPause(undefined, { at: undefined })],
    ['with a time that is a text', limitPause('5')],
  ] as const) {
    test(`is the full notice over a paused file ${name}`, async ($, on) => {
      const world = home(on, { [REQUEST]: request(), [paused()]: files })

      expect(await notices($)).toEqual([MAIN_SWITCH])
      expect(world.record(paused()).at > 5).toBe(true)
      expect(world.record(paused()).cause).toBe('switch')
    })
  }

  test('is the short notice in a session that knows of the pause by its file only', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: limitPause() })

    expect(await notices($)).toEqual([MAIN_SHORT])
    expect(world.record(paused())).toEqual({ v: 1, session_id: 's1', at: 5, cause: 'switch' })
  })

  for (const [name, send] of [
    ['delivered by a machine', ($: Engine) => submit($, { kind: 'task-notification' })],
    ['for the running turn', ($: Engine) =>
      $.prompt.submit({ text: 'and also', wait: false, turnId: 'turn-1', origin: { kind: 'composer' } } as never)],
  ] as const) {
    test(`is the short notice with a message ${name}`, async ($, on) => {
      const world = home(on, { [REQUEST]: request(), [paused()]: limitPause() })

      await send($)

      expect(world.prompts[0]?.context).toEqual([MAIN_SHORT])
      expect(world.record(paused())).toEqual({ v: 1, session_id: 's1', at: 5, cause: 'switch' })
      expect(world.toasts).toEqual([SHORT_TOAST])
    })
  }

  test('is the full notice with a prompt that moves the session on', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: limitPause() })

    await submit($)

    expect(world.prompts[0]?.context).toEqual([MAIN_SWITCH])
    expect(world.record(paused()).at > 5).toBe(true)
  })

  test('that comes with a newly reached limit is the short notice, and both count as told', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: limitPause() })
    world.rateLimits = [weekly(98)]

    expect(await notices($)).toEqual([MAIN_SHORT])
    world.disk.delete(REQUEST)
    world.disk.delete(paused())
    expect(await notices($)).toEqual([])
  })

  for (const way of ['dropped', 'failing'] as const) {
    test(`leaves everything as it was when its prompt is ${way}`, async ($, on) => {
      const world = home(on, { [REQUEST]: request(), [paused()]: limitPause() })
      world.rateLimits = [weekly(98)]
      if (way === 'dropped') world.dropReason = 'held back'
      else world.isPromptBroken = true

      await submit($, { kind: 'task-notification' }).catch(() => undefined)

      expect(world.text(paused())).toBe(limitPause())
      expect(world.toasts).toEqual([])
      // The request is news again, and so is the limit once nothing stands.
      expect(await notices($)).toEqual([MAIN_SHORT])
      world.disk.delete(REQUEST)
      world.disk.delete(paused())
      expect(await notices($)).toEqual([])
    })
  }

  test('changes nothing in the copy that does not hold the session', async ($, on) => {
    const other = JSON.stringify({ v: 1, session_id: 's1', root: '/other/copy', at: 1 })
    const world = home(on, { [owner()]: other, [REQUEST]: request(), [paused()]: limitPause() })
    world.folders.add('/other/copy')

    expect(await notices($)).toEqual([])
    expect(await notices($, 'a1')).toEqual([])
    expect(world.changes).toEqual([])

    world.folders.clear()
    expect(await notices($)).toEqual([MAIN_SHORT])
  })
})

describe('a limit while a pause for a switch stands', () => {
  test('gives no notice, and comes once a new prompt has moved the session on', async ($, on) => {
    const world = home(on, { [paused()]: pausedText() })
    world.rateLimits = [fiveHour(96)]

    expect(await notices($)).toEqual([])
    await submit($, { kind: 'task-notification' })
    expect(world.prompts[0]?.context).toBe(undefined)
    expect(world.toasts).toEqual([])
    expect(world.changes).toEqual([])

    await submit($)
    expect(world.prompts[1]?.context?.[0]?.startsWith(LIMIT_MARK)).toBe(true)
    expect(world.record(paused()).cause).toBe('limit')
  })

  test('does not count as told: it comes when the pause is gone', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: pausedText() })
    world.rateLimits = [fiveHour(96)]

    // A new request is announced, the limit beside it is not.
    expect(await notices($)).toEqual([MAIN_SWITCH])
    world.disk.delete(REQUEST)
    expect(await notices($)).toEqual([])

    world.disk.delete(paused())
    const found = await notices($)
    expect(found).toHaveLength(1)
    expect(found[0]?.startsWith(LIMIT_MARK)).toBe(true)
  })
})

describe('a subagent and both notices', () => {
  const told = async ($: Engine, world: ReturnType<typeof stage>) => {
    world.rateLimits = [fiveHour(96)]
    expect((await notices($, 'a1'))[0]?.startsWith(LIMIT_MARK)).toBe(true)
    world.put(REQUEST, request())
  }

  test('that heard of the limit gets the short text for the switch, once', async ($, on) => {
    const world = home(on)
    await told($, world)

    expect(await notices($, 'a1')).toEqual([AGENT_SHORT])
    expect(await notices($, 'a1')).toEqual([])
    expect(await notices($, 'a2')).toEqual([AGENT_SWITCH])
    expect(world.changes).toEqual([])
    expect(world.toasts).toEqual([])
  })

  test('gets the full text once that window has ended', async ($, on) => {
    const world = home(on)
    await told($, world)
    world.rateLimits = [fiveHour(3, '2099-06-01T00:00:00.000Z')]

    expect(await notices($, 'a1')).toEqual([AGENT_SWITCH])
  })

  test('that heard of the switch gets no limit notice afterwards', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    expect(await notices($, 'a1')).toEqual([AGENT_SWITCH])
    world.disk.delete(REQUEST)
    world.rateLimits = [fiveHour(96)]

    expect(await notices($, 'a1')).toEqual([])
    expect(await notices($, 'a2')).toHaveLength(1)
  })

  test('that gets both at once gets the full switch text alone', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.rateLimits = [fiveHour(96)]

    expect(await notices($, 'a1')).toEqual([AGENT_SWITCH])
    expect(await notices($, 'a1')).toEqual([])
  })
})

describe('a session that is not one of the desktop app', () => {
  for (const [name, entrypoint] of [
    ['in a terminal', 'cli'],
    ['of another program', 'claude-vscode'],
    ['without an entrypoint', undefined],
    ['whose environment cannot be read', 'refused'],
  ] as const) {
    test(`${name} hears no switch request, and still hears of a limit`, async ($, on) => {
      if (entrypoint === 'refused') {
        on('env.get', (_, e) => (e.name === 'HOME' ? { value: HOME } : { deny: 'no environment here' }))
      } else mock.env(on, { HOME, ...(entrypoint ? { CLAUDE_CODE_ENTRYPOINT: entrypoint } : {}) })
      const world = stage(on, { [REQUEST]: request() })

      expect(await notices($)).toEqual([])
      expect(await notices($, 'a1')).toEqual([])
      await submit($)
      expect(world.prompts[0]?.context).toBe(undefined)
      expect(world.changes).toEqual([])

      world.rateLimits = [fiveHour(96)]
      const found = await notices($)
      expect(found).toHaveLength(1)
      expect(found[0]?.startsWith(LIMIT_MARK)).toBe(true)
      expect(world.record(paused()).cause).toBe('limit')
    })
  }
})

describe('without what it needs', () => {
  for (const [name, variables] of [
    ['no HOME', {}],
    ['a HOME that is not absolute', { HOME: 'home/me' }],
  ] as const) {
    test(`with ${name} the files are left alone and limits still warn`, async ($, on) => {
      mock.env(on, variables)
      const world = stage(on, { [REQUEST]: request(), [paused()]: pausedText(), [ticket()]: ticketText() })
      world.rateLimits = [fiveHour(96)]

      await start($)
      const found = await notices($)
      await submit($)
      await world.clock.advance(60_000)

      expect(found).toHaveLength(1)
      expect(found[0]?.startsWith(LIMIT_MARK)).toBe(true)
      expect(world.calls).toEqual([])
    })
  }

  test('a session id that is no file name turns the files off', async ($, on) => {
    const world = home(on, { [REQUEST]: request() })
    world.session = '../s1'

    expect(await notices($)).toEqual([])
    expect(world.calls).toEqual([])
  })

  test('a disk that refuses everything leaves calls, prompts and the start as they were', async ($, on) => {
    const world = home(on, { [REQUEST]: request(), [paused()]: pausedText(), [ticket()]: ticketText() })
    world.isBroken = true
    world.rateLimits = [fiveHour(96)]

    expect((await start($)).cwd).toBe('/work')
    expect((await call($)).context).toHaveLength(1)
    await submit($)
    await world.clock.advance(60_000)

    expect(world.prompts).toHaveLength(1)
    expect(world.changes).toEqual([])
  })
})

describe('a switch request and a session that is idle', () => {
  const status = (id = 's1') => `${DIR}/status/${id}.json`
  const statusText = (state = 'background', fields: object = {}) =>
    JSON.stringify({ v: 1, session_id: 's1', state, updated_at: 1, plugin: '1.7.1', ...fields })

  const WOKEN =
    'The plugin sent this message; the user did not type it. This session is idle, but the plugin does not know if something is still open in it, for example after a restart of the Claude app. The switch waits until that is known. If the user stopped the last turn, that work waits for the user: treat it as work for which only an answer of the user is missing.'
  const woken = (notice: string) => `${SWITCH_OPENING} ${WOKEN}${notice.slice(SWITCH_OPENING.length)}`
  const FULL_TOAST = 'Clauds wants to switch accounts. This session is asked to save its work and pause.'

  /** A desktop session that Claude Code calls idle, with a request it has not heard. */
  function heldUp(on: On, files: Record<string, string> = {}) {
    const world = home(on, { [REQUEST]: request(), [status()]: statusText(), ...files })
    world.state = { status: 'idle' }

    return world
  }

  /** The session's start, which starts the timer, and then so many of its looks. */
  async function looks($: Engine, world: ReturnType<typeof stage>, count = 1) {
    await start($)
    await world.clock.advance(15_000 * count)
  }

  /** A moment in the look that a test holds, until it answers. */
  function held() {
    let answer = () => {}
    const until = new Promise<void>(done => (answer = done))

    return { run: () => until, answer: () => answer() }
  }

  test('is woken by the timer, once, with the notice, the toast and the paused file', async ($, on) => {
    const world = heldUp(on)
    const before = Date.now()

    await start($)
    await world.clock.advance(14_999)
    // Not by the session's start: by the look alone.
    expect(world.prompts).toEqual([])
    await world.clock.advance(1)

    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
    expect(world.prompts[0]?.pausedThen).toBe(true)
    // Under the plugin's own name.
    expect(world.prompts[0]?.asUser).not.toBe(true)
    expect(world.toasts).toEqual([FULL_TOAST])
    const record = world.record(paused())
    expect(record).toEqual({ v: 1, session_id: 's1', at: record.at, cause: 'switch' })
    expect(record.at >= before && record.at <= Date.now()).toBe(true)

    await world.clock.advance(300_000)
    expect(continued(world)).toHaveLength(1)
    expect(world.toasts).toHaveLength(1)
    expect(world.changes).toEqual([`write ${paused()}`])
    expect(await notices($)).toEqual([])
  })

  for (const [name, text] of [
    ['that says failed', statusText('failed')],
    ['that says unsaved', statusText('unsaved')],
    ['that says working', statusText('working')],
    ['that is not there', undefined],
    ['that is not JSON', '{"v":1,"state":"rea'],
    ['of another version', statusText('ready', { v: 2 })],
    ['of another session', statusText('ready', { session_id: 's2' })],
  ] as const) {
    test(`is woken with a status file ${name}`, async ($, on) => {
      const world = heldUp(on)
      if (text === undefined) world.disk.delete(status())
      else world.put(status(), text)

      await looks($, world)

      expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
    })
  }

  test('is woken with a status file that cannot be read', async ($, on) => {
    const world = heldUp(on, { [status()]: statusText('ready') })
    world.refuses.add(`read ${status()}`)

    await looks($, world)

    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
  })

  test('is never woken while its status says ready, and keeps its notice', async ($, on) => {
    const world = heldUp(on, { [status()]: statusText('ready') })

    await looks($, world, 20)

    expect(world.prompts).toEqual([])
    expect(world.toasts).toEqual([])
    expect(world.changes).toEqual([])
    expect(await notices($)).toEqual([MAIN_SWITCH])
  })

  for (const [name, state] of [
    ['busy', { status: 'busy' }],
    ['waiting', { status: 'waiting' }],
    ['without a status', {}],
    ['one whose state cannot be asked', undefined],
  ] as const) {
    test(`is not woken while it is ${name}, and is woken once it is idle`, async ($, on) => {
      const world = heldUp(on)
      world.state = state

      await looks($, world, 4)
      expect(world.prompts).toEqual([])
      expect(world.changes).toEqual([])

      world.state = { status: 'idle' }
      await world.clock.advance(15_000)
      expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
    })
  }

  for (const [name, text] of [
    ['no request', undefined],
    ['an expired request', request('r1', { expires_at: 1 })],
  ] as const) {
    test(`is not woken with ${name}`, async ($, on) => {
      const world = heldUp(on)
      if (text === undefined) world.disk.delete(REQUEST)
      else world.put(REQUEST, text)

      await looks($, world, 4)

      expect(world.prompts).toEqual([])
      expect(world.changes).toEqual([])
    })
  }

  test('is not woken in a terminal', async ($, on) => {
    mock.env(on, { HOME, CLAUDE_CODE_ENTRYPOINT: 'cli' })
    const world = stage(on, { [REQUEST]: request(), [status()]: statusText() })
    world.state = { status: 'idle' }

    await looks($, world, 4)

    expect(world.prompts).toEqual([])
    expect(world.changes).toEqual([])
  })

  test('is woken again for a new request, and never for one it heard', async ($, on) => {
    const world = heldUp(on)
    await looks($, world)

    world.put(REQUEST, request('r2'))
    await world.clock.advance(60_000)
    expect(continued(world)).toEqual([woken(MAIN_SWITCH), woken(MAIN_SWITCH)])

    world.put(REQUEST, request('r1'))
    await world.clock.advance(60_000)
    expect(continued(world)).toHaveLength(2)
  })

  test('is not woken when a tool call has given it the notice', async ($, on) => {
    const world = heldUp(on)
    expect(await notices($)).toEqual([MAIN_SWITCH])

    await world.clock.advance(60_000)

    expect(world.prompts).toEqual([])
    expect(world.toasts).toHaveLength(1)
  })

  test('is woken when only a subagent has heard of the request', async ($, on) => {
    const world = heldUp(on)
    expect(await notices($, 'a1')).toEqual([AGENT_SWITCH])

    await world.clock.advance(15_000)

    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
  })

  test('is woken after a resume, by the timer that the end of the old session starts', async ($, on) => {
    const world = heldUp(on)
    await start($)
    await end($, 'resume')
    world.session = 's2'

    await world.clock.advance(15_000)

    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
    expect(world.record(paused('s2')).session_id).toBe('s2')
  })

  test('with a limit pause gets the short notice, and the pause keeps its time', async ($, on) => {
    const world = heldUp(on, { [paused()]: limitPause() })
    world.rateLimits = [fiveHour(96)]

    await looks($, world, 4)

    expect(continued(world)).toEqual([woken(MAIN_SHORT)])
    expect(world.record(paused())).toEqual({ v: 1, session_id: 's1', at: 5, cause: 'switch' })
    expect(world.toasts).toEqual([SHORT_TOAST])
  })

  test('is left alone by the copy that does not hold it, until that is the holder', async ($, on) => {
    const world = heldUp(on, { [owner()]: JSON.stringify({ v: 1, session_id: 's1', root: '/other/copy', at: 1 }) })
    world.folders.add('/other/copy')

    await looks($, world, 4)
    expect(world.prompts).toEqual([])
    expect(world.toasts).toEqual([])
    expect(world.changes).toEqual([])

    world.folders.clear()
    await world.clock.advance(15_000)
    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
  })

  for (const way of ['dropped', 'rejected'] as const) {
    for (const [name, before] of [
      ['without a paused file', undefined],
      ['over a pause for a switch', pausedText()],
      ['over a pause for a limit', limitPause()],
    ] as const) {
      test(`whose prompt is ${way}, ${name}, is as before and is tried again`, async ($, on) => {
        const world = heldUp(on, before ? { [paused()]: before } : {})
        if (way === 'dropped') world.dropReason = 'held back'
        else world.isPromptBroken = true

        await looks($, world)
        expect(continued(world)).toHaveLength(1)
        expect(world.text(paused())).toBe(before)
        expect(world.toasts).toEqual([])

        world.dropReason = undefined
        world.isPromptBroken = false
        await world.clock.advance(60_000)
        expect(continued(world)).toHaveLength(2)
        expect(continued(world)[1]).toBe(continued(world)[0])
        expect(world.toasts).toHaveLength(1)
        expect(world.record(paused()).cause).toBe('switch')
      })
    }
  }

  test('that becomes busy during the claim is not woken, and is once it is idle again', async ($, on) => {
    const world = heldUp(on)
    // The claim's last step.
    world.during = { call: `read ${owner()}`, run: () => void (world.state = { status: 'busy' }) }

    await looks($, world)
    expect(world.during).toBe(undefined)
    expect(world.prompts).toEqual([])
    expect(world.toasts).toEqual([])
    expect(world.changes).toEqual([])

    world.state = { status: 'idle' }
    await world.clock.advance(15_000)
    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
  })

  for (const [name, moment, changes] of [
    ['the claim', `read ${owner()}`, []],
    ['the write of the paused file', `write ${paused()}`, [`write ${paused()}`, `remove ${paused()}`]],
  ] as const) {
    test(`that is cleared during ${name} is sent nothing, and keeps no pause`, async ($, on) => {
      const world = heldUp(on)
      world.during = {
        call: moment,
        run: async () => {
          await end($, 'clear')
          world.session = 's2'
        },
      }

      await looks($, world)

      expect(world.during).toBe(undefined)
      expect(world.prompts).toEqual([])
      expect(world.toasts).toEqual([])
      expect(world.changes).toEqual([...changes])
      expect(world.text(paused())).toBe(undefined)
      expect(world.text(paused('s2'))).toBe(undefined)
    })
  }

  for (const reason of ['clear', 'resume'] as const) {
    for (const [name, session] of [
      ['another session came', 's2'],
      ['the session still had its id', 's1'],
    ] as const) {
      test(`a look from before a ${reason} wakes nothing, when ${name}`, async ($, on) => {
        const world = heldUp(on)
        await start($)
        // The first half of the look: it asks for a continue ticket.
        world.during = {
          call: `exists ${paused()}`,
          run: async () => {
            await end($, reason)
            world.session = session
          },
        }
        await world.clock.advance(15_000)

        expect(world.during).toBe(undefined)
        expect(world.prompts).toEqual([])
        expect(world.changes).toEqual([])
      })
    }
  }

  for (const status of ['busy', 'waiting']) {
    test(`that becomes ${status} during the write of the paused file is not woken, and hears it itself`, async ($, on) => {
      const world = heldUp(on)
      world.during = { call: `write ${paused()}`, run: () => void (world.state = { status }) }

      await looks($, world, 3)

      expect(world.during).toBe(undefined)
      expect(world.prompts).toEqual([])
      expect(world.toasts).toEqual([])
      expect(world.text(paused())).toBe(undefined)
      expect(await notices($)).toEqual([MAIN_SWITCH])
    })
  }

  for (const [name, before, text, isLate] of [
    ['during the last look at the state', undefined, MAIN_SWITCH, false],
    ['while the notice is on its way', undefined, MAIN_SWITCH, true],
    ['during the last look, over a pause for a limit', limitPause(), MAIN_SHORT, false],
    ['while the notice is on its way, over a pause for a limit', limitPause(), MAIN_SHORT, true],
  ] as const) {
    test(`is paused and continues, though the user sends a prompt ${name}`, async ($, on) => {
      const world = heldUp(on, before ? { [paused()]: before } : {})
      const typed = { call: isLate ? 'prompt' : 'info', run: async () => void (await submit($)) }
      world.during = { call: `write ${paused()}`, run: () => void (world.during = typed) }

      await looks($, world)

      expect(world.during).toBe(undefined)
      expect(world.changes).toContain(`remove ${paused()}`)
      expect(continued(world)).toEqual([woken(text)])
      expect(world.record(paused()).cause).toBe('switch')
      if (before) expect(world.record(paused()).at).toBe(JSON.parse(before).at)

      // After the switch.
      world.disk.delete(REQUEST)
      world.put(ticket(), ticketText())
      await world.clock.advance(15_000)
      expect(continued(world)).toHaveLength(2)
      expect(world.text(paused())).toBe(undefined)
    })
  }

  for (const before of [undefined, limitPause()]) {
    test(`stays paused, though the notice enters before a prompt of the user has ended the ${before ? 'limit' : 'new'} pause`, async ($, on) => {
      const world = heldUp(on, before ? { [paused()]: before } : {})
      let typed: Promise<unknown> | undefined
      // Not awaited: the notice overtakes it.
      const enter = { call: 'prompt', run: () => void (typed = submit($)) }
      world.during = { call: `write ${paused()}`, run: () => void (world.during = enter) }

      await looks($, world)
      await typed

      expect(world.prompts.map(prompt => prompt.from)).toEqual(['plugin', 'composer'])
      expect(world.changes).toContain(`remove ${paused()}`)
      expect(world.record(paused()).cause).toBe('switch')
      if (before) expect(world.record(paused()).at).toBe(JSON.parse(before).at)
    })
  }

  test('ends its pause with a prompt that comes after the notice', async ($, on) => {
    const world = heldUp(on)
    await looks($, world)

    await submit($)

    expect(world.text(paused())).toBe(undefined)
  })

  test('of a /clear is not paused by a notice of the old session that was on its way', async ($, on) => {
    const world = heldUp(on)
    const prompt = held()
    world.during = { call: 'prompt', run: prompt.run }
    await looks($, world)
    await end($, 'clear')
    world.session = 's2'
    world.disk.delete(REQUEST)

    prompt.answer()
    await world.clock.advance(0)

    expect(world.text(paused('s2'))).toBe(undefined)
    expect(world.changes).not.toContain(`write ${paused('s2')}`)
  })

  test('that is cleared while its pause is written again keeps none', async ($, on) => {
    const world = heldUp(on)
    const clear = async () => {
      await end($, 'clear')
      world.session = 's2'
      world.disk.delete(REQUEST)
    }
    const typed = async () => {
      await submit($)
      world.during = { call: `write ${paused()}`, run: clear }
    }
    world.during = { call: 'prompt', run: typed }

    await looks($, world)

    expect(world.during).toBe(undefined)
    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
    expect(world.text(paused())).toBe(undefined)
    expect(world.text(paused('s2'))).toBe(undefined)
  })

  test('of a /clear is woken once, though the prompt of the old session is refused after that', async ($, on) => {
    const world = heldUp(on)
    const prompt = held()
    world.during = { call: 'prompt', run: prompt.run }
    await looks($, world)
    await end($, 'clear')
    world.session = 's2'
    await world.clock.advance(15_000)
    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])

    world.dropReason = 'held back'
    prompt.answer()
    await world.clock.advance(0)
    world.dropReason = undefined
    await world.clock.advance(60_000)

    // The new session's one, and the refused one of the old session.
    expect(continued(world)).toHaveLength(2)
    expect(world.text(paused())).toBe(undefined)
    expect(world.record(paused('s2')).cause).toBe('switch')
  })

  test('is never woken for a limit', async ($, on) => {
    const world = heldUp(on)
    world.disk.delete(REQUEST)
    world.rateLimits = [fiveHour(99), weekly(99)]

    await looks($, world, 4)

    expect(world.prompts).toEqual([])
    expect(world.changes).toEqual([])
    expect((await notices($))[0]?.startsWith(LIMIT_MARK)).toBe(true)
  })

  test('whose request goes away during the look is not woken for the limit', async ($, on) => {
    const world = heldUp(on)
    world.rateLimits = [fiveHour(96)]
    world.during = { call: `read ${status()}`, run: () => void world.disk.delete(REQUEST) }

    await looks($, world, 4)

    expect(world.during).toBe(undefined)
    expect(world.prompts).toEqual([])
    expect(world.toasts).toEqual([])
    expect(world.changes).toEqual([])
    // The limit was not used up.
    expect((await notices($))[0]?.startsWith(LIMIT_MARK)).toBe(true)
  })

  test('with a continue ticket is continued, and not woken in that look', async ($, on) => {
    const world = heldUp(on, { [paused()]: pausedText() })
    await start($)
    world.put(ticket(), ticketText())

    await world.clock.advance(15_000)

    expect(continued(world)).toEqual([continueText('the Claude app now uses another account')])
    expect(world.text(paused())).toBe(undefined)
  })

  test('is sent one notice while a look is still under way, also over many ticks', async ($, on) => {
    const world = heldUp(on)
    const look = held()
    world.during = { call: `read ${status()}`, run: look.run }

    await looks($, world, 4)
    expect(world.calls.filter(one => one === `read ${REQUEST}`)).toHaveLength(1)
    look.answer()
    await world.clock.advance(60_000)

    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
  })

  test('is looked at after a /clear, though a look of the old session is still under way', async ($, on) => {
    const world = heldUp(on)
    const look = held()
    world.during = { call: `read ${status()}`, run: look.run }
    await looks($, world)
    await end($, 'clear')
    world.session = 's2'

    await world.clock.advance(15_000)

    expect(continued(world)).toEqual([woken(MAIN_SWITCH)])
    expect(world.record(paused('s2')).session_id).toBe('s2')
    look.answer()
    await world.clock.settle()
    expect(continued(world)).toHaveLength(1)
  })

  test('does not hold up the looks while its prompt waits to start', async ($, on) => {
    const world = heldUp(on)
    const prompt = held()
    world.during = { call: 'prompt', run: prompt.run }
    await looks($, world)
    const calls = world.calls.length

    await world.clock.advance(60_000)

    expect(world.calls.slice(calls).filter(one => one === `read ${REQUEST}`)).toHaveLength(4)
    prompt.answer()
    await world.clock.settle()
    expect(continued(world)).toHaveLength(1)
  })

  const own = ($: Engine, text: string) =>
    $.prompt.submit({ text, wait: false, origin: { kind: 'plugin', name: 'worklog-guard' } } as never)

  for (const [name, notice, files] of [
    ['full', MAIN_SWITCH, {}],
    ['short', MAIN_SHORT, { [paused()]: limitPause() }],
  ] as const) {
    test(`lets its own ${name} notice through the prompt hook, over the pause, with no second one`, async ($, on) => {
      const world = heldUp(on, files)
      await looks($, world)
      expect(continued(world)).toEqual([woken(notice)])
      const pause = world.text(paused())
      // A newer request: the hook must not claim for a prompt that is a notice itself.
      world.put(REQUEST, request('r2'))

      const result = await own($, woken(notice))

      expect(result.drop).toBe(undefined)
      expect(world.prompts[1]?.context).toBe(undefined)
      expect(world.text(paused())).toBe(pause)
    })
  }

  test('still drops its own continue prompt once a new pause stands', async ($, on) => {
    const world = heldUp(on)
    await looks($, world)

    const result = await own($, continueText('the usage limit has reset'))

    expect(result.drop).toBeDefined()
    expect(continued(world)).toHaveLength(1)
  })
})
