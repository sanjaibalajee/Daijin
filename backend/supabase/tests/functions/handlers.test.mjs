// The parts of the Edge Functions that do not need Supabase, run with Node:
//
//   node --experimental-strip-types --test backend/supabase/tests/functions/
//
// Apple and the mail service are faked; nothing here leaves the machine.
// Keys, codes and tokens are generated or made up.

import assert from 'node:assert/strict'
import { readdirSync, readFileSync, statSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

import {
  AppleError,
  clientSecret,
  exchangeCode,
  revokeRefreshToken,
} from '../../functions/_shared/apple.ts'
import { sendMail } from '../../functions/_shared/mail.ts'
import { BadRequest, storeAppleToken } from '../../functions/apple-token/handler.ts'
import { deleteAccount } from '../../functions/delete-account/handler.ts'
import { sweep } from '../../functions/sweep/handler.ts'
import { isDaily, notifyReport, remindOfReports } from '../../functions/report-notify/handler.ts'

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..')

async function madeUpApple() {
  const pair = await crypto.subtle.generateKey(
    { name: 'ECDSA', namedCurve: 'P-256' },
    true,
    ['sign', 'verify'],
  )
  const der = Buffer.from(await crypto.subtle.exportKey('pkcs8', pair.privateKey))
  const lines = der.toString('base64').match(/.{1,64}/g).join('\n')
  const pem = ['-----BEGIN', 'PRIVATE KEY-----'].join(' ') + `\n${lines}\n` +
    ['-----END', 'PRIVATE KEY-----'].join(' ') + '\n'
  return {
    publicKey: pair.publicKey,
    config: {
      teamId: 'TEAM123456',
      keyId: 'KEY1234567',
      clientId: 'com.example.app',
      privateKeyPem: pem,
    },
  }
}

function part(token, index) {
  return JSON.parse(Buffer.from(token.split('.')[index], 'base64url').toString('utf8'))
}

function fakeFetch(answer) {
  const calls = []
  const fetchImpl = async (url, init) => {
    calls.push({ url, init, form: new URLSearchParams(typeof init?.body === 'string' ? init.body : '') })
    return typeof answer === 'function' ? answer(url, init) : answer
  }
  return { calls, fetchImpl }
}

test('the client secret is an ES256 token Apple can verify', async () => {
  const { config, publicKey } = await madeUpApple()
  const token = await clientSecret(config, 1_800_000_000)

  assert.deepEqual(part(token, 0), { alg: 'ES256', kid: 'KEY1234567' })
  assert.deepEqual(part(token, 1), {
    iss: 'TEAM123456',
    iat: 1_800_000_000,
    exp: 1_800_000_300,
    aud: 'https://appleid.apple.com',
    sub: 'com.example.app',
  })

  const [head, claims, signature] = token.split('.')
  const valid = await crypto.subtle.verify(
    { name: 'ECDSA', hash: 'SHA-256' },
    publicKey,
    Buffer.from(signature, 'base64url'),
    new TextEncoder().encode(`${head}.${claims}`),
  )
  assert.equal(valid, true)
})

test('a key pasted on one line with \\n still works', async () => {
  const { config } = await madeUpApple()
  const oneLine = { ...config, privateKeyPem: config.privateKeyPem.replace(/\n/g, '\\n') }
  assert.equal((await clientSecret(oneLine)).split('.').length, 3)
})

test('the code is exchanged at Apple for a refresh token', async () => {
  const { config } = await madeUpApple()
  const { calls, fetchImpl } = fakeFetch(Response.json({ refresh_token: 'made-up-refresh' }))

  assert.equal(await exchangeCode(config, 'made-up-code', fetchImpl), 'made-up-refresh')
  assert.equal(calls.length, 1)
  assert.equal(calls[0].url, 'https://appleid.apple.com/auth/token')
  assert.equal(calls[0].init.method, 'POST')
  assert.equal(calls[0].init.headers['content-type'], 'application/x-www-form-urlencoded')
  assert.equal(calls[0].form.get('client_id'), 'com.example.app')
  assert.equal(calls[0].form.get('code'), 'made-up-code')
  assert.equal(calls[0].form.get('grant_type'), 'authorization_code')
  assert.equal(calls[0].form.get('client_secret').split('.').length, 3)
})

test('a refused exchange names Apple\'s error and never the code', async () => {
  const { config } = await madeUpApple()
  const { fetchImpl } = fakeFetch(Response.json({ error: 'invalid_grant' }, { status: 400 }))

  await assert.rejects(exchangeCode(config, 'made-up-code', fetchImpl), (error) => {
    assert.ok(error instanceof AppleError)
    assert.equal(error.status, 400)
    assert.equal(error.code, 'invalid_grant')
    assert.ok(!error.message.includes('made-up-code'))
    return true
  })
})

test('an exchange without a refresh token is an error', async () => {
  const { config } = await madeUpApple()
  const { fetchImpl } = fakeFetch(Response.json({ access_token: 'x' }))
  await assert.rejects(exchangeCode(config, 'made-up-code', fetchImpl), AppleError)
})

test('revoking posts the refresh token to Apple', async () => {
  const { config } = await madeUpApple()
  const { calls, fetchImpl } = fakeFetch(new Response(null, { status: 200 }))

  await revokeRefreshToken(config, 'made-up-refresh', fetchImpl)
  assert.equal(calls[0].url, 'https://appleid.apple.com/auth/revoke')
  assert.equal(calls[0].form.get('token'), 'made-up-refresh')
  assert.equal(calls[0].form.get('token_type_hint'), 'refresh_token')
  assert.equal(calls[0].form.get('client_id'), 'com.example.app')
})

test('a refused revocation does not put the token in the error', async () => {
  const { config } = await madeUpApple()
  const { fetchImpl } = fakeFetch(Response.json({ error: 'invalid_client' }, { status: 400 }))
  await assert.rejects(revokeRefreshToken(config, 'made-up-refresh', fetchImpl), (error) => {
    assert.ok(!error.message.includes('made-up-refresh'))
    return true
  })
})

// What Apple answers, one after the other. A thrown one is a fault on the way.
function answersInTurn(...answers) {
  const waiting = [...answers]
  return fakeFetch(() => {
    const next = waiting.shift()
    if (next instanceof Error) throw next
    return next
  })
}

test('Apple is asked once more after a fault on the way or on its side', async () => {
  const { config } = await madeUpApple()
  for (const first of [new TypeError('connection reset'), new Response('busy', { status: 503 })]) {
    const { calls, fetchImpl } = answersInTurn(first, Response.json({ refresh_token: 'made-up-refresh' }))
    assert.equal(await exchangeCode(config, 'made-up-code', fetchImpl), 'made-up-refresh')
    assert.equal(calls.length, 2)
    assert.equal(calls[1].form.get('code'), 'made-up-code')
  }
  const { calls, fetchImpl } = answersInTurn(new Response(null, { status: 500 }), new Response(null, { status: 200 }))
  await revokeRefreshToken(config, 'made-up-refresh', fetchImpl)
  assert.equal(calls.length, 2)
})

test('Apple is asked twice and no more, and not again after a refusal', async () => {
  const { config } = await madeUpApple()
  const down = answersInTurn(new Response('busy', { status: 502 }), new Response('busy', { status: 502 }))
  await assert.rejects(revokeRefreshToken(config, 'made-up-refresh', down.fetchImpl), (error) => error instanceof AppleError && error.status === 502)
  assert.equal(down.calls.length, 2)

  const away = answersInTurn(new TypeError('made-up-refresh'), new TypeError('made-up-refresh'))
  await assert.rejects(revokeRefreshToken(config, 'made-up-refresh', away.fetchImpl), (error) => {
    assert.ok(error instanceof AppleError)
    assert.equal(error.message, 'apple_revoke_failed: 0 unreachable')
    return true
  })
  assert.equal(away.calls.length, 2)

  const no = answersInTurn(Response.json({ error: 'invalid_grant' }, { status: 400 }))
  await assert.rejects(exchangeCode(config, 'made-up-code', no.fetchImpl), AppleError)
  assert.equal(no.calls.length, 1)
})

// --- sweep -------------------------------------------------------------------

function fakeBucket(count, { isStuck = false } = {}) {
  let files = Array.from({ length: count }, (_, i) => `user-1/file-${i}.jpg`)
  const removed = []
  return {
    removed,
    left: () => files.length,
    backend: {
      unusedFiles: async (limit) => files.slice(0, limit),
      removeFiles: async (paths) => {
        removed.push(paths.length)
        if (!isStuck) files = files.filter((file) => !paths.includes(file))
      },
    },
  }
}

test('sweep removes unused files, a part at a time', async () => {
  const none = fakeBucket(0)
  assert.deepEqual(await sweep(none.backend), { removed: 0 })
  assert.deepEqual(none.removed, [])

  const many = fakeBucket(1200)
  assert.deepEqual(await sweep(many.backend), { removed: 1200 })
  assert.deepEqual(many.removed, [500, 500, 200])

  const exact = fakeBucket(500)
  assert.deepEqual(await sweep(exact.backend), { removed: 500 })

  const more = fakeBucket(10_001)
  assert.deepEqual(await sweep(more.backend), { removed: 10_000 })
  assert.equal(more.left(), 1)
})

test('sweep stops when files stay although they were removed', async () => {
  const stuck = fakeBucket(700, { isStuck: true })
  await assert.rejects(sweep(stuck.backend), /files_not_removed/)
  assert.deepEqual(stuck.removed, [500])

  await assert.rejects(
    sweep({ unusedFiles: async () => ['a'], removeFiles: async () => { throw new Error('file_remove_failed') } }),
    /file_remove_failed/,
  )
})

// --- apple-token -------------------------------------------------------------

test('apple-token stores what the exchange returns, for the caller only', async () => {
  const saved = []
  const result = await storeAppleToken(
    'user-1',
    { authorization_code: 'made-up-code' },
    { saveAppleToken: async (userId, token) => void saved.push([userId, token]) },
    async (code) => `refresh-for-${code}`,
  )
  assert.deepEqual(result, { stored: true })
  assert.deepEqual(saved, [['user-1', 'refresh-for-made-up-code']])
})

test('apple-token refuses a missing, empty or oversized code before calling Apple', async () => {
  for (const body of [null, {}, { authorization_code: '' }, { authorization_code: 7 }, { authorization_code: 'x'.repeat(2049) }]) {
    let called = false
    await assert.rejects(
      storeAppleToken('user-1', body, { saveAppleToken: async () => {} }, async () => {
        called = true
        return 'never'
      }),
      BadRequest,
    )
    assert.equal(called, false)
  }
})

// --- delete-account ----------------------------------------------------------

function fakeAccount({ token = 'made-up-refresh', fileCount = 0, lateFiles = 0, failOn = null } = {}) {
  const steps = []
  let remaining = Array.from({ length: fileCount }, (_, i) => `file-${i}.jpg`)
  const backend = {
    async appleToken() {
      steps.push('token')
      return token
    },
    async listFiles(userId, limit) {
      steps.push('list')
      return remaining.slice(0, limit)
    },
    async removeFiles(paths) {
      if (failOn === 'remove') throw new Error('file_remove_failed')
      steps.push(`remove ${paths.length}`)
      assert.ok(paths.every((path) => path.startsWith('user-1/')))
      remaining = remaining.slice(paths.length)
    },
    async deleteProfile(userId) {
      if (failOn === 'profile') throw new Error('profile_delete_failed')
      steps.push(`profile ${userId}`)
    },
    async deleteUser(userId) {
      if (failOn === 'user') throw new Error('user_delete_failed')
      steps.push(`delete ${userId}`)
      // A sign-in that was still valid slipped a file in before this step.
      remaining = remaining.concat(Array.from({ length: lateFiles }, (_, i) => `late-${i}.jpg`))
    },
    async purgeOrphanPlaces() {
      if (failOn === 'purge') throw new Error('purge_failed')
      steps.push('purge')
    },
  }
  return { backend, steps }
}

test('delete-account revokes at Apple, then removes the profile, the files and the user', async () => {
  const { backend, steps } = fakeAccount({ fileCount: 3 })
  const result = await deleteAccount('user-1', backend, async (token) => {
    assert.equal(token, 'made-up-refresh')
    steps.push('revoke')
  })
  assert.deepEqual(result, { deleted: true, apple: 'revoked', files: 3 })
  assert.deepEqual(steps, [
    'token', 'revoke', 'profile user-1', 'list', 'remove 3', 'list', 'delete user-1', 'list', 'purge',
  ])
})

test('delete-account closes uploads before it empties the folder, and looks again at the end', async () => {
  const { backend, steps } = fakeAccount({ fileCount: 1, lateFiles: 2 })
  const result = await deleteAccount('user-1', backend, async () => {})
  assert.equal(result.files, 3)
  assert.ok(steps.indexOf('profile user-1') < steps.indexOf('list'))
  assert.deepEqual(steps.slice(steps.indexOf('delete user-1')), ['delete user-1', 'list', 'remove 2', 'list', 'purge'])
})

test('delete-account stops if the profile cannot be removed', async () => {
  const { backend, steps } = fakeAccount({ fileCount: 2, failOn: 'profile' })
  await assert.rejects(deleteAccount('user-1', backend, async () => {}), /profile_delete_failed/)
  assert.ok(!steps.some((step) => step.startsWith('remove') || step.startsWith('delete')))
})

test('delete-account empties a folder larger than one page', async () => {
  const { backend, steps } = fakeAccount({ fileCount: 2500 })
  const result = await deleteAccount('user-1', backend, async () => {})
  assert.equal(result.files, 2500)
  assert.deepEqual(
    steps.filter((step) => step.startsWith('remove')),
    ['remove 1000', 'remove 1000', 'remove 500'],
  )
})

test('delete-account still deletes when Apple refuses, and says so', async () => {
  const { backend, steps } = fakeAccount()
  const logged = []
  const result = await deleteAccount(
    'user-1',
    backend,
    async () => {
      throw new AppleError('revoke', 400, 'invalid_client')
    },
    (message) => logged.push(message),
  )
  assert.equal(result.apple, 'failed')
  assert.ok(steps.includes('delete user-1'))
  assert.equal(logged.length, 1)
  assert.ok(!logged[0].includes('made-up-refresh'))
})

test('delete-account without a stored token or without Apple secrets', async () => {
  const none = fakeAccount({ token: null })
  assert.equal((await deleteAccount('user-1', none.backend, async () => assert.fail('no token to revoke'))).apple, 'no_token')

  const unset = fakeAccount()
  assert.equal((await deleteAccount('user-1', unset.backend, null)).apple, 'not_configured')
})

test('delete-account never deletes the user while files remain', async () => {
  const { backend, steps } = fakeAccount({ fileCount: 2, failOn: 'remove' })
  await assert.rejects(deleteAccount('user-1', backend, async () => {}), /file_remove_failed/)
  assert.ok(!steps.some((step) => step.startsWith('delete')))
})

test('delete-account reports a failed user deletion', async () => {
  const { backend } = fakeAccount({ failOn: 'user' })
  await assert.rejects(deleteAccount('user-1', backend, async () => {}), /user_delete_failed/)
})

test('delete-account succeeds even if the place clean-up fails', async () => {
  const { backend } = fakeAccount({ failOn: 'purge' })
  assert.equal((await deleteAccount('user-1', backend, async () => {})).deleted, true)
})

// --- report-notify -----------------------------------------------------------

const reportId = '0f0f0f0f-0000-4000-8000-00000000000a'
const visitId = '0f0f0f0f-0000-4000-8000-00000000000b'

function fakeReports(overrides = {}, { mailedToday = 0, waiting = 0 } = {}) {
  const marked = []
  const asked = []
  const backend = {
    async mailedSince(reporter, since) {
      asked.push({ reporter, since })
      return mailedToday
    },
    async waitingFrom(reporter, exceptId) {
      assert.equal(exceptId, reportId)
      return waiting
    },
    async report(id) {
      return id === reportId
        ? {
          id: reportId,
          reporter: 'reporter-1',
          target_type: 'visit',
          target_id: visitId,
          reason: 'Not a real place',
          evidence: 'Fake Cafe\nCome here',
          created_at: '2026-12-25T10:00:00+00:00',
          notified_at: null,
          ...overrides,
        }
        : null
    },
    async reporterCount() {
      return 3
    },
    async visitHidden() {
      return true
    },
    async markNotified(id) {
      marked.push(id)
    },
  }
  return { backend, marked, asked }
}

const insertEvent = { type: 'INSERT', schema: 'public', table: 'reports', record: { id: reportId, reason: 'FORGED TEXT' } }

test('report-notify mails the report as the database has it, then marks it', async () => {
  const { backend, marked } = fakeReports()
  const mails = []
  const outcome = await notifyReport(insertEvent, backend, async (subject, text) => void mails.push({ subject, text }))

  assert.equal(outcome, 'sent')
  assert.deepEqual(marked, [reportId])
  assert.equal(mails.length, 1)
  assert.match(mails[0].subject, /visit \(hidden\)/)
  assert.match(mails[0].text, /Not a real place/)
  assert.ok(mails[0].text.includes('What was reported, as it was then:\nFake Cafe\nCome here'))
  assert.match(mails[0].text, /Reporters: 3/)
  assert.ok(mails[0].text.includes(visitId))
  assert.ok(!mails[0].text.includes('FORGED TEXT'))
})

test('report-notify says where to find a private line, and never calls it hidden from everyone', async () => {
  for (const [kind, table] of [['note', 'left_notes'], ['reply', 'replies']]) {
    const { backend } = fakeReports({ target_type: kind })
    const mails = []
    assert.equal(await notifyReport(insertEvent, backend, async (subject, text) => void mails.push({ subject, text })), 'sent')
    assert.equal(mails[0].subject, `Daijin report: ${kind}`)
    assert.match(mails[0].text, /Hidden: {4}no/)
    assert.ok(mails[0].text.includes(`"${table}"`))
    assert.ok(mails[0].text.includes('private.suspend('))
    assert.ok(!mails[0].text.includes('visits.hidden_at'))
  }
})

test('report-notify names a line on a plan in words', async () => {
  const { backend } = fakeReports({ target_type: 'plan_line' })
  const mails = []
  assert.equal(await notifyReport(insertEvent, backend, async (subject, text) => void mails.push({ subject, text })), 'sent')
  assert.equal(mails[0].subject, 'Daijin report: line on a plan')
  assert.ok(mails[0].text.includes('A line on a plan was reported') && mails[0].text.includes('"plan_lines"'))
})

test('report-notify says nothing of evidence for a report that has none', async () => {
  const { backend } = fakeReports({ evidence: null })
  const mails = []
  await notifyReport(insertEvent, backend, async (subject, text) => void mails.push(text))
  assert.ok(!mails[0].includes('as it was then') && !mails[0].includes('\nnull'))
})

test('report-notify mails five times a day for each reporter and holds the rest', async () => {
  const noon = () => new Date('2026-12-25T12:00:00Z')
  const never = async () => assert.fail('must not mail')

  // A silly name in the morning doesn't hold back a threat in the evening.
  const fifth = fakeReports({}, { mailedToday: 4 })
  assert.equal(await notifyReport(insertEvent, fifth.backend, async () => {}, noon), 'sent')
  assert.deepEqual(fifth.marked, [reportId])

  const sixth = fakeReports({}, { mailedToday: 5 })
  assert.equal(await notifyReport(insertEvent, sixth.backend, never, noon), 'held')
  assert.deepEqual(sixth.marked, [])
  assert.deepEqual(sixth.asked, [{ reporter: 'reporter-1', since: '2026-12-24T12:00:00.000Z' }])

  const first = fakeReports({}, { waiting: 4 })
  const mails = []
  assert.equal(await notifyReport(insertEvent, first.backend, async (subject, text) => void mails.push(text), noon), 'sent')
  assert.match(mails[0], /Waiting:   4 more from the same person/)
  assert.ok(!mails[0].includes('reporter-1'))

  // A report whose reporter is gone has nobody to count against.
  const orphan = fakeReports({ reporter: null }, { mailedToday: 9 })
  assert.equal(await notifyReport(insertEvent, orphan.backend, async () => {}, noon), 'sent')
  assert.deepEqual(orphan.asked, [])
})

test('once a day report-notify lists what was never mailed, and nothing when there is nothing', async () => {
  assert.deepEqual([{ type: 'DAILY' }, insertEvent, null, {}].map(isDaily), [true, false, false, false])

  const mails = []
  const send = async (subject, text) => void mails.push({ subject, text })
  assert.equal(await remindOfReports({ waiting: async () => ({ count: 0, reports: [] }) }, send), 'nothing_waiting')
  assert.equal(mails.length, 0)

  const report = { id: reportId, target_type: 'note', created_at: '2026-12-25T10:00:00+00:00' }
  const backend = {
    async waiting(limit) {
      assert.equal(limit, 50)
      return { count: 52, reports: Array(50).fill(report) }
    },
  }
  assert.equal(await remindOfReports(backend, send), 'sent')
  assert.equal(mails[0].subject, 'Daijin reports waiting: 52')
  assert.ok(mails[0].text.includes(`note  ${reportId}`))
  assert.match(mails[0].text, /and 2 more/)
})

test('report-notify does not mail twice', async () => {
  const { backend, marked } = fakeReports({ notified_at: '2026-12-25T10:01:00+00:00' })
  const outcome = await notifyReport(insertEvent, backend, async () => assert.fail('already sent'))
  assert.equal(outcome, 'already_sent')
  assert.deepEqual(marked, [])
})

test('report-notify ignores anything that is not a new report', async () => {
  const { backend } = fakeReports()
  const never = async () => assert.fail('must not mail')
  for (const payload of [
    null,
    {},
    { ...insertEvent, type: 'UPDATE' },
    { ...insertEvent, table: 'visits' },
    { ...insertEvent, schema: 'private' },
    { ...insertEvent, record: { id: 'not-a-uuid' } },
  ]) {
    assert.equal(await notifyReport(payload, backend, never), 'not_a_report')
  }
  const unknown = { ...insertEvent, record: { id: '0f0f0f0f-0000-4000-8000-0000000000ff' } }
  assert.equal(await notifyReport(unknown, backend, never), 'not_found')
})

test('report-notify leaves the report unmarked when the mail fails', async () => {
  const { backend, marked } = fakeReports()
  await assert.rejects(
    notifyReport(insertEvent, backend, async () => {
      throw new Error('mail_failed: 500')
    }),
  )
  assert.deepEqual(marked, [])
})

test('mail goes to the mail service with the key in a header', async () => {
  const { calls, fetchImpl } = fakeFetch(Response.json({ id: 'x' }))
  await sendMail(
    { apiKey: 'made-up-key', from: 'reports@example.test', to: 'owner@example.test', subject: 'S', text: 'T' },
    fetchImpl,
  )
  assert.equal(calls[0].url, 'https://api.resend.com/emails')
  assert.equal(calls[0].init.headers.authorization, 'Bearer made-up-key')
  assert.deepEqual(JSON.parse(calls[0].init.body), {
    from: 'reports@example.test',
    to: ['owner@example.test'],
    subject: 'S',
    text: 'T',
  })

  const refused = fakeFetch(new Response('no', { status: 401 }))
  await assert.rejects(sendMail({ apiKey: 'made-up-key', from: 'a', to: 'b', subject: 'S', text: 'T' }, refused.fetchImpl), (error) => {
    assert.ok(!error.message.includes('made-up-key'))
    return true
  })
})

// --- the repository ----------------------------------------------------------

function filesUnder(folder) {
  return readdirSync(folder).flatMap((name) => {
    const path = join(folder, name)
    return statSync(path).isDirectory() ? filesUnder(path) : [path]
  })
}

test('nothing under backend/supabase looks like a secret', () => {
  const patterns = [
    /-----BEGIN [A-Z ]*PRIVATE KEY-----/,
    /sb_secret_[A-Za-z0-9_-]{8,}/,
    /sb_publishable_[A-Za-z0-9_-]{8,}/,
    /eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\./, // a JWT
    /\bre_[A-Za-z0-9]{16,}/, // a mail API key
  ]
  for (const path of filesUnder(root)) {
    const text = readFileSync(path, 'utf8')
    for (const pattern of patterns) {
      assert.ok(!pattern.test(text), `${path} matches ${pattern}`)
    }
  }
})

test('no function sends or stores money, card or account data', () => {
  for (const path of filesUnder(join(root, 'functions'))) {
    const text = readFileSync(path, 'utf8')
    assert.ok(!/(amount|paise|rupee|card_|account_number|merchant)/i.test(text), path)
  }
})

test('only apple-token and delete-account touch apple_tokens, and logs carry step names only', () => {
  // The only things a log line may interpolate.
  const allowed = new Set(['step', 'message', 'error.status', 'error.code'])
  for (const path of filesUnder(join(root, 'functions'))) {
    const text = readFileSync(path, 'utf8')
    if (text.includes("'apple_tokens'")) {
      assert.match(path, /(apple-token|delete-account)\/index\.ts$/)
    }
    for (const line of text.split('\n')) {
      if (!/console\.(log|error|warn|info|debug)/.test(line)) continue
      for (const [, expression] of line.matchAll(/\$\{([^}]*)\}/g)) {
        assert.ok(allowed.has(expression.trim()), `${path}: ${line.trim()}`)
      }
      assert.ok(!/console\.[a-z]+\([^`'"]/.test(line), `${path} logs a bare value: ${line.trim()}`)
    }
  }
})
