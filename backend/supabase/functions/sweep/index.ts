// POST /functions/v1/sweep
// Called once a day by pg_cron, never by the app. The call carries the
// project's secret key in the `apikey` header; `auth: 'secret'` checks it.
// Removes files in the bucket that no visit, profile or open report names.
//
// Not runnable without a Supabase project; the steps are tested in
// tests/functions/handlers.test.mjs.

import { withSupabase } from 'npm:@supabase/server@1'
import { json } from '../_shared/env.ts'
import { sweep, type SweepBackend } from './handler.ts'

const BUCKET = 'moments'

export default {
  fetch: withSupabase({ auth: 'secret' }, async (req, ctx) => {
    if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' })

    const admin = ctx.supabaseAdmin
    const backend: SweepBackend = {
      async unusedFiles(limit) {
        const { data, error } = await admin.rpc('unused_files', { p_limit: limit })
        if (error) throw new Error('file_list_failed')
        return (data ?? []) as string[]
      },
      async removeFiles(paths) {
        const { error } = await admin.storage.from(BUCKET).remove(paths)
        if (error) throw new Error('file_remove_failed')
      },
    }

    try {
      return json(200, await sweep(backend))
    } catch (error) {
      const message = error instanceof Error ? error.message : ''
      const step = /^[a-z_]{1,40}$/.test(message) ? message : 'unknown'
      console.error(`sweep: stopped at ${step}`)
      return json(502, { error: 'sweep_failed', step })
    }
  }),
}
