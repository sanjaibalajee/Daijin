// Keeping the Sign in with Apple refresh token, as plain steps over a small
// interface (tested in tests/functions/handlers.test.mjs).
//
// The token has one use: revoking the account at Apple when it is deleted.

export interface TokenBackend {
  saveAppleToken(userId: string, refreshToken: string): Promise<void>
}

export class BadRequest extends Error {}

export async function storeAppleToken(
  userId: string,
  body: unknown,
  backend: TokenBackend,
  /** Trades the authorization code for a refresh token at Apple. */
  exchange: (authorizationCode: string) => Promise<string>,
): Promise<{ stored: true }> {
  const code = (body as { authorization_code?: unknown } | null)?.authorization_code
  if (typeof code !== 'string' || code.length === 0 || code.length > 2048) {
    throw new BadRequest('authorization_code_required')
  }
  const refreshToken = await exchange(code)
  await backend.saveAppleToken(userId, refreshToken)
  return { stored: true }
}
