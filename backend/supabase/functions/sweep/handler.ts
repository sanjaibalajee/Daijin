// Removing files nobody needs, as plain steps over a small interface (tested in
// tests/functions/handlers.test.mjs).
//
// Which files those are is the database's to say (unused_files in the migration
// 20261229090000_first_test.sql). They are removed through the Storage API: a
// row deleted from storage.objects by SQL would leave the file itself behind.

export interface SweepBackend {
  /** Up to `limit` paths that nothing points at. */
  unusedFiles(limit: number): Promise<string[]>
  /** Removes files by full path. */
  removeFiles(paths: string[]): Promise<void>
}

const PAGE = 500
const MAX_PAGES = 20

/** At most 10,000 files at once. What is left goes the next day. */
export async function sweep(backend: SweepBackend): Promise<{ removed: number }> {
  let removed = 0
  let last = ''
  for (let page = 0; page < MAX_PAGES; page += 1) {
    const paths = await backend.unusedFiles(PAGE)
    if (paths.length === 0) break
    // Removed a moment ago and still there: asking again would go on for ever.
    if (paths[0] === last) throw new Error('files_not_removed')
    last = paths[0]
    await backend.removeFiles(paths)
    removed += paths.length
    if (paths.length < PAGE) break
  }
  return { removed }
}
