// Apple's push service: one notice to one phone. Apple wants HTTP/2, which
// Deno's fetch speaks by itself.
//
// Web-standard APIs only, so the Node tests run this file as it is. Nothing
// here logs, and no error carries a phone's token or the key.

import { type Fetch, signedToken } from './apple.ts'

export interface ApnsConfig {
  /** The ten characters of the Apple developer team. */
  teamId: string
  /** The ten characters of the key made for Apple Push Notifications. */
  keyId: string
  /** The contents of its .p8 file. */
  privateKeyPem: string
  /** The app's bundle ID. */
  topic: string
}

export type ApnsEnvironment = 'sandbox' | 'production'

export interface Phone {
  token: string
  environment: ApnsEnvironment
}

export interface Notice {
  body: string
  /** What the phone knows the thing by, or the list it is in. */
  about: string | null
  /** A newer notice with the same one takes the older one's place. */
  replaces: string | null
}

/**
 * `dead`: the app is gone from that phone. `later`: Apple is busy, or the way
 * there is. `refused`: this notice, or our key, will not be taken.
 */
export type Outcome = 'sent' | 'dead' | 'later' | 'refused'

const HOST: Record<ApnsEnvironment, string> = {
  sandbox: 'https://api.sandbox.push.apple.com',
  production: 'https://api.push.apple.com',
}

/** Apple wants one token used for 20 to 60 minutes, not a new one each time. */
const TOKEN_SECONDS = 45 * 60

/** What a phone gets. Who and what kind, and nothing else. */
export function payload(notice: Notice): Record<string, unknown> {
  return {
    aps: { alert: { title: 'Daijin', body: notice.body }, sound: 'default', 'thread-id': 'friends' },
    daijin: 'friends',
    ...(notice.about === null ? {} : { about: notice.about }),
  }
}

export class Apns {
  private readonly config: ApnsConfig
  private readonly fetchImpl: Fetch
  private readonly now: () => number
  private pass: { token: string; madeAt: number } | null = null

  constructor(
    config: ApnsConfig,
    fetchImpl: Fetch = fetch,
    now: () => number = () => Math.floor(Date.now() / 1000),
  ) {
    this.config = config
    this.fetchImpl = fetchImpl
    this.now = now
  }

  private async bearer(): Promise<string> {
    const now = this.now()
    if (this.pass === null || now - this.pass.madeAt >= TOKEN_SECONDS) {
      const { privateKeyPem, keyId, teamId } = this.config
      this.pass = { token: await signedToken(privateKeyPem, keyId, { iss: teamId, iat: now }), madeAt: now }
    }
    return this.pass.token
  }

  async send(phone: Phone, notice: Notice): Promise<Outcome> {
    const bearer = await this.bearer()
    let response: Response
    try {
      response = await this.fetchImpl(`${HOST[phone.environment]}/3/device/${phone.token}`, {
        method: 'POST',
        headers: {
          authorization: `bearer ${bearer}`,
          'apns-topic': this.config.topic,
          'apns-push-type': 'alert',
          'apns-priority': '10',
          // News for a day. A phone that was off for longer hears it from the app.
          'apns-expiration': String(this.now() + 24 * 60 * 60),
          ...(notice.replaces === null ? {} : { 'apns-collapse-id': notice.replaces }),
        },
        body: JSON.stringify(payload(notice)),
      })
    } catch {
      return 'later'
    }
    let reason = ''
    if (!response.ok) {
      try {
        const answer = await response.json()
        if (typeof answer?.reason === 'string') reason = answer.reason
      } catch {
        // The status says enough.
      }
    } else {
      await response.body?.cancel()
      return 'sent'
    }
    if (response.status === 410 || reason === 'BadDeviceToken' || reason === 'DeviceTokenNotForTopic') return 'dead'
    if (reason === 'ExpiredProviderToken') {
      this.pass = null
      return 'later'
    }
    return response.status === 429 || response.status >= 500 ? 'later' : 'refused'
  }
}
