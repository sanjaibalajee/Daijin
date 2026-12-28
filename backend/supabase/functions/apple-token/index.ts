// POST /functions/v1/apple-token   { "authorization_code": "..." }
// Called once by the app right after a native Sign in with Apple, with the
// one-time authorization code from the credential. The refresh token it buys
// is kept in apple_tokens (service role only) so that delete-account can
// revoke it.
//
// Not runnable without a Supabase project and the Apple secrets; the steps are
// tested in tests/functions/handlers.test.mjs.

import { withSupabase } from 'npm:@supabase/server@1'
import { AppleError, exchangeCode } from '../_shared/apple.ts'
import { appleConfig, json } from '../_shared/env.ts'
import { BadRequest, storeAppleToken, type TokenBackend } from './handler.ts'

export default {
  fetch: withSupabase({ auth: 'user' }, async (req, ctx) => {
    if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' })

    const userId = ctx.userClaims?.id
    if (!userId) return json(401, { error: 'not_signed_in' })

    const apple = appleConfig()
    if (apple === null) return json(503, { error: 'apple_not_configured' })

    let body: unknown
    try {
      body = await req.json()
    } catch {
      body = null
    }

    const admin = ctx.supabaseAdmin
    const backend: TokenBackend = {
      async saveAppleToken(id, refreshToken) {
        const { error } = await admin
          .from('apple_tokens')
          .upsert({ user_id: id, refresh_token: refreshToken }, { onConflict: 'user_id' })
        if (error) throw new Error('apple_token_write_failed')
      },
    }

    try {
      return json(200, await storeAppleToken(userId, body, backend, (code) => exchangeCode(apple, code)))
    } catch (error) {
      if (error instanceof BadRequest) return json(400, { error: error.message })
      if (error instanceof AppleError) {
        // Apple's own short error word (e.g. invalid_grant), or 0 and
        // `unreachable`, and nothing else.
        console.error(`apple-token: apple said ${error.status} ${error.code}`)
        return json(502, { error: 'apple_refused', code: error.code })
      }
      console.error('apple-token: could not store the token')
      return json(500, { error: 'store_failed' })
    }
  }),
}
