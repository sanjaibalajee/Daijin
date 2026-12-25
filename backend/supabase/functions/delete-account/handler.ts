// Deleting an account, as plain steps over a small interface so the order can
// be tested without Supabase (tests/functions/handlers.test.mjs).
//
// 1. Revoke the Sign in with Apple token, if we hold one.
// 2. Delete the profile. Every row of theirs goes with it (on delete cascade),
//    and from this moment the storage rule refuses their uploads: the sign-in
//    itself stays valid for up to an hour, and must not be able to add files
//    behind the steps below.
// 3. Remove every file in the user's folder. Storage refuses to delete a user
//    who still owns files, and nothing of theirs may be left behind.
// 4. Delete the auth user. Without it no profile can be made again.
// 5. Look once more for files that went up between 2 and 4.
// 6. Clear places nobody owns or uses any more.

export interface AccountBackend {
  /** The stored Apple refresh token, or null. */
  appleToken(userId: string): Promise<string | null>
  /** Up to `limit` file names directly inside `{userId}/`. */
  listFiles(userId: string, limit: number): Promise<string[]>
  /** Remove files by full path. */
  removeFiles(paths: string[]): Promise<void>
  /** Delete the profiles row. Fine if there is none. */
  deleteProfile(userId: string): Promise<void>
  deleteUser(userId: string): Promise<void>
  purgeOrphanPlaces(): Promise<void>
}

export type AppleOutcome = 'revoked' | 'no_token' | 'not_configured' | 'failed'

export interface DeleteResult {
  deleted: true
  apple: AppleOutcome
  files: number
}

const PAGE = 1000
const MAX_PAGES = 100

async function emptyFolder(userId: string, backend: AccountBackend): Promise<number> {
  let files = 0
  for (let page = 0; ; page += 1) {
    if (page === MAX_PAGES) throw new Error('files_never_empty')
    const names = await backend.listFiles(userId, PAGE)
    if (names.length === 0) return files
    await backend.removeFiles(names.map((name) => `${userId}/${name}`))
    files += names.length
  }
}

export async function deleteAccount(
  userId: string,
  backend: AccountBackend,
  /** Null when the Apple secrets are not set. */
  revoke: ((refreshToken: string) => Promise<void>) | null,
  log: (message: string) => void = () => {},
): Promise<DeleteResult> {
  // Apple first, while the token still exists. A failure here does not keep
  // the person from deleting their account: it is reported and logged, and the
  // rest goes ahead.
  let apple: AppleOutcome
  const token = await backend.appleToken(userId)
  if (token === null) {
    apple = 'no_token'
  } else if (revoke === null) {
    apple = 'not_configured'
  } else {
    try {
      await revoke(token)
      apple = 'revoked'
    } catch (error) {
      apple = 'failed'
      log(`apple revoke failed: ${error instanceof Error ? error.message : 'unknown'}`)
    }
  }

  // The rows first: nothing of theirs is readable from here on, and nothing
  // more can be uploaded.
  await backend.deleteProfile(userId)

  let files = await emptyFolder(userId, backend)

  await backend.deleteUser(userId)

  try {
    files += await emptyFolder(userId, backend)
  } catch {
    // The account is gone and so is everything that pointed at a file.
    log('second look for files failed')
  }

  try {
    await backend.purgeOrphanPlaces()
  } catch {
    // Housekeeping only; the account is already gone.
    log('purge of orphan places failed')
  }

  return { deleted: true, apple, files }
}
