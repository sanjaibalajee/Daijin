// Telling phones what friends did, as plain steps over a small interface
// (tested in tests/functions/push.test.mjs).
//
// What is due, for whom, and whether it is still so is the database's to say
// (claim_pushes in migration 16). Here it becomes one sentence and goes out.
// The sentences are those of FriendNotices.swift: who, and what kind of thing.
// Never a place, nor a word of what somebody wrote: anyone near a locked
// iPhone can read them.

import type { Notice, Outcome, Phone } from '../_shared/apns.ts'

export interface Due {
  ids: number[]
  kind: string
  count: number
  /** How many different people did it. */
  people: number
  /** The first three of them. */
  names: string[]
  /** Only when it is one thing. */
  about: string | null
  tokens: Phone[]
}

export interface PushBackend {
  claim(): Promise<Due[]>
  finish(sent: number[], dead: string[]): Promise<void>
}

export interface PushResult {
  sent: number
  dead: number
  later: number
  refused: number
}

/** For one person, and for several. */
const WORDS: Record<string, [one: string, more: string]> = {
  request: ['wants to be friends', 'want to be friends'],
  paw: ['left a paw', 'left a paw'],
  want: ['wants to go where you went', 'want to go where you went'],
  plan_asked: ['asked you to a plan', 'asked you to plans'],
  plan_in: ['is in', 'are in'],
  plan_out: ['can’t make it', 'can’t make it'],
  plan_settled: ['settled the plan', 'settled your plans'],
  plan_cancelled: ['called off the plan', 'called off plans'],
  plan_line: ['wrote in the plan', 'wrote in the plan'],
  note: ['left you a note', 'left you notes'],
  note_thanked: ['read your note', 'read your notes'],
  reply: ['replied', 'replied'],
  visit: ['was somewhere to eat', 'were somewhere to eat'],
}

function firstName(name: string): string {
  return name.trim().split(/\s+/)[0] || 'A friend'
}

/** "Asha", "Asha and Ravi", "Asha, Ravi and Nila", "Asha and 9 others". */
function who(names: string[], people: number): string {
  const first = names.map(firstName)
  if (first.length === 0) return people > 1 ? `${people} friends` : 'A friend'
  if (people <= 1) return first[0]
  if (people > first.length || first.length > 3) return `${first[0]} and ${people - 1} others`
  return `${first.slice(0, -1).join(', ')} and ${first[first.length - 1]}`
}

/** Null for a kind this version doesn't know. */
export function sentence(due: Due): string | null {
  const names = who(due.names, due.people)
  if (due.kind === 'friend') return `You and ${names} are friends`
  const words = WORDS[due.kind]
  return words === undefined ? null : `${names} ${words[due.people > 1 ? 1 : 0]}`
}

export function notice(due: Due): Notice | null {
  const body = sentence(due)
  if (body === null) return null
  // Several of one kind open the list they are in. Visits are the feed itself.
  const list = due.kind === 'request' ? 'ask.' : due.kind === 'visit' ? null : 'activity'
  return {
    body,
    about: due.about ?? list,
    // The newest line of a kind would hide the one before it, unless it says
    // more: only what comes in crowds is replaced.
    replaces: ['paw', 'want', 'visit'].includes(due.kind) ? `friends-${due.kind}` : null,
  }
}

const AT_ONCE = 8

/** Sends all that is due. What couldn't be sent stays claimed and comes again in five minutes. */
export async function sendDue(
  backend: PushBackend,
  send: (phone: Phone, notice: Notice) => Promise<Outcome>,
): Promise<PushResult> {
  const result: PushResult = { sent: 0, dead: 0, later: 0, refused: 0 }
  const waiting = await backend.claim()
  while (waiting.length > 0) {
    const part = waiting.splice(0, AT_ONCE)
    const done: number[] = []
    const dead: string[] = []
    await Promise.all(part.map(async (due) => {
      const told = notice(due)
      const outcomes: Outcome[] = told === null ? [] : await Promise.all(due.tokens.map((phone) => send(phone, told)))
      outcomes.forEach((outcome, index) => {
        result[outcome] += 1
        if (outcome === 'dead') dead.push(due.tokens[index].token)
      })
      // One phone that has it is enough: again would show it there twice.
      // What Apple refuses is our mistake, so it gets its five tries as well.
      const isOpen = outcomes.includes('later') || outcomes.includes('refused')
      if (outcomes.includes('sent') || !isOpen) done.push(...due.ids)
    }))
    // After each part, so that a function stopped halfway repeats little.
    if (done.length > 0 || dead.length > 0) await backend.finish(done, dead)
  }
  return result
}
