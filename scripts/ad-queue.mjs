/** Private staging for dated circulars. Never store mail, customer IDs or link parameters. */
import {readFileSync, writeFileSync, existsSync, mkdirSync, renameSync} from 'node:fs'
import {homedir} from 'node:os'
import {join,resolve} from 'node:path'
import {pathToFileURL} from 'node:url'

const domains = new Map([
  ['Amazon Fresh','amazon.com'],['Whole Foods Market','wholefoodsmarket.com'],['Publix','publix.com'], ['Walmart','walmart.com'], ['ALDI','aldi.us'],
  ['Winn-Dixie','winndixie.com'], ["Sam's Club",'samsclub.com']
])
function day(s) {
  if (typeof s !== 'string' || !/^\d{4}-\d\d-\d\d$/.test(s)) throw Error('Expected ISO date')
  const d = new Date(s)
  if (d.toISOString().slice(0,10) !== s) throw Error('Invalid calendar date')
  return d.getTime()/86400000
}

export function stage(previous, batch, today) {
  const now = day(today)
  const rows = new Map()
  const seen = new Map()
  if (!Array.isArray(batch) || batch.length > 100) throw Error('Expected up to 100 offers')
  for (const [items,incoming] of [[previous,false],[batch,true]]) {
    for (const r of items) {
      const {banner,market,product,pack,cents,terms,source_url,starts,ends,checked,audience} = r
      const start=day(starts), end=day(ends)
      if (!incoming && end<now) continue
      if (end<now || end<start || end-start>45 || start>now+45 ||
          day(checked)>now || (incoming && checked!==today)) throw Error('Invalid offer window or check date')
      if (!domains.has(banner) || !['Orlando','Tampa','Florida','US'].includes(market) ||
          !Number.isInteger(cents) || cents<1 || cents>999999) throw Error('Invalid market, banner or price')
      if (!['public','member'].includes(audience) ||
          (banner==="Sam's Club" && audience!=='member') ||
          (audience==='member' && !/\bmember\b/i.test(terms))) throw Error('Check audience and membership terms')
      for (const [s,min,max] of [[product,2,120],[pack,1,48],[terms,2,180]]) {
        if (typeof s!=='string' || s.trim().length<min || s.length>max ||
            /[@\x00-\x1f]|https?:|personalized|just for you|one.time code|account.only|targeted|unique code|\d{10,}/i.test(s))
          throw Error('Unsafe or invalid offer text')
      }
      const u=new URL(source_url)
      const approvedSource = (banner==='Amazon Fresh' && source_url==='https://www.amazon.com/fmc/deals?almBrandId=QW1hem9uIEZyZXNo') ||
        (banner==='Whole Foods Market' && source_url==='https://www.wholefoodsmarket.com/sales-flyer?store-id=10580')
      if (banner==='Amazon Fresh' && !approvedSource) throw Error('Use the Fresh deals page')
      const publicWithPrime = banner==='Whole Foods Market' && /^Winter Park North 10580\. Public sale\. Prime member \$[0-9]+\.[0-9]{2}(?: ea|\/lb)\. Regular \$[0-9]+\.[0-9]{2}(?: ea|\/lb)$/.test(terms)
      if (/\bprime\b/i.test(terms) && audience!=='member' && !publicWithPrime) throw Error('Prime deals require member terms')
      if (!approvedSource && (u.protocol!=='https:' || ![domains.get(banner),'www.'+domains.get(banner)].includes(u.host)
          || u.origin+u.pathname!==source_url || u.username || u.password || !/^\/[a-zA-Z0-9/_-]*$/.test(u.pathname)
          || source_url.length>500 || /unsubscribe|login|account|[a-z0-9]{24}/i.test(u.pathname)))
        throw Error('Use a canonical public retailer page')
      const id=JSON.stringify([banner,market,product.trim().toLowerCase(),pack.trim().toLowerCase(),starts])
      const row={banner,market,product:product.trim(),pack:pack.trim(),cents,terms:terms.trim(),source_url,starts,ends,checked,audience}
      if (incoming && seen.has(id) && seen.get(id)!==JSON.stringify(row)) throw Error('Conflicting offers in batch')
      if (incoming) seen.set(id,JSON.stringify(row))
      rows.set(id,row)
    }
  }
  const all=[...rows.values()].sort((a,b)=>a.ends.localeCompare(b.ends))
  const ready=all.filter(r=>r.starts<=today && r.checked===today).map(({audience,...lead})=>lead)
  return {all,ready}
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href===import.meta.url) {
  const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/New_York'}).format(new Date())
  const dir=join(homedir(),'.pantrycents','private-ads')
  const file=join(dir,'queue.json')
  const old=existsSync(file)?JSON.parse(readFileSync(file,'utf8')):[]
  const input=process.argv.includes('--add')?JSON.parse(readFileSync(0,'utf8').replace(/^\uFEFF/,'')):[]
  const {all,ready}=stage(old,input,today)
  mkdirSync(dir,{recursive:true})
  writeFileSync(file+'.tmp',JSON.stringify(all,null,2),{mode:0o600})
  renameSync(file+'.tmp',file)
  console.log(JSON.stringify({today,ready,recheck:all.filter(r=>r.starts<=today && r.checked!==today),
    upcoming:all.filter(r=>r.starts>today)},null,2))
}
