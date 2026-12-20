import {readFileSync,writeFileSync,mkdirSync} from 'node:fs'
import {homedir} from 'node:os'
import {resolve,join} from 'node:path'
import {pathToFileURL} from 'node:url'

export const stores=['walmart-4588','aldi-fl-32808-1768','walmart-4425']
export const baskets=[
 'Whole milk 1 gal|Large eggs 12 ct|White bread 20 oz|Salted butter 16 oz|Orange juice 52 fl oz',
 'Spaghetti 16 oz|Marinara 24 oz|Parmesan grated 8 oz|Diced tomatoes 14.5 oz|Garlic bread 10 oz',
 'White rice 32 oz|Black beans 15 oz|Salsa 16 oz|Flour tortillas 10 ct|Shredded cheddar 8 oz',
 'Rolled oats 42 oz|Peanut butter creamy 16 oz|Grape jelly 18 oz|Honey 12 oz|Plain yogurt 32 oz',
 'Flour 5 lb|Sugar 4 lb|Baking soda 16 oz|Chocolate chips 12 oz|Vegetable oil 48 fl oz',
 'Frozen peas 12 oz|Frozen corn 12 oz|Frozen broccoli 12 oz|Frozen strawberries 16 oz|Vanilla ice cream 48 fl oz',
 'Tuna in water 5 oz|Mayonnaise 30 fl oz|Mustard 8 oz|Dill pickles 24 fl oz|Saltines 16 oz',
 'Coca-Cola original 2 l|Apple juice 64 fl oz|Ground coffee 12 oz|Black tea 100 ct|Spring water 1 gal',
 'Chicken broth 32 fl oz|Kidney beans 15 oz|Tomato paste 6 oz|Elbow macaroni 16 oz|Iodized salt 26 oz',
 'Dish soap 24 fl oz|Trash bags kitchen 40 ct|Paper towels 6 ct|Sandwich bags 100 ct|Aluminum foil rolls 1 ct'
].map(s=>s.split('|'))
const items=baskets.flat()
export function audit(rows,approved={},now=Date.now()){
 const lookup=new Map()
 for(const [item,upc] of Object.entries(approved)){
   if(!items.includes(item)||typeof upc!=='string'||!/^\d{12}$/.test(upc)||lookup.has(upc)) throw Error('Invalid mapping')
   lookup.set(upc,item)
 }
 const pairs=stores.flatMap(store=>items.map(item=>({store,item,status:rows===null?'unavailable':'missing'})))
 const index=new Map(pairs.map(p=>[p.store+'|'+p.item,p]))
 const review=[]
 for(const r of rows??[]){
   if(!stores.includes(r.store_key)) continue
   const description=[r.product_name?.trim(),Number(r.package_qty),r.package_unit].join(' ').toLowerCase()
   const item=lookup.get(r.upc)??(!r.upc?items.find(name=>name.toLowerCase()===description):undefined)
   const key=r.store_key+'|'+item
   const start=Date.parse(r.captured_at),end=Date.parse(r.expires_at)
   if(!item){review.push({store:r.store_key,upc:r.upc,name:r.product_name,qty:r.package_qty,unit:r.package_unit});continue}
   const p=index.get(key)
   const valid=item.endsWith(' '+Number(r.package_qty)+' '+r.package_unit)&&
     ['receipt','shelf','weekly_ad'].includes(r.source)&&Number(r.price)>0&&Number.isFinite(Number(r.price))&&
     start<=now&&end>now&&end-start<=7*86400000
   p.status=p.status!=='missing'?'conflict':valid?'verified':end<=now?'expired':'review'
 }
 const complete=baskets.map(b=>stores.filter(s=>b.every(i=>index.get(s+'|'+i).status==='verified')))
 return {version:1,asOf:new Date(now),targets:150,verified:rows===null?null:pairs.filter(p=>p.status==='verified').length,
   comparable:rows===null?null:complete.filter(s=>s.length>=2).length,complete,baskets,review,pairs}
}
async function live(){
 const {PANTRYCENTS_SUPABASE_ANON_KEY:apikey,PANTRYCENTS_USER_JWT:token}=process.env
 if(!apikey||!token)return null
 const rows=[]
 for(let offset=0;offset<10000;){
   const url=new URL('https://lrrzzznsdgclfdmdrsxp.supabase.co/rest/v1/fl_current_prices')
   url.search=new URLSearchParams({store_key:'in.('+stores.join(',')+')',order:'store_key,upc,product_name,package_qty,package_unit',limit:500,offset})
   const response=await fetch(url,{headers:{apikey,Authorization:'Bearer '+token},redirect:'error',signal:AbortSignal.timeout(15000)})
   if(!response.ok)throw Error('Price view HTTP '+response.status)
   const page=await response.json()
   if(!Array.isArray(page))throw Error('Invalid view')
   if(!page.length)return rows
   rows.push(...page);offset+=page.length
 }
 throw Error('Audit pagination limit')
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
 const dir=join(homedir(),'.pantrycents','audit')
 mkdirSync(dir,{recursive:true})
 const read=f=>JSON.parse(readFileSync(f,'utf8').replace(/^\uFEFF/,''))
 const rows=process.argv[2]&&process.argv[2]!=='--live'?read(process.argv[2]):await live()
 if(rows!==null&&!Array.isArray(rows))throw Error('Expected view export array')
 const result=audit(rows,process.argv[3]?read(process.argv[3]):{})
 const source=process.argv[2]&&process.argv[2]!=='--live'?'export':rows===null?'unavailable':'live'
 const file=join(dir,source+'-'+result.asOf.toISOString().slice(0,10)+'.json')
 writeFileSync(file,JSON.stringify({source,...result},null,2))
 console.log({file,source,rows:rows?.length,verified:result.verified,comparable:result.comparable,review:result.review.length})
}
