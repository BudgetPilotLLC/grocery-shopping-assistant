// MIT adaptations and exact upstream revisions: third_party/price-imports/README.md
import {createHash} from 'node:crypto'
import {baskets} from './pricing-audit.mjs'

// Flipp CLI unit-price.ts. Use US liquid measures; never turn a multipack into a single pack.
const measures={
 kg:['kg',1],g:['kg',.001],lb:['kg',.45359237],oz:['kg',.028349523125],
 l:['L',1],ml:['L',.001],gal:['L',3.785411784],'fl oz':['L',.0295735295625],ct:['unit',1]
}
const normalize=s=>s.trim().toLowerCase().replace(/[, ]+/g,' ')
 .replace(/\b(?:gallons?)\b/g,'gal').replace(/\bpounds?\b/g,'lb').replace(/\bounces?\b/g,'oz')
 .replace(/\bfluid oz\b/g,'fl oz').replace(/\b(?:counts?|pk|pack)\b/g,'ct')
 .replace(/(\d)(fl oz|gal|lb|oz|ct|ml|kg|g|l)\b/g,'$1 $2')
const labels=new Map(baskets.flat().map(label=>[normalize(label),label]))
export function matchItem(name){
 if(typeof name!=='string'||name.length>160)return
 return labels.get(normalize(name))
}
export function unitPrice(name,cents){
 if(typeof name!=='string'||name.length>160||!Number.isSafeInteger(cents)||cents<=0)return null
 const s=normalize(name)
 if(/\b(or|bundle|assorted|varieties)\b|[+&/]|(?:\d\s*[-–]\s*\d)/.test(s))return null
 const m=s.match(/(?:^| )(?:(\d{1,3})\s*[x×]\s*)?(\d{1,5}(?:\.\d{1,3})?) (fl oz|gal|kg|g|lb|oz|l|ml|ct)$/)
 if(!m||/\d\s*(?:fl oz|gal|kg|g|lb|oz|l|ml|ct)\b|\d\s*[x×]/.test(s.slice(0,m.index)))return null
 const [unit,factor]=measures[m[3]],amount=Number(m[1]??1)*Number(m[2])*factor
 if(!amount||unit==='unit'&&!Number.isInteger(amount))return null
 return {unit,dollars:Number((cents/100/amount).toFixed(4))}
}
const validDate=d=>typeof d==='string'&&/^\d{4}-\d\d-\d\d$/.test(d)&&Number.isFinite(Date.parse(d))&&new Date(d).toISOString().startsWith(d)
const money=x=>typeof x==='string'&&/^\$?\d{1,3}(?:\.\d{2})?$/.test(x)?Math.round(Number(x.replace('$',''))*100):0
const merchant=(a,b)=>typeof a==='string'&&normalize(a)===normalize(b)
export const formats=['groceries-mcp','flipp-cli','aldi']
export function importFeed(bytes,scope,store,day,format){
 // Scope is supplied independently by the operator, not by the catalog.
 if(!formats.includes(format)||scope?.store_key!==store.key||scope.zip!==store.zip||scope.street!==store.street||
  scope.channel!=='in_store'||scope.currency!=='USD'||scope.authorized!==true||scope.checked!==day||
  !validDate(scope.starts)||!validDate(scope.ends)||day<scope.starts||day>scope.ends||
  Date.parse(scope.ends)-Date.parse(scope.starts)>45*86400000||bytes.length>4e6||
  createHash('sha256').update(bytes).digest('hex')!==scope.sha256)throw Error('Missing or stale scope')
 const data=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes))
 function checkLocation(row){
  if(!row||typeof row!=='object'||Array.isArray(row))throw Error('Invalid row')
  for(const [field,value] of Object.entries({store_key:store.key,zip:store.zip,postal_code:store.zip,street:store.street,channel:'in_store',currency:'USD'})){
   if(Object.hasOwn(row,field)&&row[field]!==value)throw Error('Conflicting location or channel')
  }
 }
 if(!Array.isArray(data))checkLocation(data)
 const rows=[],conflicts=[],held={conditional:0,unmatched:0,invalid:0}
 function accept(name,cents,conditional){
  if(conditional||store.key.startsWith('sams-club-')||scope.terms!=='unconditional'){held.conditional++;return}
  if(!Number.isInteger(cents)||cents<=0||cents>99999){held.invalid++;return}
  const label=matchItem(name)
  if(!label){held.unmatched++;return}
  rows.push({store_key:store.key,label,cents})
 }
 if(format==='groceries-mcp'){
  if(!merchant(data.store,store.banner)||!['Publix','ALDI'].includes(store.banner)||
    !validDate(data.week_starting)||data.week_starting>day||Date.parse(day)-Date.parse(data.week_starting)>6*86400000||
    typeof data.fetched_at!=='string'||!/(Z|[+-]\d\d:\d\d)$/.test(data.fetched_at)||
    new Intl.DateTimeFormat('sv-SE',{timeZone:'America/New_York'}).format(new Date(data.fetched_at))!==day)throw Error('Wrong weekly snapshot')
  for(const bucket of ['bogos','sale_items','other']){
   const list=data.deals[bucket]
   if(!Array.isArray(list)||list.length>2000)throw Error('Invalid bucket')
   for(const r of list){
    checkLocation(r)
    const m=typeof r?.text==='string'&&r.text.length<200&&r.text.match(/^(.+?) — \$(\d{1,3}\.\d\d)(?: ea)?$/)
    accept(m?.[1],money(r?.price),bucket!=='sale_items'||r?.is_bogo||r?.half_price!=null||!m||money(m[2])!==money(r.price))
   }
  }
 }else{
  if(!Array.isArray(data)||data.length>10000)throw Error('Invalid listing')
  for(const r of data){
   checkLocation(r)
   if(format==='aldi'){
    if(store.banner!=='ALDI')throw Error('Wrong chain')
    // Matt Stiles catalog projection. price_unit is a comparison basis, never a package size.
    const {name,formatted_price,sku}=r
    accept(name,money(formatted_price),!sku||r.is_bogo||r.member_only||r.coupon||r.discount||r.promotion||r.out_of_stock||r.terms)
   }else{
    if(!merchant(r.merchant_name??r.merchant,store.banner)||r.merchant&& !merchant(r.merchant,store.banner)||r.item_type!=='flyer'||
     !validDate(r.valid_from)||!validDate(r.valid_to)||r.valid_from>day||r.valid_to<day||
     typeof r.current_price!=='number'){held.invalid++;continue}
    accept(r.name,money(r.current_price.toFixed(2)),r.current_price!==Number(r.current_price.toFixed(2))||
      r.pre_price_text||r.post_price_text||r.sale_story||r.is_bogo||r.coupon||r.member_only)
   }
  }
 }
 return {rows,conflicts,held}
}
