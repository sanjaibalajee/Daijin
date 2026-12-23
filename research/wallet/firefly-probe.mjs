// Synthetic local request objects only. All Firefly reads and writes end in this file.
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import assert from 'node:assert/strict'
process.env.DASH_PASSWORD = 'local-test-only'
process.env.FIREFLY_TOKEN = 'local-test-only'
const { default: ingest } = await import(pathToFileURL(resolve(process.argv[2])))
const auth = {method:'GET', variables:{money_session:'1'}, headersIn:{'X-Money':'test'}, headersOut:{},
  return(status, body) { assert.equal(status, 200); this.key = JSON.parse(body).key }}
await ingest.endpoint(auth)
async function simulate(amount, hoursAgo, priorCurrency = 'INR') {
  const request = {
    method:'POST', headersIn:{Authorization:'Bearer ' + auth.key}, headersOut:{},
    requestText: JSON.stringify({amount, merchant:'Demo Cafe', card:'Axis Demo'}),
    return(status) {this.status = status},
    async subrequest(path, opts) {
      const reply = data => ({status:200, responseText:JSON.stringify({data})})
      if (path.endsWith('/accounts/1/transactions')) {
        if (hoursAgo == null) return reply([])
        const prior = {destination_name:'Demo Cafe', amount:'100.00', currency_code:priorCurrency,
          date:new Date(Date.now() - hoursAgo * 3600000).toISOString()}
        return reply([{attributes:{transactions:[prior]}}])
      }
      if (path.endsWith('/search/accounts')) return reply([])
      if (path.endsWith('/accounts')) return reply(opts.args.includes('liabilities') ?
        [{id:'1',attributes:{name:'Axis Demo',currency_code:'INR'}}] : [])
      if (path.endsWith('/preferences/money_cards')) return {status:404,responseText:'{}'}
      if (path.endsWith('/transactions') && opts.method === 'POST') {
        this.entry = JSON.parse(opts.body).transactions[0]
        return reply({})
      }
      throw new Error('Unexpected mock path ' + path)
    }
  }
  await ingest.endpoint(request)
  assert.ok([200,409].includes(request.status))
  const t = request.entry
  console.log(`[${amount}], prior=${hoursAgo == null ? 'none' : hoursAgo+'h ago'} -> ${request.status} ${t ? t.type+' '+t.amount : 'duplicate suppressed'}`)
}
for (const amount of ['₹1,23,456.78','INR 425.50','−₹425.50','₹100.00']) await simulate(amount)
await simulate('₹100.00', 6)
await simulate('₹100.00', 13)
const accounts = [{name:'Axis Demo',number:'1234'}, {name:'HSBC Demo',number:'9876'}]
console.log('Synthetic Wallet label "Axis Visa 9876" ->', ingest.matchAccount(accounts, 'Axis Visa 9876')?.name)
