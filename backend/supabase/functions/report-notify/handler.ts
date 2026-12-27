// Telling the owner about a new report, as plain steps over a small interface
// (tested in tests/functions/handlers.test.mjs).
//
// The webhook's body is only a pointer: the report is read again from the
// database, so a forged body cannot put words into the email.
//
// One email per reporter per day. Somebody who reports twenty things in an
// hour gets the owner one email, which says how many more are waiting in the
// table; the rest are held, unmarked, and never mailed by themselves.

export interface ReportRow {
  id: string
  /** Null once the reporter's account is gone. */
  reporter: string | null
  target_type: 'visit' | 'profile' | 'note' | 'reply'
  target_id: string
  reason: string
  created_at: string
  notified_at: string | null
}

export interface ReportBackend {
  report(id: string): Promise<ReportRow | null>
  /** How many different people have reported this target. */
  reporterCount(targetType: string, targetId: string): Promise<number>
  visitHidden(visitId: string): Promise<boolean>
  /** How many of this reporter's reports were mailed at or after `since` (ISO). */
  mailedSince(reporter: string, since: string): Promise<number>
  /** How many of this reporter's other reports have not been mailed. */
  waitingFrom(reporter: string, exceptId: string): Promise<number>
  markNotified(id: string): Promise<void>
}

export type NotifyOutcome = 'sent' | 'held' | 'already_sent' | 'not_a_report' | 'not_found'

const DAY_MS = 24 * 60 * 60 * 1000

// Where the owner looks, and what they can do there.
const NEXT: Record<ReportRow['target_type'], string[]> = {
  visit: [
    'Look at it in the Supabase dashboard (table "reports"). To put a hidden visit back,',
    'set visits.hidden_at to null and the reports\' status to "dismissed".',
  ],
  profile: [
    'Look at it in the Supabase dashboard (tables "reports" and "profiles"). To suspend someone:',
    'select private.suspend(\'<user id>\', \'<why>\');',
  ],
  note: [
    'One person wrote it to one other, who no longer sees it. Look at it in the Supabase dashboard',
    '(tables "reports" and "left_notes"). To suspend the writer: select private.suspend(\'<user id>\', \'<why>\');',
  ],
  reply: [
    'One person wrote it to one other, who no longer sees it. Look at it in the Supabase dashboard',
    '(tables "reports" and "replies"). To suspend the writer: select private.suspend(\'<user id>\', \'<why>\');',
  ],
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

export async function notifyReport(
  payload: unknown,
  backend: ReportBackend,
  send: (subject: string, text: string) => Promise<void>,
  now: () => Date = () => new Date(),
): Promise<NotifyOutcome> {
  const event = payload as {
    type?: unknown
    schema?: unknown
    table?: unknown
    record?: { id?: unknown } | null
  } | null
  const id = event?.record?.id
  if (
    event?.type !== 'INSERT' || event.schema !== 'public' || event.table !== 'reports' ||
    typeof id !== 'string' || !UUID.test(id)
  ) {
    return 'not_a_report'
  }

  const report = await backend.report(id)
  if (report === null) return 'not_found'
  if (report.notified_at !== null) return 'already_sent'

  let waiting = 0
  if (report.reporter !== null) {
    const since = new Date(now().getTime() - DAY_MS).toISOString()
    if (await backend.mailedSince(report.reporter, since) > 0) return 'held'
    waiting = await backend.waitingFrom(report.reporter, report.id)
  }

  const reporters = await backend.reporterCount(report.target_type, report.target_id)
  const hidden = report.target_type === 'visit' && await backend.visitHidden(report.target_id)

  // Who reported is left out on purpose; it is in the reports table.
  const text = [
    `A ${report.target_type} was reported in Daijin.`,
    '',
    `Report:    ${report.id}`,
    `Target:    ${report.target_type} ${report.target_id}`,
    `Reporters: ${reporters}`,
    `Hidden:    ${hidden ? 'yes, automatically (three reporters)' : 'no'}`,
    `When:      ${report.created_at}`,
    ...(waiting > 0 ? [`Waiting:   ${waiting} more from the same person, not mailed`] : []),
    '',
    'Reason given:',
    report.reason,
    '',
    ...NEXT[report.target_type],
  ].join('\n')

  await send(`Daijin report: ${report.target_type}${hidden ? ' (hidden)' : ''}`, text)
  await backend.markNotified(report.id)
  return 'sent'
}
