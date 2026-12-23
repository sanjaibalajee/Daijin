// Synthetic text only. No credentials, Gmail, Apps Script runtime or mailbox access.
// Compare MoneyTracker's dispatcher with just the Axis regex stage of Passbook.
const {readFileSync} = require('node:fs')
const vm = require('node:vm')
const {parseEmail} = require(process.argv[2])
const patterns = vm.runInNewContext(readFileSync(process.argv[3], 'utf8') +
  '\n;[AxisBankCCRegex,AxisUPIRegex]', {}, {timeout: 1000})
const bank = 'alerts@axisbank.com'
const body = 'Spent Card no. XX4321 INR 425.50 DEMO CAFE on 12-12-26.'
const full = 'Card no. XX4321 for INR 425.50 at DEMO CAFE on 12-12-2026 11:44:20'
const cases = [
  ['Axis short',bank,body],
  ['Axis short, sender preserved',bank,'Forwarded email\n'+body],
  ['Axis short, sender rewritten','forwarder@example.invalid','From: '+bank+'\n'+body],
  ['Axis short, failed',bank,'Payment failed. No charge. '+body],
  ['Axis short, OTP',bank,'OTP 000000. '+body],
  ['Axis long',bank,full],
  ['Axis long, grouped',bank,full.replace('425.50','1,425.50')],
  ['Axis UPI',bank,'Amount Debited: INR 425.50\nAccount Number: XX1111\nDate & Time: 12-12-26, 11:44:20\nTransaction Info: UPI/P2M/600000000001/DEMO CAFE\nIf this transaction was not initiated by you please contact bank.'],
  ['HSBC example','alert@hsbc.co.in','Your HSBC credit card XX1234 used for INR 425.50 at DEMO CAFE on 12-12-26.']
]
console.log('Synthetic case | MoneyTracker dispatch | Passbook Axis body regex only')
for(const [label,sender,bodyText] of cases) {
  const r = parseEmail({sender,subject:'Transaction alert',bodyText,bodyHtml:null,receivedAt:new Date('2026-12-12T08:00:00Z')})
  const hit = patterns.findIndex(re => re.test(bodyText.replace(/[\r\n]/g,'')))
  console.log([label,r.txn ? r.status+' '+r.txn.direction+' '+r.txn.amount : r.status, ['card','upi'][hit] ?? 'no match'].join(' | '))
}
