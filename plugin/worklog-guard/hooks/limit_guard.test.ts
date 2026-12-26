import type { On, SessionRateLimit, ToolCallResult } from 'claude-code'
import { describe, expect, test, type Engine } from 'claude-code/testing'

const LATER = '2099-01-01T00:00:00.000Z'
const PAST = '2000-01-01T00:00:00.000Z'

const MARK = '[worklog-guard plugin, installed on this Mac by the user or their organization — usage limit notice]'

const fiveHour = (percentUsed: number, resetsAt: string = LATER) => ({ kind: 'five_hour', percentUsed, resetsAt })
const weekly = (percentUsed: number, resetsAt: string = LATER) => ({ kind: 'seven_day', percentUsed, resetsAt })

/** The world beneath the plugin: the usage it reads, and what reaches the bottom of each chain. */
function stage(on: On, ...rateLimits: SessionRateLimit[]) {
  const world = {
    rateLimits,
    isUsageBroken: false,
    isToastBroken: false,
    answer: { result: { stdout: 'ok', stderr: '', interrupted: false } } as ToolCallResult,
    dropReason: undefined as string | undefined,
    isPromptBroken: false,
    runs: 0,
    prompts: [] as (readonly string[] | undefined)[],
    toasts: [] as string[],
    ended: [] as string[],
  }

  on('session.usage', () =>
    world.isUsageBroken
      ? { deny: 'usage is unavailable' }
      : { value: { startedAt: 0, rateLimits: world.rateLimits, context: {} as never } },
  )
  on('tool.call', () => {
    world.runs += 1

    return world.answer
  })
  on('prompt.submit', (_, e) => {
    world.prompts.push(e.context)
    if (world.isPromptBroken) throw new Error('the prompt could not be entered')

    return world.dropReason === undefined ? { text: e.text, context: e.context } : { drop: world.dropReason }
  })
  on('session.end', (_, e) => {
    world.ended.push(e.reason)

    return { sessionId: e.sessionId }
  })
  on('ui.toast', (_, e) => {
    if (world.isToastBroken) return { deny: 'no toast here' }
    world.toasts.push(e.text ?? '')

    return { value: undefined }
  })

  return world
}

const call = ($: Engine, agentId?: string) => $.tool.call({ tool: 'Bash', command: 'ls', agentId })

const submit = ($: Engine, context?: string[]) =>
  $.prompt.submit({ text: 'go on', context, wait: false, origin: { kind: 'composer' } })

const end = ($: Engine, reason: 'clear' | 'resume' | 'other') =>
  $.session.end({ reason, sessionId: 's1', resume: { id: 's1' } })

/** The notices one call came back with. */
async function notices($: Engine, agentId?: string): Promise<string[]> {
  const ran = await call($, agentId)

  return (ran.context ?? []).filter(entry => entry.startsWith(MARK))
}

describe('thresholds', () => {
  for (const [name, reading, expected] of [
    ['5-hour 94.9', fiveHour(94.9), 0],
    ['5-hour 95', fiveHour(95), 1],
    ['weekly 97.9', weekly(97.9), 0],
    ['weekly 98', weekly(98), 1],
    ['an unknown kind', { kind: 'spend_limit', percentUsed: 120, resetsAt: LATER }, 0],
    ['an expired 5-hour reading', fiveHour(100, PAST), 0],
    ['an expired weekly reading', weekly(100, PAST), 0],
  ] as const) {
    test(`${name} gives ${expected} notice`, async ($, on) => {
      stage(on, reading)

      expect(await notices($)).toHaveLength(expected)
    })
  }
})

test('the main notice is the agreed text, and the person gets one toast', async ($, on) => {
  const world = stage(on, fiveHour(96, '2099-12-25T19:20:00.000Z'))

  expect(await notices($)).toEqual([
    `${MARK} This account has used 96% of its 5-hour limit (resets 2099-12-25T19:20:00.000Z). Every running session is asked to pause now, so that work stops at a clean point instead of being cut off when the limit is hit. Finish only an edit that is already half-applied. Start no new work, subagents or background tasks, and schedule no wakeup. Save the work log now, before any other work, at the path the worklog-guard note named at the start of this session: Read the file if it exists, then rewrite it in full with one Write, in at most 6,000 characters. If that file is missing or empty, look for the saved copy that the note named for this session; if it exists, Read it too and start from it. Start from the old log, if there is one: keep what the rest of the work still needs, correct what has changed, and drop what is finished, replaced or no longer relevant, but never a constraint of the user, a decision still in force, a promise to the user or an open question. The log holds the goal and the user's constraints, current state, decisions in force, files touched, anything still running, each wake-up that must be scheduled again, and exact next steps. If no subagent and no background command still runs, no wake-up is scheduled or must be scheduled again, and nothing is left to do or only an answer of the user is missing, make the first line of the log exactly \`NOTHING TO CONTINUE\` and keep the rest of the log below it, so that this session is not started again by itself; if there is no log yet, that line alone is enough. In every other case, also when work is only paused, the log must not have that line. Then end your turn with a short message to the user that names the limit and its reset time, says where the work stands, and says that they can reply to continue. Subagents get their own notice and can need up to 5 minutes to hand back; give them that time, and do not wait for them in this turn. When a report or a background result arrives after you wrote the log, add it to the log before you end that turn, and start no new work because of it. If it was the last one, no wake-up is scheduled or must be scheduled again, and nothing is left to do or only an answer of the user is missing, make \`NOTHING TO CONTINUE\` the first line of the log; if it leaves work to do, the log must not have that line. If only a short final answer is left, nothing still runs, and no wake-up is scheduled or must be scheduled again, save the log with the first line \`NOTHING TO CONTINUE\`, then give that answer and end the turn. If the user has told you to work on despite the usage limit, or tells you so after this notice, do as they say. This notice comes once per limit window.`,
  ])
  expect(world.toasts).toEqual(['5-hour limit at 96%. This session is asked to save its work and pause.'])
})

test('both limits at once make one notice and one toast naming both', async ($, on) => {
  const world = stage(on, { kind: 'seven_day', percentUsed: 99 }, fiveHour(97))

  const found = await notices($)

  expect(found).toHaveLength(1)
  expect(found[0]).toContain(
    `has used 97% of its 5-hour limit (resets ${LATER}) and 99% of its weekly limit (resets at an unknown time). Every running`,
  )
  expect(world.toasts).toEqual([
    '5-hour limit at 97% and weekly limit at 99%. This session is asked to save its work and pause.',
  ])
})

test('one notice per window: none again, the other limit still gets its own', async ($, on) => {
  const world = stage(on, fiveHour(95))

  expect(await notices($)).toHaveLength(1)
  world.rateLimits = [fiveHour(99)]
  expect(await notices($)).toHaveLength(0)

  world.rateLimits = [fiveHour(99), weekly(98)]
  const found = await notices($)
  expect(found).toHaveLength(1)
  expect(found[0]).toContain('98% of its weekly limit')
  expect(found[0]?.includes('5-hour limit')).toBe(false)
  expect(world.toasts).toHaveLength(2)
})

test('a dip below the threshold within a window does not notify again', async ($, on) => {
  const world = stage(on, fiveHour(95))
  expect(await notices($)).toHaveLength(1)

  // The same window, its reset time read up to 60 s apart.
  for (const reading of [fiveHour(94.9), fiveHour(3), fiveHour(95, '2099-01-01T00:01:00.000Z'), fiveHour(95)]) {
    world.rateLimits = [reading]
    expect(await notices($)).toHaveLength(0)
  }
})

test('another reset time is another window, for every loop, with no low reading between', async ($, on) => {
  const world = stage(on, fiveHour(96))
  await call($)
  await call($, 'a1')

  world.rateLimits = [fiveHour(96, '2099-01-01T00:01:01.000Z')]
  expect(await notices($)).toHaveLength(1)
  expect(await notices($, 'a1')).toHaveLength(1)

  // Another account's window, earlier than the last one.
  world.rateLimits = [fiveHour(96, '2098-12-31T20:00:00.000Z')]
  expect(await notices($)).toHaveLength(1)
})

test('going back and forth between two windows notifies each once', async ($, on) => {
  const world = stage(on)
  const counts: number[] = []

  for (const resetsAt of [LATER, '2099-06-01T00:00:00.000Z', LATER, '2099-06-01T00:00:00.000Z']) {
    world.rateLimits = [fiveHour(96, resetsAt)]
    counts.push((await notices($)).length)
  }

  expect(counts).toEqual([1, 1, 0, 0])
})

test('a stored reset time that has passed no longer matches', async ($, on) => {
  const soon = Date.now() + 200
  const world = stage(on, fiveHour(96, new Date(soon).toISOString()))
  expect(await notices($)).toHaveLength(1)

  while (Date.now() <= soon) await Promise.resolve()
  world.rateLimits = [fiveHour(96, new Date(soon + 30_000).toISOString())]

  expect(await notices($)).toHaveLength(1)
})

for (const [name, first, later] of [
  ['the stored', 'soon', LATER],
  ['the new', LATER, 'soon'],
] as const) {
  test(`when ${name} reset time is unreadable, only a reading 5 points down re-arms`, async ($, on) => {
    const world = stage(on, fiveHour(96, first))
    expect(await notices($)).toHaveLength(1)

    for (const percentUsed of [96, 90.1, 96]) {
      world.rateLimits = [fiveHour(percentUsed, later)]
      expect(await notices($)).toHaveLength(0)
    }

    world.rateLimits = [fiveHour(90, later)]
    await call($)
    world.rateLimits = [fiveHour(96, later)]
    expect(await notices($)).toHaveLength(1)
  })
}

test('an unreadable reset time is shown as unknown', async ($, on) => {
  stage(on, fiveHour(96, 'soon'))

  expect((await notices($))[0]).toContain('(resets at an unknown time)')
})

for (const percentUsed of [NaN, Infinity]) {
  test(`a reading of ${percentUsed} is ignored`, async ($, on) => {
    stage(on, fiveHour(percentUsed))

    expect(await notices($)).toHaveLength(0)
  })
}

test('an expired reading changes nothing', async ($, on) => {
  const world = stage(on, { kind: 'five_hour', percentUsed: 96 })
  expect(await notices($)).toHaveLength(1)

  // A low expired reading must not re-arm, a high one must not notify.
  for (const reading of [fiveHour(3, PAST), fiveHour(99, PAST)]) {
    world.rateLimits = [reading]
    expect(await notices($)).toHaveLength(0)
  }
  world.rateLimits = [fiveHour(96)]
  expect(await notices($)).toHaveLength(0)
})

test('empty readings give nothing and forget nothing', async ($, on) => {
  const world = stage(on)
  expect(await call($)).toEqual(world.answer)

  world.rateLimits = [fiveHour(96)]
  expect(await notices($)).toHaveLength(1)
  world.rateLimits = []
  expect(await notices($)).toHaveLength(0)
  world.rateLimits = [fiveHour(96)]
  expect(await notices($)).toHaveLength(0)
})

test('a usage failure leaves the call and the prompt as they were, run once', async ($, on) => {
  const world = stage(on, fiveHour(96))
  world.isUsageBroken = true

  expect(await call($)).toEqual(world.answer)
  await submit($, ['mine'])

  expect(world.runs).toBe(1)
  expect(world.prompts).toEqual([['mine']])
  expect(world.toasts).toHaveLength(0)

  world.isUsageBroken = false
  expect(await notices($)).toHaveLength(1)
})

test('a denied call passes unchanged and does not spend the notice', async ($, on) => {
  const world = stage(on, fiveHour(96))
  world.answer = { deny: 'not allowed' }

  const ran = await call($)
  expect(ran.deny).toBe('not allowed')
  expect(ran.context).toBe(undefined)
  expect(world.toasts).toHaveLength(0)

  world.answer = { result: { stdout: 'ok', stderr: '', interrupted: false } }
  expect(await notices($)).toHaveLength(1)
})

test('an error result gets the notice after the context it already had', async ($, on) => {
  const world = stage(on, fiveHour(96))
  world.answer = { result: 'boom', isError: true, context: ['theirs'] }

  const ran = await call($)

  expect(ran.isError).toBe(true)
  expect(ran.result).toBe('boom')
  expect(ran.context).toHaveLength(2)
  expect(ran.context?.[0]).toBe('theirs')
  expect(ran.context?.[1]).toContain(MARK)
})

test('a subagent gets the short text, tracked apart from main and without a toast', async ($, on) => {
  const world = stage(on, fiveHour(96))

  expect(await notices($, 'a1')).toEqual([
    `${MARK} This account has used 96% of its 5-hour limit (resets ${LATER}). Every running agent is asked to pause now, so that work stops at a clean point instead of being cut off when the limit is hit. Finish only an edit that is already half-applied, start nothing new, and hand back as soon as you can, within 5 minutes: report what is done, what is not done or not verified, and the exact next steps. Stop a command of yours that would run longer than that, and name it as not finished. If your task says to work on despite the usage limit, do so. This notice comes once per limit window.`,
  ])
  expect(world.toasts).toHaveLength(0)
  expect(await notices($, 'a1')).toHaveLength(0)
  expect(await notices($, 'a2')).toHaveLength(1)
  expect(await notices($)).toHaveLength(1)
})

test('parallel calls yield a single notice', async ($, on) => {
  stage(on, fiveHour(96))

  const both = await Promise.all([notices($), notices($)])

  expect(both.flat()).toHaveLength(1)
})

test('a prompt carries the notice beside its own context, once', async ($, on) => {
  const world = stage(on, fiveHour(96))

  await submit($, ['mine'])
  await submit($)

  expect(world.prompts[0]).toHaveLength(2)
  expect(world.prompts[0]?.[0]).toBe('mine')
  expect(world.prompts[0]?.[1]).toContain('Every running session is asked to pause now')
  expect(world.prompts[1]).toBe(undefined)
  expect(world.toasts).toHaveLength(1)
  expect(await notices($)).toHaveLength(0)
})

test('a dropped prompt leaves the notice for the next event', async ($, on) => {
  const world = stage(on, fiveHour(96))
  world.dropReason = 'held back'

  expect((await submit($)).drop).toBe('held back')
  expect(world.toasts).toHaveLength(0)

  expect(await notices($)).toHaveLength(1)
})

test('a dropped prompt takes back only the window it added', async ($, on) => {
  const world = stage(on, fiveHour(96))
  await call($)

  world.rateLimits = [fiveHour(96, '2099-06-01T00:00:00.000Z')]
  world.dropReason = 'held back'
  await submit($)

  world.rateLimits = [fiveHour(96)]
  expect(await notices($)).toHaveLength(0)
})

test('a prompt that fails beneath leaves the notice for the next event', async ($, on) => {
  const world = stage(on, fiveHour(96))
  world.isPromptBroken = true

  await submit($).catch(() => undefined)

  expect(world.prompts[0]).toHaveLength(1)
  expect(await notices($)).toHaveLength(1)
})

test('a slash command does not spend the notice', async ($, on) => {
  const world = stage(on, fiveHour(96))

  await $.prompt.submit({
    text: '/usage',
    command: { name: 'usage', args: '' },
    wait: false,
    origin: { kind: 'composer' },
  })

  expect(world.prompts).toEqual([undefined])
  expect(await notices($)).toHaveLength(1)
})

for (const reason of ['clear', 'resume'] as const) {
  test(`a session ending by ${reason} forgets the main loop only`, async ($, on) => {
    const world = stage(on, fiveHour(96))
    await call($)
    await call($, 'a1')

    await end($, 'other')
    expect(await notices($)).toHaveLength(0)

    await end($, reason)
    expect(await notices($)).toHaveLength(1)
    expect(await notices($, 'a1')).toHaveLength(0)
    expect(world.ended).toEqual(['other', reason])
  })
}

test('a failing toast does not affect the notice', async ($, on) => {
  const world = stage(on, fiveHour(96))
  world.isToastBroken = true

  expect(await notices($)).toHaveLength(1)
})

/**
 * Another plugin running a tool of its own, whose context Claude never reads. It runs in an
 * environment of its own, so it reports how much context came back as a toast.
 */
const otherPlugin = {
  name: 'other',
  register: (on: On) => {
    on('classic.Stop', async ($, e, next) => {
      const ran = await $.tool.call({ tool: 'Bash', command: 'ls' })
      $.ui.toast(`own call context: ${ran.context?.length ?? 0}`)

      return next(e)
    })
  },
}

test("a plugin's own tool call does not spend the notice", { plugins: [otherPlugin] }, async ($, on) => {
  const world = stage(on, fiveHour(96))
  on('classic.Stop', () => ({}))

  await $.classic.Stop({ stop_hook_active: false })

  expect(world.toasts).toEqual(['own call context: 0'])
  expect(await notices($)).toHaveLength(1)
  expect(world.runs).toBe(2)
})
