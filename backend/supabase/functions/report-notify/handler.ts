// Telling the owner about a new report, as plain steps over a small interface
// (tested in tests/functions/handlers.test.mjs).
//
// The webhook's body is only a pointer: the report is read again from the
// database, so a forged body cannot put words into the email.

export interface ReportRow {
  id: string
  target_type: 'visit' | 'profile'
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
  markNotified(id: string): Promise<void>
}

export type NotifyOutcome = 'sent' | 'already_sent' | 'not_a_report' | 'not_found'

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

export async function notifyReport(
  payload: unknown,
  backend: ReportBackend,
  send: (subject: string, text: string) => Promise<void>,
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
    '',
    'Reason given:',
    report.reason,
    '',
    'Look at it in the Supabase dashboard (table "reports"). To put a hidden visit back,',
    'set visits.hidden_at to null and the reports\' status to "dismissed".',
  ].join('\n')

  await send(`Daijin report: ${report.target_type}${hidden ? ' (hidden)' : ''}`, text)
  await backend.markNotified(report.id)
  return 'sent'
}
