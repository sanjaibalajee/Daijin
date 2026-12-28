// One plain-text email through Resend's HTTP API. Web-standard fetch only.

import type { Fetch } from './apple.ts'

export interface Mail {
  apiKey: string
  from: string
  to: string
  subject: string
  text: string
}

export async function sendMail(mail: Mail, fetchImpl: Fetch = fetch): Promise<void> {
  const response = await fetchImpl('https://api.resend.com/emails', {
    method: 'POST',
    headers: {
      authorization: `Bearer ${mail.apiKey}`,
      'content-type': 'application/json',
    },
    body: JSON.stringify({
      from: mail.from,
      to: [mail.to],
      subject: mail.subject,
      text: mail.text,
    }),
  })
  if (!response.ok) {
    throw new Error(`mail_failed: ${response.status}`)
  }
}
