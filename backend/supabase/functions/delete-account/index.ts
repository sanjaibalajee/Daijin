// POST /functions/v1/delete-account   { "confirm": "delete" }
// Called by the signed-in user from Settings. Deletes their files, their rows
// and their sign-in, and revokes the Sign in with Apple token.
//
// Not runnable without a Supabase project; the steps themselves are tested in
// tests/functions/handlers.test.mjs.

import { withSupabase } from 'npm:@supabase/server@1'
import { revokeRefreshToken } from '../_shared/apple.ts'
import { appleConfig, json } from '../_shared/env.ts'
import { type AccountBackend, deleteAccount } from './handler.ts'

const BUCKET = 'moments'

export default {
  fetch: withSupabase({ auth: 'user' }, async (req, ctx) => {
    if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' })

    const userId = ctx.userClaims?.id
    if (!userId) return json(401, { error: 'not_signed_in' })

    let body: unknown
    try {
      body = await req.json()
    } catch {
      body = null
    }
    if ((body as { confirm?: unknown } | null)?.confirm !== 'delete') {
      return json(400, { error: 'confirmation_required' })
    }

    const admin = ctx.supabaseAdmin
    const backend: AccountBackend = {
      async appleToken(id) {
        const { data, error } = await admin
          .from('apple_tokens')
          .select('refresh_token')
          .eq('user_id', id)
          .maybeSingle()
        if (error) throw new Error('apple_token_read_failed')
        return data?.refresh_token ?? null
      },
      async listFiles(id, limit) {
        const { data, error } = await admin.storage.from(BUCKET).list(id, { limit })
        if (error) throw new Error('file_list_failed')
        return (data ?? []).map((file) => file.name)
      },
      async removeFiles(paths) {
        const { error } = await admin.storage.from(BUCKET).remove(paths)
        if (error) throw new Error('file_remove_failed')
      },
      async deleteProfile(id) {
        const { error } = await admin.from('profiles').delete().eq('id', id)
        if (error) throw new Error('profile_delete_failed')
      },
      async deleteUser(id) {
        const { error } = await admin.auth.admin.deleteUser(id)
        // Gone already: an earlier call did it, and its answer was lost.
        if (error && error.status !== 404) throw new Error('user_delete_failed')
      },
      async purgeOrphanPlaces() {
        // Places only. The daily purge_expired() does the rest (README.md).
        const { error } = await admin.rpc('purge_orphan_places')
        if (error) throw new Error('purge_failed')
      },
    }

    const apple = appleConfig()
    try {
      const result = await deleteAccount(
        userId,
        backend,
        apple === null ? null : (token) => revokeRefreshToken(apple, token),
        // Step names and status codes only. Never a token, a path or an id.
        (message) => console.error(`delete-account: ${message}`),
      )
      return json(200, result)
    } catch (error) {
      // Only our own step names leave this function, never a foreign message.
      const message = error instanceof Error ? error.message : ''
      const step = /^[a-z_]{1,40}$/.test(message) ? message : 'unknown'
      console.error(`delete-account: stopped at ${step}`)
      // Nothing is half-reported as done: the app shows "try again".
      return json(500, { error: 'delete_failed', step })
    }
  }),
}
