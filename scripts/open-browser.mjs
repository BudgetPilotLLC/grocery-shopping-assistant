import {createRequire} from 'node:module'
import {join,resolve} from 'node:path'
import {homedir} from 'node:os'
import {pathToFileURL} from 'node:url'
import {mkdirSync,writeFileSync,renameSync} from 'node:fs'
import {pilot} from './pilot-catalog.mjs'
import {locations} from './orlando-sources.mjs'
import {baskets} from './pricing-audit.mjs'
const root=join(homedir(),'.pantrycents')
const origin='https://prices.openfoodfacts.org'
const norm=s=>String(s).toLowerCase().replace(/[.,']/g,'').replace(/\beast\b/g,'e').replace(/\bwest\b/g,'w').replace(/\bboulevard\b/g,'blvd').replace(/\bstreet\b/g,'st').replace(/\s+/g,' ').trim()
const targets=[...pilot,locations().find(s=>s.key==='publix-1131')]
export function branch(l){
 const address=l?.osm_display_name?.split(', ')??[]
 if(l?.osm_address_country_code!=='US'||!Number.isSafeInteger(l.id)||l.id<1)return
 const matches=targets.filter(s=>s.zip===l.osm_address_postcode&&norm(s.banner)===norm(address[0])&&
  norm(s.street)===norm(address.slice(1,3).join(' '))&&address.slice(-5).join(', ')===(s.city??'Orlando')+', Orange County, Florida, '+s.zip+', United States')
 if(matches.length===1)return matches[0]
}
export function check(p,body,today){
 const s=branch(p.location)
 if(!s||p.location_id!==p.location.id||!Number.isSafeInteger(p.id))return
 const name=p.product?.product_name,pack=p.product?.quantity
 if(!name||typeof name!=='string'||name.length>120||/[@<>]|https?:/i.test(name)||p.currency!=='USD'||p.type!=='PRODUCT'||p.duplicate_of!=null||!/^\d{1,3}(\.\d{1,2})?$/.test(p.price)||+p.price<=0)return
 const lines=body.split(/\r?\n/).map(normLine=>normLine.trim()).filter(Boolean)
 if(!lines.some(x=>norm(x)===norm(s.banner+', '+(s.city??'Orlando')+' 🇺🇸'))||!lines.some(x=>norm(x.split(', ').slice(0,2).join(' '))===norm(s.street)))return
 const prices=lines.flatMap((x,i)=>x===name?[lines[i+1]?.match(/^\$(\d+\.\d\d)(?:\(|$)/)?.[1]]:[])
 if(!prices.length||prices.some(v=>Number(v)!==+p.price))return
 const age=(Date.parse(today)-Date.parse(p.date))/86400000
 const item=baskets.flat().find(x=>norm(x)===norm(name+' '+pack))
 const status=!Number.isInteger(age)||age<0||age>6?'historical or invalid date':
  p.price_is_discounted!==false||p.discount_type||p.price_per||![null,1].includes(p.receipt_quantity)||s.banner==="Sam's Club"?'terms review':!item?'pack or product review':'current lead'
 return {id:p.id,store_key:s.key,day:p.date,label:item??name,cents:Math.round(+p.price*100),status}
}
export async function collect(){
 const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/New_York'}).format(new Date())
 const out={today,source:'Open Prices / Open Food Facts',status:'unavailable',results:[],stores:{}}
 const dir=join(root,'orlando-daily')
 mkdirSync(dir,{recursive:true})
 let browser
 try{
  const {chromium}=createRequire(join(root,'browser','package.json'))('playwright-core')
  const matches=new Map()
  for(let page=1;page<=4;page++){
   const r=await fetch(origin+'/api/v1/prices?lat=28.5383&lon=-81.3792&radius_km=50&currency=USD&order_by=-date&size=100'+(page===1?'':'&page='+page),{signal:AbortSignal.timeout(25000),redirect:'error'})
   if(!r.ok)throw Error('API unavailable')
   const {items,total}=await r.json()
   if(!Array.isArray(items)||!Number.isSafeInteger(total))throw Error('Invalid API result')
   out.total=total
   out.truncated=total>page*100
   for(const p of items){
    const s=branch(p.location)
    if(!s)continue
    if(!matches.has(p.location.id))matches.set(p.location.id,[])
    matches.get(p.location.id).push(p)
   }
   if(!out.truncated)break
  }
  out.status=out.truncated?'partial':'checked'
  if(matches.size)browser=await chromium.launch({channel:'chrome',headless:true})
  for(const [id,rows] of matches){
   const p=await browser.newPage()
   try{
    await p.goto(origin+'/locations/'+id,{waitUntil:'domcontentloaded',timeout:18000})
    await p.waitForFunction(()=>/\$\d+\.\d\d/.test(document.body.innerText),null,{timeout:18000})
    if(new URL(p.url()).origin!==origin)throw Error('Unexpected origin')
    const body=await p.locator('body').innerText()
    const verified=rows.map(r=>check(r,body,today)).filter(Boolean)
    out.results.push(...verified)
    out.stores[id]={matched:verified.length,records:rows.length}
    if(verified.length!==rows.length)out.status='partial'
   }catch{out.status='partial';out.stores[id]='unavailable'}
   finally{await p.close()}
  }
 }catch(e){out.status='unavailable';out.reason=e.name}
 finally{await browser?.close()}
 const file=join(dir,'open-browser-'+today+'.json')
 writeFileSync(file+'.tmp',JSON.stringify(out,null,2));renameSync(file+'.tmp',file)
 return out
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url)console.log(await collect())
