// Sign in with Apple, server side: the client secret, the code exchange and
// the revocation Apple asks for when an account is deleted.
//
// Web-standard APIs only (fetch, WebCrypto), so this file runs unchanged in
// Deno and in the Node tests. Nothing here logs, and no error message carries
// a code, a token or a key.

export interface AppleConfig {
  /** The ten characters of the Apple developer team. */
  teamId: string
  /** The ten characters of the "Sign in with Apple" key. */
  keyId: string
  /** For a native app, the bundle ID. */
  clientId: string
  /** The contents of the .p8 file. */
  privateKeyPem: string
}

export type Fetch = (input: string, init?: RequestInit) => Promise<Response>

export class AppleError extends Error {
  readonly status: number
  readonly code: string

  constructor(step: string, status: number, code: string) {
    super(`apple_${step}_failed: ${status} ${code}`)
    this.name = 'AppleError'
    this.status = status
    this.code = code
  }
}

const APPLE = 'https://appleid.apple.com'

function base64url(bytes: Uint8Array): string {
  let binary = ''
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

function base64urlJson(value: unknown): string {
  return base64url(new TextEncoder().encode(JSON.stringify(value)))
}

function pemToDer(pem: string): Uint8Array {
  // A secret pasted on one line arrives with literal "\n".
  const body = pem
    .replace(/\\n/g, '\n')
    .replace(/-----BEGIN [A-Z ]+-----/, '')
    .replace(/-----END [A-Z ]+-----/, '')
    .replace(/\s+/g, '')
  const binary = atob(body)
  const der = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i += 1) der[i] = binary.charCodeAt(i)
  return der
}

/** A token signed with one of the owner's .p8 keys, as Apple's servers take it. */
export async function signedToken(
  privateKeyPem: string,
  keyId: string,
  claims: Record<string, unknown>,
): Promise<string> {
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemToDer(privateKeyPem),
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['sign'],
  )
  const signingInput = `${base64urlJson({ alg: 'ES256', kid: keyId })}.${base64urlJson(claims)}`
  // WebCrypto gives r||s, which is what ES256 wants.
  const signature = await crypto.subtle.sign(
    { name: 'ECDSA', hash: 'SHA-256' },
    key,
    new TextEncoder().encode(signingInput),
  )
  return `${signingInput}.${base64url(new Uint8Array(signature))}`
}

/**
 * The short-lived ES256 token Apple calls a client secret.
 * Made fresh for each call and valid for five minutes.
 */
export function clientSecret(
  config: AppleConfig,
  nowSeconds: number = Math.floor(Date.now() / 1000),
): Promise<string> {
  return signedToken(config.privateKeyPem, config.keyId, {
    iss: config.teamId,
    iat: nowSeconds,
    exp: nowSeconds + 300,
    aud: APPLE,
    sub: config.clientId,
  })
}

/** How long Apple gets before it is asked the second time. */
const PAUSE_MS = 400

/**
 * Once more after a fault on the way or on Apple's side. A refusal (4xx) is an
 * answer and isn't asked again.
 */
async function askTwice(ask: () => Promise<Response>, step: string): Promise<Response> {
  for (let isLast = false; ; isLast = true) {
    let response: Response | null = null
    try {
      response = await ask()
    } catch {
      // The fault's own words may hold anything. The step and 0 say enough.
      if (isLast) throw new AppleError(step, 0, 'unreachable')
    }
    if (response !== null) {
      if (response.status < 500 || isLast) return response
      await response.body?.cancel()
    }
    await new Promise((resolve) => setTimeout(resolve, PAUSE_MS))
  }
}

async function post(
  step: string,
  path: string,
  form: Record<string, string>,
  fetchImpl: Fetch,
): Promise<Response> {
  const response = await askTwice(() =>
    fetchImpl(`${APPLE}${path}`, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams(form).toString(),
    }), step)
  if (!response.ok) {
    let code = 'unknown'
    try {
      const body = await response.json()
      if (typeof body?.error === 'string') code = body.error.slice(0, 40)
    } catch {
      // Apple answered with something that is not JSON; the status says enough.
    }
    throw new AppleError(step, response.status, code)
  }
  return response
}

/** Trade the authorization code from the sign-in for a refresh token. */
export async function exchangeCode(
  config: AppleConfig,
  authorizationCode: string,
  fetchImpl: Fetch = fetch,
): Promise<string> {
  const response = await post(
    'exchange',
    '/auth/token',
    {
      client_id: config.clientId,
      client_secret: await clientSecret(config),
      code: authorizationCode,
      grant_type: 'authorization_code',
    },
    fetchImpl,
  )
  const body = await response.json()
  if (typeof body?.refresh_token !== 'string' || body.refresh_token === '') {
    throw new AppleError('exchange', response.status, 'no_refresh_token')
  }
  return body.refresh_token
}

/** Tell Apple the account is gone. Apple answers 200 even for a token it no longer knows. */
export async function revokeRefreshToken(
  config: AppleConfig,
  refreshToken: string,
  fetchImpl: Fetch = fetch,
): Promise<void> {
  await post(
    'revoke',
    '/auth/revoke',
    {
      client_id: config.clientId,
      client_secret: await clientSecret(config),
      token: refreshToken,
      token_type_hint: 'refresh_token',
    },
    fetchImpl,
  )
}
