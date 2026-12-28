// POST /functions/v1/push
// Called once a minute by pg_cron, never by the app. The call carries the
// project's secret key in the `apikey` header; `auth: 'secret'` checks it.
// Sends what the outbox has due through Apple, and removes dead tokens.
//
// Not runnable without a Supabase project and a key for Apple Push
// Notifications; the steps are tested in tests/functions/push.test.mjs.

import { withSupabase } from 'npm:@supabase/server@1'
import { Apns } from '../_shared/apns.ts'
import { apnsConfig, json } from '../_shared/env.ts'
import { type Due, type PushBackend, sendDue } from './handler.ts'

// Lives as long as this instance does, and with it Apple's token.
let apns: Apns | null = null

export default {
  fetch: withSupabase({ auth: 'secret' }, async (req, ctx) => {
    if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' })

    if (apns === null) {
      const config = apnsConfig()
      // Nothing is claimed, so nothing is lost but what gets too old.
      if (config === null) return json(503, { error: 'push_not_configured' })
      apns = new Apns(config)
    }
    const service = apns

    const admin = ctx.supabaseAdmin
    const backend: PushBackend = {
      async claim() {
        const { data, error } = await admin.rpc('claim_pushes', { p_limit: 200 })
        if (error) throw new Error('claim_failed')
        return (data ?? []) as Due[]
      },
      async finish(sent, dead) {
        const { error } = await admin.rpc('finish_pushes', { p_sent: sent, p_dead: dead })
        if (error) throw new Error('finish_failed')
      },
    }

    try {
      const result = await sendDue(backend, (phone, notice) => service.send(phone, notice))
      // Our key, or our words, and not somebody's phone: the owner should look.
      if (result.refused > 0) console.error('push: refused by Apple, check the key and the topic')
      return json(200, result)
    } catch (error) {
      const message = error instanceof Error ? error.message : ''
      const step = /^[a-z_]{1,40}$/.test(message) ? message : 'unknown'
      console.error(`push: stopped at ${step}`)
      return json(502, { error: 'push_failed' })
    }
  }),
}
