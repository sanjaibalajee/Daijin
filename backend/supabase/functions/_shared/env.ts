// Secrets come from the function's environment (`supabase secrets set`), never
// from the repository. See ../.env.example for the names.

import type { ApnsConfig } from './apns.ts'
import type { AppleConfig } from './apple.ts'

export const BUNDLE_ID = 'com.sanjaibalajee.daijin'

function read(name: string): string | null {
  const value = Deno.env.get(name)
  return value === undefined || value.trim() === '' ? null : value
}

/** Null until the owner has set the three Apple secrets. */
export function appleConfig(): AppleConfig | null {
  const teamId = read('APPLE_TEAM_ID')
  const keyId = read('APPLE_KEY_ID')
  const privateKeyPem = read('APPLE_PRIVATE_KEY')
  if (teamId === null || keyId === null || privateKeyPem === null) return null
  return { teamId, keyId, privateKeyPem, clientId: read('APPLE_CLIENT_ID') ?? BUNDLE_ID }
}

/**
 * Null until the owner has set the key for push. It is a key of its own: the
 * one for Sign in with Apple can't send. The team is the same.
 */
export function apnsConfig(): ApnsConfig | null {
  const teamId = read('APPLE_TEAM_ID')
  const keyId = read('APNS_KEY_ID')
  const privateKeyPem = read('APNS_PRIVATE_KEY')
  if (teamId === null || keyId === null || privateKeyPem === null) return null
  return { teamId, keyId, privateKeyPem, topic: read('APNS_TOPIC') ?? BUNDLE_ID }
}

export interface MailConfig {
  apiKey: string
  from: string
  to: string
}

/** Null until the owner has set the three mail secrets. */
export function mailConfig(): MailConfig | null {
  const apiKey = read('RESEND_API_KEY')
  const from = read('REPORT_EMAIL_FROM')
  const to = read('REPORT_EMAIL_TO')
  if (apiKey === null || from === null || to === null) return null
  return { apiKey, from, to }
}

export function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  })
}
