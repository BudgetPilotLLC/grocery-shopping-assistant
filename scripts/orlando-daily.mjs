import {collectPilot} from './pilot-catalog.mjs'
import {locations} from './orlando-sources.mjs'
export function branchOffers(html,banner,day){
 const directory=locations().filter(s=>s.banner===banner)
 const result=new Map(), conflicts=new Set()
 for(const tag of html.matchAll(/<script\b[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi)){
  let data
  try{data=JSON.parse(tag[1])}catch{continue}
  for(const item of [data].flat().flatMap(v=>v?.['@graph']??[v])){
   if(item?.['@type']!=='Product'||typeof item.name!=='string'||item.name.length>120||/@|https?:|\d{10}/i.test(item.name))continue
   for(const offer of [item.offers].flat()){
    const a=offer?.availableAtOrFrom?.address
    if(!a||a.addressLocality!=='Orlando'||a.addressRegion!=='FL'||offer.priceCurrency!=='USD'||!/^\d{1,3}(\.\d\d?)?$/.test(offer.price)||+offer.price<=0)continue
    const matches=directory.filter(s=>s.street===a.streetAddress&&s.zip===a.postalCode)
    if(matches.length!==1||offer.priceValidUntil&&offer.priceValidUntil<day)continue
    const store_key=matches[0].key,cents=Math.round(offer.price*100)
    const key=store_key+'|'+item.name
    if(result.has(key)&&result.get(key).cents!==cents)conflicts.add(key)
    result.set(key,{store_key,label:item.name,cents})
   }
  }
 }
 return [...result].filter(([k])=>!conflicts.has(k)).map(([,v])=>v).slice(0,50)
}
import {mkdirSync,writeFileSync,renameSync} from 'node:fs'
import {homedir} from 'node:os'
import {join,resolve} from 'node:path'
import {pathToFileURL} from 'node:url'

export function delivery(html){
 const visible=html.replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,'')
 const areas=[...visible.matchAll(/Delivering to ([A-Za-z ]+ \d{5})/g)]
 if(!areas.length||areas.some(m=>m[1]!=='Orlando 32818'))return []
 const rows=new Map(),bad=new Set()
 for(const fragment of visible.split('id="alm-cards-desktop-link-location-').slice(1)){
  const asin=fragment.match(/^([A-Z0-9]{10})"/)?.[1]
  const card=fragment.slice(0,9000)
  if(!asin||!card.slice(0,750).includes('/dp/'+asin+'?'))continue
  const label=card.match(/<img alt="([^"]+)"/)?.[1]?.split('|')[0].trim().replaceAll('&amp;','&').replaceAll('&#x27;',"'")
  const text=card.replace(/<[^>]+>/g,' ').replace(/\s+/g,' ')
  const price=text.match(/\$(\d{1,3})\.(\d\d) \$ \1 \. \2 /)
  if(!label||label.length>120||!price||!text.includes(label.slice(0,10))||/coupon|subscribe|@|https:|\d{8}/i.test(label)||!/[0-9] (oz|ounces?|ct|count|lb|pounds?|fl oz)\b/i.test(label))continue
  const cents=Number(price[1]+price[2])
  if(!cents||rows.has(asin)&&rows.get(asin).cents!==cents)bad.add(asin)
  rows.set(asin,{asin,label,cents})
 }
 return [...rows.values()].filter(r=>!bad.has(r.asin)).slice(0,50)
}
export async function run(){
 const dir=join(homedir(),'.pantrycents','orlando-daily')
 mkdirSync(dir,{recursive:true})
 const day=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/New_York'}).format(new Date())
 const report=collectPilot(dir,day)
 const path=join(dir,day+'.json')
 writeFileSync(path+'.tmp',JSON.stringify({day,policy:"scoped-files-only",report}))
 renameSync(path+'.tmp',path)
 console.log(day,Object.values(report).reduce((n,r)=>n+r.rows.length,0))
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url)await run()
