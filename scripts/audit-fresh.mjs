import {readFileSync} from 'node:fs'
import {resolve} from 'node:path'
import {pathToFileURL} from 'node:url'

export function audit(rows,html){
 const visible=html.replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1>/gi,'')
 const areas=[...visible.matchAll(/Delivering to ([A-Za-z ]+ \d{5})/g)]
 const local=areas.length>0&&areas.every(m=>m[1]==='Orlando 32818')
 const cards=new Map()
 for(const fragment of visible.split('id="alm-cards-desktop-link-location-').slice(1)){
  const id=fragment.match(/^([A-Z0-9]{10})"/)?.[1]
  if(!id||!fragment.slice(0,750).includes('/dp/'+id+'?'))continue
  const body=fragment.slice(fragment.indexOf('>')+1).replace(/<[^>]+>/g,' ').replace(/&amp;/g,'&').replace(/&#x27;/g,"'").replace(/\s+/g,' ').trim()
  const price=body.match(/^\$(\d{1,3})\.(\d\d) \$ \1 \. \2 (.+)$/)
  const group=cards.get(id)??[]
  group.push(price?{cents:Number(price[1]+price[2]),checkout:/^Save \d{1,2}% at checkout › /.test(price[3]),promo:/^\$\d+\.\d\d \d{1,2}% off /.test(price[3]),title:price[3].replace(/^Save \d{1,2}% at checkout › /,'').replace(/^\$\d+\.\d\d \d{1,2}% off /,'')}:null)
  cards.set(id,group)
 }
 return rows.map(({asin,label,cents,delivery_zip})=>{
  const found=cards.get(asin)??[]
  const status=!local||delivery_zip!=='32818'?'wrong area':!found.length?'missing':
   found.some(x=>!x||!x.title.startsWith(label))?'ambiguous product':
   found.some(x=>x.cents!==cents)?'price mismatch':found.some(x=>x.checkout)?'checkout discount':found.some(x=>x.promo)?'same promotional price':'same advertised price'
  return {asin,status,display_allowed:false}
 })
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
 throw Error('Remote retailer auditing paused pending permission')
}
