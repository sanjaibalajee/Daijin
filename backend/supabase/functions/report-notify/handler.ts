// Telling the owner about a new report, as plain steps over a small interface
// (tested in tests/functions/handlers.test.mjs).
//
// The webhook's body is only a pointer: the report is read again from the
// database, so a forged body cannot put words into the email.
//
// Five emails per reporter per day. What comes after that is held, unmarked,
// and named in the one mail a day that lists every open report never mailed.

export interface ReportRow {
  id: string
  /** Null once the reporter's account is gone. */
  reporter: string | null
  target_type: 'visit' | 'profile' | 'note' | 'reply' | 'plan_line'
  target_id: string
  reason: string
  /** What was reported, as it was then. Null for one made before that was kept. */
  evidence: string | null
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

/** An open report nobody was mailed about. */
export type WaitingReport = Pick<ReportRow, 'id' | 'target_type' | 'created_at'>

export interface WaitingBackend {
  /** How many there are, and the oldest `limit` of them. */
  waiting(limit: number): Promise<{ count: number; reports: WaitingReport[] }>
}

export type NotifyOutcome = 'sent' | 'held' | 'already_sent' | 'not_a_report' | 'not_found'

const DAY_MS = 24 * 60 * 60 * 1000
const MAILS_PER_DAY = 5
const LISTED = 50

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
  plan_line: [
    'Everybody on the plan can read it, except the one who reported it. Look at it in the Supabase dashboard',
    '(tables "reports" and "plan_lines"). To remove it, delete its row in "plan_lines".',
    'To suspend the writer: select private.suspend(\'<user id>\', \'<why>\');',
  ],
}

const NAME: Record<ReportRow['target_type'], string> = {
  visit: 'visit',
  profile: 'profile',
  note: 'note',
  reply: 'reply',
  plan_line: 'line on a plan',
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
    if (await backend.mailedSince(report.reporter, since) >= MAILS_PER_DAY) return 'held'
    waiting = await backend.waitingFrom(report.reporter, report.id)
  }

  const reporters = await backend.reporterCount(report.target_type, report.target_id)
  const hidden = report.target_type === 'visit' && await backend.visitHidden(report.target_id)

  // Who reported is left out on purpose; it is in the reports table.
  const text = [
    `A ${NAME[report.target_type]} was reported in Daijin.`,
    '',
    `Report:    ${report.id}`,
    `Target:    ${NAME[report.target_type]} ${report.target_id}`,
    `Reporters: ${reporters}`,
    `Hidden:    ${hidden ? 'yes, automatically (three reporters)' : 'no'}`,
    `When:      ${report.created_at}`,
    ...(waiting > 0 ? [`Waiting:   ${waiting} more from the same person, not mailed yet`] : []),
    '',
    'Reason given:',
    report.reason,
    '',
    ...(report.evidence ? ['What was reported, as it was then:', report.evidence, ''] : []),
    ...NEXT[report.target_type],
  ].join('\n')

  await send(`Daijin report: ${NAME[report.target_type]}${hidden ? ' (hidden)' : ''}`, text)
  await backend.markNotified(report.id)
  return 'sent'
}

/** What the daily call sends: `{ "type": "DAILY" }`. */
export function isDaily(payload: unknown): boolean {
  return (payload as { type?: unknown } | null)?.type === 'DAILY'
}

/** Names what was held or never got through, each day until it is closed. */
export async function remindOfReports(
  backend: WaitingBackend,
  send: (subject: string, text: string) => Promise<void>,
): Promise<'sent' | 'nothing_waiting'> {
  const { count, reports } = await backend.waiting(LISTED)
  if (count === 0) return 'nothing_waiting'

  const text = [
    `${count} open ${count === 1 ? 'report has' : 'reports have'} not been mailed.`,
    '',
    ...reports.map((report) => `${report.created_at}  ${NAME[report.target_type]}  ${report.id}`),
    ...(count > reports.length ? [`and ${count - reports.length} more`] : []),
    '',
    'Look at them in the Supabase dashboard (table "reports"). One leaves this list',
    'when its status is "reviewed" or "dismissed".',
  ].join('\n')
  await send(`Daijin reports waiting: ${count}`, text)
  return 'sent'
}
