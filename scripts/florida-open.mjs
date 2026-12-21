import {mkdirSync,writeFileSync,renameSync} from 'node:fs'
import {join} from 'node:path'
import {homedir} from 'node:os'
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
const url='https://prices.openfoodfacts.org/api/v1/prices?lat=27.8&lon=-81.7&radius_km=700&currency=USD&order_by=-date&size=100'
export function florida(p){
 const a=p.location?.osm_display_name
 if(p.currency!=='USD'||p.location?.osm_address_country_code!=='US'||!/, Florida, (32|33|34)\d{3}, United States$/.test(a)||!Number.isSafeInteger(p.id)||!Number.isSafeInteger(p.location_id)||p.duplicate_of!=null||!Number.isFinite(+p.price)||+p.price<=0||+p.price>9999||!/^\d{4}-\d\d-\d\d$/.test(p.date))return
 return {id:p.id,location:p.location_id,zip:a.split(', ').at(-2),date:p.date,cents:Math.round(+p.price*100),code:/^\d{8,14}$/.test(p.product_code)?p.product_code:null,review:true}
}
export async function refresh(){
 const dir=join(homedir(),'.pantrycents','open-data')
 mkdirSync(dir,{recursive:true})
 const rows=new Map()
 let complete=false
 for(let page=1;page<=5;page++){
  const r=await fetch(url+(page===1?'':'&page='+page),{redirect:'error',headers:{'User-Agent':'PantryCents/1.0 (support@edgebusinessventures.com)'},signal:AbortSignal.timeout(95000)})
  if(!r.ok)throw Error('Open Prices unavailable')
  const {items,total}=await r.json()
  if(!Array.isArray(items)||!Number.isSafeInteger(total))throw Error('Invalid page')
  for(const p of items){const v=florida(p);if(v)rows.set(v.id,v)}
  if(total<=100*page){complete=true;break}
 }
 const file=join(dir,'florida.json')
 writeFileSync(file+'.tmp',JSON.stringify({source:'Open Prices / Open Food Facts',license:'ODbL 1.0',checked:new Date(),complete,rows:[...rows.values()]},null,2))
 renameSync(file+'.tmp',file)
 console.log(rows.size,complete)
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url)await refresh()
