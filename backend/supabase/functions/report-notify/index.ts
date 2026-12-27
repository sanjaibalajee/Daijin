// POST /functions/v1/report-notify
// Called by a Database Webhook on insert into public.reports, and once a day by
// pg_cron with { "type": "DAILY" }; never by the app. Both send the project's
// secret key in the `apikey` header; `auth: 'secret'` checks it. Emails the
// owner at REPORT_EMAIL_TO, at most five times a day for each person who
// reports, and once a day about all that is still waiting.
//
// Not runnable without a Supabase project and the mail secrets; the steps are
// tested in tests/functions/handlers.test.mjs.

import { withSupabase } from 'npm:@supabase/server@1'
import { json, mailConfig } from '../_shared/env.ts'
import { sendMail } from '../_shared/mail.ts'
import { isDaily, notifyReport, remindOfReports, type ReportBackend, type ReportRow, type WaitingBackend, type WaitingReport } from './handler.ts'

export default {
  fetch: withSupabase({ auth: 'secret' }, async (req, ctx) => {
    if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' })

    const mail = mailConfig()
    if (mail === null) return json(503, { error: 'mail_not_configured' })

    let payload: unknown
    try {
      payload = await req.json()
    } catch {
      payload = null
    }

    const admin = ctx.supabaseAdmin
    const backend: ReportBackend & WaitingBackend = {
      async report(id) {
        const { data, error } = await admin
          .from('reports')
          .select('id, reporter, target_type, target_id, reason, evidence, created_at, notified_at')
          .eq('id', id)
          .maybeSingle()
        if (error) throw new Error('report_read_failed')
        return data as ReportRow | null
      },
      async reporterCount(targetType, targetId) {
        const { data, error } = await admin
          .from('reports')
          .select('reporter')
          .eq('target_type', targetType)
          .eq('target_id', targetId)
          .neq('status', 'dismissed')
        if (error) throw new Error('report_count_failed')
        const people = new Set<string>()
        for (const row of data ?? []) {
          if (typeof row.reporter === 'string') people.add(row.reporter)
        }
        return people.size
      },
      async visitHidden(visitId) {
        const { data, error } = await admin
          .from('visits')
          .select('hidden_at')
          .eq('id', visitId)
          .maybeSingle()
        if (error) throw new Error('visit_read_failed')
        return data?.hidden_at != null
      },
      async mailedSince(reporter, since) {
        const { count, error } = await admin
          .from('reports')
          .select('id', { count: 'exact', head: true })
          .eq('reporter', reporter)
          .gte('notified_at', since)
        if (error) throw new Error('report_count_failed')
        return count ?? 0
      },
      async waitingFrom(reporter, exceptId) {
        const { count, error } = await admin
          .from('reports')
          .select('id', { count: 'exact', head: true })
          .eq('reporter', reporter)
          .is('notified_at', null)
          .neq('id', exceptId)
        if (error) throw new Error('report_count_failed')
        return count ?? 0
      },
      async waiting(limit) {
        const { data, count, error } = await admin
          .from('reports')
          .select('id, target_type, created_at', { count: 'exact' })
          .is('notified_at', null)
          .eq('status', 'open')
          .order('created_at')
          .limit(limit)
        if (error) throw new Error('report_list_failed')
        return { count: count ?? 0, reports: (data ?? []) as WaitingReport[] }
      },
      async markNotified(id) {
        const { error } = await admin
          .from('reports')
          .update({ notified_at: new Date().toISOString() })
          .eq('id', id)
        if (error) throw new Error('report_mark_failed')
      },
    }

    const send = (subject: string, text: string) => sendMail({ ...mail, subject, text })
    try {
      const outcome = isDaily(payload)
        ? await remindOfReports(backend, send)
        : await notifyReport(payload, backend, send)
      return json(outcome === 'not_a_report' ? 400 : 200, { outcome })
    } catch (error) {
      const message = error instanceof Error ? error.message : ''
      const step = /^[a-z_]{1,40}(: \d{3})?$/.test(message) ? message : 'unknown'
      console.error(`report-notify: stopped at ${step}`)
      return json(502, { error: 'notify_failed' })
    }
  }),
}
