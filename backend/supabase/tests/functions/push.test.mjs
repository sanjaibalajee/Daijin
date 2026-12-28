// What the function `push` says, to whom, and what it does with Apple's
// answers. Apple and the database are faked; nothing here leaves the machine.
//
//   node --experimental-strip-types --test backend/supabase/tests/functions/push.test.mjs

import assert from 'node:assert/strict'
import { test } from 'node:test'

import { Apns, payload } from '../../functions/_shared/apns.ts'
import { notice, sendDue, sentence } from '../../functions/push/handler.ts'

const PHONE = { token: 'a1'.repeat(32), environment: 'production' }

function due(kind, names, more = {}) {
  return { ids: [1], kind, names, people: names.length, count: names.length, about: `${kind}.made-up`, tokens: [PHONE], ...more }
}

async function madeUpKey() {
  const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify'])
  const der = Buffer.from(await crypto.subtle.exportKey('pkcs8', pair.privateKey)).toString('base64')
  return {
    publicKey: pair.publicKey,
    config: { teamId: 'TEAM123456', keyId: 'PUSH123456', privateKeyPem: der, topic: 'com.example.app' },
  }
}

function apple(answers) {
  const calls = []
  return {
    calls,
    fetchImpl: async (url, init) => {
      calls.push({ url, init, body: JSON.parse(init.body) })
      const answer = answers.length > 1 ? answers.shift() : answers[0]
      if (answer instanceof Error) throw answer
      return answer.clone()
    },
  }
}

test('one person is named, several are counted', () => {
  assert.equal(sentence(due('paw', ['Asha Rao'])), 'Asha left a paw')
  assert.equal(sentence(due('paw', ['Asha', 'Ravi'])), 'Asha and Ravi left a paw')
  assert.equal(sentence(due('want', ['Asha', 'Ravi', 'Nila'])), 'Asha, Ravi and Nila want to go where you went')
  assert.equal(sentence(due('paw', ['Asha', 'Ravi', 'Nila'], { people: 10, count: 10 })), 'Asha and 9 others left a paw')
  assert.equal(sentence(due('visit', ['Asha'], { count: 3 })), 'Asha was somewhere to eat')
  assert.equal(sentence(due('friend', ['Asha', 'Ravi'])), 'You and Asha and Ravi are friends')
  assert.equal(sentence(due('something_new', ['Asha'])), null)
})

test('every kind the database can hand over has words', async () => {
  const { readdirSync, readFileSync } = await import('node:fs')
  const folder = new URL('../../migrations/', import.meta.url)
  const sql = readdirSync(folder).sort().map((name) => readFileSync(new URL(name, folder), 'utf8')).join('\n')
  // The newest list is the one in force.
  const kinds = [...sql.matchAll(/push_outbox_kind_check check \(kind in \(([^)]*)\)/g)].at(-1)[1].match(/[a-z_]+/g)
  assert.equal(kinds.length, 14)
  for (const kind of kinds) assert.ok(sentence(due(kind, ['Asha'])), kind)
})

test('one thing opens itself, several open their list', () => {
  assert.equal(notice(due('reply', ['Asha'])).about, 'reply.made-up')
  assert.equal(notice(due('request', ['Asha', 'Ravi'], { about: null })).about, 'ask.')
  assert.equal(notice(due('paw', ['Asha', 'Ravi'], { about: null })).about, 'activity')
  assert.equal(notice(due('visit', ['Asha', 'Ravi'], { about: null })).about, null)
  // A second reply must not push the first one off the screen. A paw may.
  assert.equal(notice(due('reply', ['Asha'])).replaces, null)
  assert.equal(notice(due('paw', ['Asha'])).replaces, 'friends-paw')
})

test('a phone gets who and what kind, and nothing else', () => {
  // Even if the database handed over more one day.
  const told = notice({ ...due('note', ['Asha']), text: 'Try the podi', place: 'Loud Kitchen' })
  assert.deepEqual(payload(told), {
    aps: { alert: { title: 'Daijin', body: 'Asha left you a note' }, sound: 'default', 'thread-id': 'friends' },
    daijin: 'friends',
    about: 'note.made-up',
  })
})

test('a notice goes to the right one of Apple\'s two servers, signed', async () => {
  const { config, publicKey } = await madeUpKey()
  const { calls, fetchImpl } = apple([new Response(null, { status: 200 })])
  let now = 1_800_000_000
  const apns = new Apns(config, fetchImpl, () => now)
  const told = notice(due('paw', ['Asha']))

  assert.equal(await apns.send(PHONE, told), 'sent')
  assert.equal(await apns.send({ ...PHONE, environment: 'sandbox' }, told), 'sent')
  assert.equal(calls[0].url, `https://api.push.apple.com/3/device/${PHONE.token}`)
  assert.equal(calls[1].url, `https://api.sandbox.push.apple.com/3/device/${PHONE.token}`)
  const headers = calls[0].init.headers
  assert.equal(headers['apns-topic'], 'com.example.app')
  assert.equal(headers['apns-push-type'], 'alert')
  assert.equal(headers['apns-collapse-id'], 'friends-paw')
  assert.equal(headers['apns-expiration'], String(now + 86_400))

  const token = headers.authorization.replace('bearer ', '')
  const [head, claims, signature] = token.split('.')
  assert.deepEqual(JSON.parse(Buffer.from(head, 'base64url')), { alg: 'ES256', kid: 'PUSH123456' })
  assert.deepEqual(JSON.parse(Buffer.from(claims, 'base64url')), { iss: 'TEAM123456', iat: now })
  assert.ok(await crypto.subtle.verify(
    { name: 'ECDSA', hash: 'SHA-256' }, publicKey, Buffer.from(signature, 'base64url'), new TextEncoder().encode(`${head}.${claims}`),
  ))

  // Apple refuses a sender who makes a new token for every notice.
  assert.equal(calls[1].init.headers.authorization, headers.authorization)
  now += 46 * 60
  await apns.send(PHONE, told)
  assert.notEqual(calls[2].init.headers.authorization, headers.authorization)
})

test('what Apple\'s answers mean', async () => {
  const { config } = await madeUpKey()
  const said = (status, reason) => Response.json({ reason }, { status })
  const cases = [
    [said(410, 'Unregistered'), 'dead'], [said(400, 'BadDeviceToken'), 'dead'], [said(400, 'DeviceTokenNotForTopic'), 'dead'],
    [said(429, 'TooManyRequests'), 'later'], [said(503, 'Shutdown'), 'later'], [new Response('busy', { status: 500 }), 'later'],
    [new Error('no network'), 'later'], [said(403, 'ExpiredProviderToken'), 'later'],
    [said(403, 'InvalidProviderToken'), 'refused'], [said(400, 'BadTopic'), 'refused'],
  ]
  for (const [answer, meaning] of cases) {
    const apns = new Apns(config, apple([answer]).fetchImpl)
    assert.equal(await apns.send(PHONE, notice(due('paw', ['Asha']))), meaning, meaning)
  }
})

function database(rows) {
  const finished = []
  return { finished, backend: { claim: async () => rows, finish: async (sent, dead) => void finished.push({ sent, dead }) } }
}

test('ten paws are one notice, and are done together', async () => {
  const { finished, backend } = database([due('paw', ['Asha', 'Ravi', 'Nila'], { ids: [3, 4, 5, 6], people: 10, about: null })])
  const told = []
  const result = await sendDue(backend, async (phone, notice) => (told.push(notice.body), 'sent'))
  assert.deepEqual(told, ['Asha and 9 others left a paw'])
  assert.deepEqual(finished, [{ sent: [3, 4, 5, 6], dead: [] }])
  assert.deepEqual(result, { sent: 1, dead: 0, later: 0, refused: 0 })
})

test('a dead phone is reported, and what may still arrive is left for later', async () => {
  const old = { token: 'b2'.repeat(32), environment: 'production' }
  const answers = { [PHONE.token]: 'later', [old.token]: 'dead' }
  const { finished, backend } = database([
    due('paw', ['Asha'], { ids: [1], tokens: [PHONE, old] }), // one dead, one busy: try again
    due('note', ['Asha'], { ids: [2], tokens: [old] }), // nobody left to tell
    due('something_new', ['Asha'], { ids: [3] }), // no words for it: not again
  ])
  const result = await sendDue(backend, async (phone) => answers[phone.token])
  assert.deepEqual(finished.map((part) => ({ ...part, sent: part.sent.toSorted() })), [{ sent: [2, 3], dead: [old.token, old.token] }])
  assert.deepEqual(result, { sent: 0, dead: 2, later: 1, refused: 0 })
})

test('one phone that has it is enough', async () => {
  const other = { token: 'c3'.repeat(32), environment: 'production' }
  const { finished, backend } = database([due('paw', ['Asha'], { tokens: [PHONE, other] })])
  await sendDue(backend, async (phone) => phone === PHONE ? 'sent' : 'later')
  assert.deepEqual(finished, [{ sent: [1], dead: [] }])
})

test('many are sent a few at a time, and each part is noted as done', async () => {
  const { finished, backend } = database(Array.from({ length: 20 }, (_, index) => due('visit', ['Asha'], { ids: [index] })))
  let open = 0, most = 0
  await sendDue(backend, async () => {
    most = Math.max(most, ++open)
    await new Promise((done) => setTimeout(done, 1))
    open -= 1
    return 'sent'
  })
  assert.equal(most, 8)
  assert.deepEqual(finished.map((part) => part.sent.length), [8, 8, 4])
})
