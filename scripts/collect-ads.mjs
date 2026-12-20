import {readFileSync,writeFileSync,mkdirSync,readdirSync,statSync,renameSync} from 'node:fs'
import {join,resolve} from 'node:path'
import {homedir} from 'node:os'
import {pathToFileURL} from 'node:url'
import {nearby} from './orlando-sources.mjs'
import {stage} from './ad-queue.mjs'

const fields='banner,market,product,pack,cents,terms,source_url,starts,ends,checked,audience'
export function parse(text){
 const [header,...lines]=text.replace(/^\uFEFF/,'').trimEnd().split(/\r?\n/)
 if(header!==fields||!lines.length||lines.length>100) throw Error('Invalid CSV header or batch size')
 return lines.map(line=>{
   const values=[]
   let rest=line+','
   while(rest){
     const match=/^(?:"((?:[^"]|"")*)"|([^",]*)),/.exec(rest)
     if(!match)throw Error('Malformed CSV')
     values.push((match[1]??match[2]).replaceAll('""','"'))
     rest=rest.slice(match[0].length)
   }
   if(values.length!==11||!/^\d{1,6}$/.test(values[4]))throw Error('Invalid fields')
   values[4]=Number(values[4])
   return Object.fromEntries(fields.split(',').map((key,i)=>[key,values[i]]))
 })
}
export const sources={
 Publix:'https://www.publix.com/savings/weekly-ad',
 Walmart:'https://www.walmart.com/store/4588-orlando-fl',
 ALDI:'https://www.aldi.us/store/aldi/flyers/view/weekly/print',
 'Winn-Dixie':'https://www.winndixie.com/weeklyad',
 "Sam's Club":'https://www.samsclub.com/content/instant-savings',
 'Whole Foods Winter Park North':'https://www.wholefoodsmarket.com/sales-flyer?store-id=10580',
 'Whole Foods monthly':'https://www.wholefoodsmarket.com/newsletter',
 'Amazon Fresh online':'https://www.amazon.com/fmc/deals?almBrandId=QW1hem9uIEZyZXNo'
}
export function flyerWindows(html,today){
 const clean=html.replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,'').replace(/<[^>]+>/g,' ').replace(/\s+/g,' ')
 if(!clean.includes('Winter Park North'))throw Error('Store not confirmed')
 const year=Number(today.slice(0,4)),windows=new Set()
 for(const [,a,b,c,d] of clean.matchAll(/Valid (\d{1,2})\/(\d{1,2}) - (\d{1,2})\/(\d{1,2})\b/g)){
   for(const y of [year-1,year]){
     const start=new Date(Date.UTC(y,a-1,b)),end=new Date(Date.UTC(y+(+c<+a?1:0),c-1,d))
     if(start.getUTCMonth()!==a-1||end.getUTCMonth()!==c-1||end-start>45*86400000)continue
     const from=start.toISOString().slice(0,10),to=end.toISOString().slice(0,10)
     if(from<=today&&today<=to)windows.add(from+' through '+to)
   }
 }
 return [...windows]
}
export function freshLeads(html){
 const clean=html.replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,'').replace(/<[^>]+>/g,' ').replace(/&#x27;/g,"'").replace(/&amp;/g,'&').replace(/\s+/g,' ')
 const leads=new Map()
 for(const m of clean.matchAll(/\$(\d{1,3})\.(\d\d) \$ \1 \. \2 ([A-Za-z][^$<>@]{5,220}?)(?= \$\d+\.\d\d \$ )/g)){
   const product=m[3].split('|')[0].trim(),cents=Number(m[1]+m[2])
   if(!cents||product.length>120||!/\b\d+(?:\.\d+)? (?:oz|ounces?|ct|count|lb|pounds?|fl oz)\b/i.test(product)||/personalized|coupon|subscribe|delivery to|\d{7}/i.test(product))continue
   leads.set(product,{product,cents,scope:'Unverified delivery area and dates'})
   if(leads.size>=50)break
 }
 return [...leads.values()]
}
export function wholeFoodsDeals(html,today){
 const windows=flyerWindows(html,today)
 const text=html.replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,'').replace(/<[^>]+>/g,' ').replace(/\s+/g,' ')
 const out=[]
 for(const m of text.matchAll(/Valid (\d\d?\/\d\d?) - (\d\d?\/\d\d?) Exp\. [\d/]+ Sale Bug ([A-Za-z -]{3,90}) \* \$(\d+\.\d\d)(\/lb| ea) with Prime \$(\d+\.\d\d)\5 \$(\d+\.\d\d)(?:\/lb)?(?= (?:View All|Valid|$))/g)){
   const win=windows.find(w=>w.slice(5,10).replace('-','/')===m[1]&&w.slice(-5).replace('-','/')===m[2])
   if(!win||/ or |select|all |assorted/i.test(m[3])||+m[4]>+m[6]||+m[6]>+m[7])continue
   const [starts,ends]=win.split(' through ')
   out.push({banner:'Whole Foods Market',market:'Orlando',product:m[3],pack:m[5]==='/lb'?'1 lb':'1 ct',cents:Math.round(+m[6]*100),terms:'Winter Park North 10580. Public sale. Prime member $'+m[4]+m[5]+'. Regular $'+m[7]+m[5],audience:'public',source_url:sources['Whole Foods Winter Park North'],starts,ends,checked:today})
 }
 return out
}
export function collect(dir,today){
 const inbox=join(dir,'reviewed')
 mkdirSync(inbox,{recursive:true})
 const file=join(dir,'queue.json')
 let previous=[]
 try{previous=JSON.parse(readFileSync(file,'utf8'))}catch(e){if(e.code!=='ENOENT')throw e}
 const pending=readdirSync(inbox,{withFileTypes:true}).filter(f=>f.isFile()&&f.name.startsWith(today+'-')&&f.name.endsWith('.csv'))
 const batch=[]
 for(const f of pending){
   const path=join(inbox,f.name)
   if(statSync(path).size>150000)throw Error('Oversized file')
   batch.push(...parse(readFileSync(path,'utf8')))
   if(batch.length>100)throw Error('Daily CSV limit exceeded')
 }
 const {all,ready}=stage(previous,batch,today)
 const tmp=file+'.'+process.pid
 writeFileSync(tmp,JSON.stringify(all,null,2),{flag:'wx',mode:0o600})
 renameSync(tmp,file)
 return {today,files:pending.length,received:batch.length,staged:all.length,ready:ready.length,
   upcoming:all.filter(r=>r.starts>today).length,recheck:all.filter(r=>r.starts<=today&&r.checked!==today).length,
   retailers:Object.keys(sources).map(banner=>({banner,url:sources[banner],ready:ready.filter(r=>r.banner===(banner==='Amazon Fresh online'?'Amazon Fresh':banner==='Whole Foods Winter Park North'?'Whole Foods Market':banner)).length}))}
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
 const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/New_York'}).format(new Date())
 const dir=join(homedir(),'.pantrycents','private-ads')
 const report=collect(dir,today)
 if(process.argv.includes('--check-links')){
   try{report.openPrices=await nearby(today)}catch{report.openPrices={unavailable:true}}
   await Promise.all(report.retailers.map(async row=>{
     try{
       const flyer=row.banner==='Whole Foods Winter Park North'
       const response=await fetch(row.url,{method:flyer||row.banner.startsWith('Amazon Fresh')||row.banner==='Whole Foods monthly'?'GET':'HEAD',redirect:'manual',signal:AbortSignal.timeout(8000)})
       row.http=response.status
       if(flyer&&response.ok){
         const html=await response.text()
         row.possibleWindows=flyerWindows(html,today)
         row.candidates=wholeFoodsDeals(html,today)
       }else if(row.banner==='Amazon Fresh online'&&response.ok){
         row.discoveryOnly=freshLeads(await response.text())
       }else await response.body?.cancel()
     }catch{row.http='unavailable'}
   }))
 }
 writeFileSync(join(dir,'coverage-'+today+'.json'),JSON.stringify(report,null,2))
 console.log(report)
}
