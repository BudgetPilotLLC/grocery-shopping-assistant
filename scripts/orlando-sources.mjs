import {readFileSync} from 'node:fs'

// Only read the versioned store inserts. Never execute supplier input.
export function locations(){
 const stores=[]
 for(const file of ['20261218014458_orlando_grocery_locations','20261218150000_orlando_matching']){
   const sql=readFileSync(new URL('../supabase/migrations/'+file+'.sql',import.meta.url),'utf8')
   for(const m of sql.matchAll(/\('pantrycents','([\w-]+)','((?:''|[^'])+)','Orlando, ([^']+)','FL','(\d{5})',\s*'([^']+)'/g)){
     stores.push({key:m[1],banner:m[2].replaceAll("''","'"),street:m[3],zip:m[4],url:m[5]})
   }
 }
 if(!stores.length||new Set(stores.map(s=>s.key)).size!==stores.length)throw Error('Invalid store directory')
 return stores
}
export function barcode(code){
 if(typeof code!=='string')return null
 const upc=code.replace(/^0(?=\d{12}$)/,'')
 if(!/^\d{12}$/.test(upc)||/^0+$/.test(upc))return null
 return [...upc].reduce((n,d,i)=>n+d*(i%2?1:3),0)%10===0?upc:null
}
function norm(s){
 return String(s).toLowerCase().replace(/[.,]/g,' ').replace(/\s+/g,' ').trim()
}
export function candidates(items,today,stores=locations()){
 const review=[],skipped={}
 const skip=reason=>{skipped[reason]=(skipped[reason]||0)+1}
 for(const p of items){
   const age=(Date.parse(today)-Date.parse(p.date))/86400000
   if(!Number.isInteger(age)||age<0||age>=7||new Date(p.date).toISOString().slice(0,10)!==p.date){skip('date');continue}
   const upc=barcode(p.product_code)
   const cents=Math.round(Number(p.price)*100)
   if(!upc||p.currency!=='USD'||p.type!=='PRODUCT'||p.duplicate_of!=null||
     p.price_is_discounted!==false||p.discount_type||p.price_per||![null,1].includes(p.receipt_quantity)||
     !Number.isSafeInteger(p.id)||!['PRICE_TAG','RECEIPT','SHOP_IMPORT'].includes(p.proof?.type)||
     !(cents>0&&cents<=999999)||Math.abs(Number(p.price)*100-cents)>0.000001){skip('offer');continue}
   const l=p.location
   const matches=stores.filter(s=>l?.osm_address_country_code==='US'&&l.osm_address_postcode===s.zip&&
     norm(l.osm_brand||l.osm_name)===norm(s.banner)&&
     norm(l.osm_display_name)===norm(s.banner+' '+s.street+' Orlando Orange County Florida '+s.zip+' United States'))
   if(matches.length!==1){skip('address');continue}
   const pack=normPack(p.product?.quantity)
   if(!pack){skip('pack');continue}
   review.push({store:matches[0].key,upc,pack,cents,date:p.date,source:'https://prices.openfoodfacts.org/api/v1/prices/'+p.id})
 }
 return {review,skipped}
}
function normPack(s){
 const m=/^([1-9]\d{0,5}(?:\.\d{1,3})?|0\.\d{1,3})\s*(oz|fl oz|lb|g|kg|ml|l|ct|gal)$/i.exec(String(s).trim())
 return m&&Number(m[1])>0?Number(m[1])+' '+m[2].toLowerCase():null
}
export async function nearby(today,request=fetch){
 const since=new Date(Date.parse(today)-6*86400000).toISOString().slice(0,10)
 const url=new URL('https://prices.openfoodfacts.org/api/v1/prices')
 url.search=new URLSearchParams({lat:28.5383,lon:-81.3792,radius_km:35,currency:'USD',order_by:'-date',size:50})
 const r=await request(url,{signal:AbortSignal.timeout(12000),redirect:'error'})
 if(!r.ok)throw Error('Open Prices unavailable')
 const {items,total}=await r.json()
 if(!Array.isArray(items)||!Number.isSafeInteger(total)||total<items.length||items.length>100)throw Error('Unexpected page')
 return {since,total,truncated:total>items.length,...candidates(items,today)}
}
