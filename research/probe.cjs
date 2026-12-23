// Smoke test against separately built parsers. All examples are fictitious.
// No private messages, external services or project dependencies are needed to run it.
const timestamp = Date.parse('2026-12-22T12:00:00+05:30')
const axis = 'AX-AXISBK-S'
const hsbc = 'VM-HSBCIN-S'
const cases = [
  ['Axis card multiline', axis, 'Spent INR 425.50\nAxis Bank Card no. XX4021\n10-12-26 20:24:23 IST\nZOMATO\nAvl Limit: INR 15000.00', 425.50, 'ZOMATO'],
  ['Axis card inline', axis, 'Spent INR 680 using Axis Bank Credit Card no. XX4021 on 11-12-26 10:15:00 IST at BLINKIT. Avl limit: INR 14320.00.', 680, 'BLINKIT'],
  ['Axis UPI', axis, 'INR 145.00 debited\nA/c no. XX8156\n11-12-26, 12:10:12\nUPI/P2M/612345678902/TEST CAFE\nAxis Bank', 145, 'TEST CAFE', '612345678902'],
  ['Axis debit card', axis, 'INR 800.00 debited from Axis Bank A/c XX8156 on 12-12-2026. Info: POS-TEST MART. Avl Bal: INR 8,500.00', 800, 'TEST MART'],
  ['HSBC debit card', hsbc, 'HSBC: Thank you for using HSBC Debit Card XXXXX92xx for INR 320.00 on 13-Dec-26 at TEST BOOKS .', 320, 'TEST BOOKS'],
  ['HSBC credit card', hsbc, 'Your HSBC creditcard xxxxx2099 used at TEST MUSIC for INR 189.00 on 14-12-26.', 189, 'TEST MUSIC'],
  ['HSBC bank payment', hsbc, 'HSBC: INR 1,450.00 is paid from your A/c 123-456***-010 to TEST POWER on 15-Dec-26. Your Avl Bal is INR 9,876.00 .', 1450, 'TEST POWER'],
  ['HSBC UPI', hsbc, 'HSBC: INR 85.00 is paid from your A/c 123-456***-010 to TEST CAFE on 15-Dec-26 via UPI. UPI Ref No 612345678903.', 85, 'TEST CAFE', '612345678903'],
  ['Axis OTP', axis, 'OTP 000000 for INR 350.00 on Axis Bank Credit Card XX4021. Do not share this OTP.'],
  ['Axis declined', axis, 'Transaction of INR 320.00 on Axis Bank Card no. XX4021 at TEST BOOKS declined. Avl Limit: INR 800.00.'],
  ['HSBC upcoming', hsbc, 'HSBC: INR 499.00 will be debited from your A/c 123-456***-010 on 21-Dec-26 for TEST STREAM.'],
  ['HSBC failed', hsbc, 'HSBC: Your payment for INR 120.00 on 18-Dec-26 at TEST MART has failed. No amount was debited.']
]
function run() {
  if (process.argv[2] === '--jvm') {
    const input = cases.map(([, sender, body]) => [sender, body.replaceAll('\n','\\n'), timestamp].join('\t')).join('\n') + '\n'
    const out = require('node:child_process').execFileSync('java', ['-cp', process.argv[3], 'ProbeKt'], {input, encoding:'utf8'})
    const rows = out.trimEnd().split('\n')
    if (rows.length !== cases.length) throw new Error('Unexpected JVM response')
    return rows.map(row => {
      if (row === '-') return null
      const [amount, type, merchant, reference, accountLast4, currency] = row.split('\t')
      return {amount:Number(amount), type, merchant, reference, accountLast4, currency}
    })
  }
  const { BankParserFactory } = require(require('node:path').resolve(process.argv[2]))
  return cases.map(([, sender, body]) => BankParserFactory.parse(body, sender, timestamp))
}
const results = run()
console.log('case | verdict | amount | type | merchant | reference | suffix')
for (const [index, [label, , , amount, merchant, ref]] of cases.entries()) {
  const tx = results[index]
  const ok = amount == null ? tx == null : tx?.amount === amount && tx.currency === 'INR'
    && ['CREDIT','EXPENSE'].includes(tx.type) && tx.merchant?.toUpperCase() === merchant
    && (!ref || tx.reference === ref)
  console.log([label, ok ? 'pass' : 'check', tx?.amount, tx?.type, tx?.merchant, tx?.reference, tx?.accountLast4].join(' | '))
}
