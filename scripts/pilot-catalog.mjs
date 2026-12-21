import {formats,importFeed,matchItem,unitPrice} from './partner-imports.mjs'
import {baskets,stores} from './pricing-audit.mjs'
import {locations} from './orlando-sources.mjs'
import {readFileSync,existsSync,mkdirSync,writeFileSync,renameSync,lstatSync} from 'node:fs'
import {join} from 'node:path'

const directory=[...locations(),{key:'publix-405',banner:'Publix',street:'8863 W Colonial Dr',zip:'34761',city:'Ocoee'}]
export const pilot=stores.map(key=>directory.find(s=>s.key===key))
const items=baskets.flat()
if(pilot.some(s=>!s)||new Set(items).size!==100)throw Error('Pilot directory mismatch')
export function extract(html,store,day){
 const matches=new Map()
 for(const tag of html.matchAll(/<script\b[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi)){
  let data
  try{data=JSON.parse(tag[1])}catch{continue}
  const stack=[data]
  while(stack.length){
   const v=stack.pop()
   if(!v||typeof v!=='object')continue
   if(Array.isArray(v)){for(const child of v)stack.push(child);continue}
   for(const k of ['@graph','itemListElement','item','mainEntity'])if(v[k])stack.push(v[k])
   if(v['@type']!=='Product'||typeof v.name!=='string')continue
   const label=matchItem(v.name)
   if(!label)continue
   for(const o of [v.offers].flat()){
    const a=o?.availableAtOrFrom?.address
    if(o?.['@type']!=='Offer'||!a||a.addressLocality!==(store.city??'Orlando')||a.addressRegion!=='FL'||a.postalCode!==store.zip||a.streetAddress!==store.street)continue
    if(o.priceCurrency!=='USD'||!['string','number'].includes(typeof o.price)||!/^\d{1,3}(\.\d{1,2})?$/.test(o.price)||+o.price<=0)continue
    if(![o.validFrom,o.priceValidUntil].every(d=>typeof d==='string'&&/^\d{4}-\d\d-\d\d$/.test(d)&&Number.isFinite(Date.parse(d))&&new Date(d).toISOString().startsWith(d))||day<o.validFrom||day>o.priceValidUntil)continue
    if(!['https://schema.org/InStock','InStock'].includes(o.availability)||o.eligibleQuantity||o.eligibleTransactionVolume||o.validForMemberTier||o.priceSpecification||/coupon|membership|bogo|buy one|delivery|pickup|online only/i.test(o.description??''))continue
    if(!matches.has(label))matches.set(label,new Set())
    matches.get(label).add(Math.round(Number(o.price)*100))
   }
  }
 }
 const rows=[],conflicts=[]
 for(const [label,values] of matches){
  if(values.size!==1){conflicts.push(label);continue}
  rows.push({store_key:store.key,label,cents:[...values][0]})
 }
 return {rows,conflicts}
}

export const columns='store_key,zip,item,price_usd,starts,ends,channel,terms,stock'
export function csvCatalog(text,store,day){
 const [header,...lines]=text.replace(/^\uFEFF/,'').trimEnd().split(/\r?\n/)
 if(header!==columns||!lines.length||lines.length>500)throw Error('Unexpected catalog')
 const products=[]
 for(const line of lines){
  let rest=line+','
  const fields=[]
  while(rest){
   const m=/^(?:"((?:[^"]|"")*)"|([^",]*)),/.exec(rest)
   if(!m)throw Error('Malformed row')
   fields.push((m[1]??m[2]).replaceAll('""','"').trim())
   rest=rest.slice(m[0].length)
  }
  const [key,zip,name,price,validFrom,priceValidUntil,channel,terms,stock]=fields
  if(fields.length!==9||key!==store.key||zip!==store.zip)throw Error('Branch mismatch')
  if(channel!=='in_store'||terms!=='unconditional'||stock!=='in_stock')continue
  products.push({'@type':'Product',name,offers:{'@type':'Offer',price,priceCurrency:'USD',validFrom,priceValidUntil,
   availability:'InStock',availableAtOrFrom:{address:{streetAddress:store.street,addressLocality:store.city??'Orlando',addressRegion:'FL',postalCode:zip}}}})
 }
 return extract('<script type="application/ld+json">'+JSON.stringify(products).replaceAll('<','\\u003c')+'</script>',store,day)
}
function mergeFeeds(feeds){
 const seen=new Map(),conflicts=new Set(feeds.flatMap(f=>f.conflicts))
 for(const row of feeds.flatMap(f=>f.rows)){
  if(seen.has(row.label)&&seen.get(row.label).cents!==row.cents)conflicts.add(row.label)
  seen.set(row.label,row)
 }
 return {rows:[...seen.values()].filter(r=>!conflicts.has(r.label)),conflicts:[...conflicts]}
}

export function collectPilot(dir,day){
 const folder=join(dir,'authorized',day)
 mkdirSync(folder,{recursive:true})
 const report={}
 for(const store of pilot){
  const files=['.html','.csv',...formats.map(v=>'.'+v+'.json')].map(ext=>join(folder,store.key+ext)).filter(f=>existsSync(f))
  const r=report[store.key]={status:'no authorized file',targets:100,rows:[],conflicts:[]}
  if(!files.length)continue
  try{

   function read(f,max){
    const info=lstatSync(f)
    if(!info.isFile()||info.size>max)throw Error('Not a regular bounded file')
    return readFileSync(f)
   }
   const feeds=files.map(f=>{
    const format=formats.find(v=>f.endsWith('.'+v+'.json'))
    if(!format)return (f.endsWith('.csv')?csvCatalog:extract)(read(f,8e6).toString('utf8'),store,day)
    const scope=join(dir,'approvals',day,store.key+'.'+format+'.json')
    return importFeed(read(f,4e6),JSON.parse(read(scope,4096).toString('utf8')),store,day,format)
   })
   const combined=mergeFeeds(feeds)
   const held=feeds.filter(f=>f.held).map(f=>f.held)
   const units=combined.rows.map(x=>({label:x.label,basis:unitPrice(x.label,x.cents)}))
   Object.assign(r,combined,{status:'checked',held,units})
   if(store.key==='sams-club-6218'){
    r.status='membership review only'
    r.review=r.rows
    r.rows=[]
   }
  }catch{r.status='file unavailable'}
 }
 const out=join(dir,'pilot-'+day+'.json')
 writeFileSync(out+'.tmp',JSON.stringify(report,null,2))
 renameSync(out+'.tmp',out)
 return report
}
