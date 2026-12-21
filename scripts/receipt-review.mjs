import {readFileSync} from 'node:fs'
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'
import {pilot} from './pilot-catalog.mjs'
import {barcode,locations} from './orlando-sources.mjs'

// Input is a deliberately minimal, opt-in transcription. Never pass receipt images or payment data.
export function receiptReview(batch,refs,now=new Date()){
 if(batch?.consent!==true||!Array.isArray(batch.items)||batch.items.length<1||batch.items.length>50)
   throw Error('Confirm sharing of 1-50 redacted lines')
 const store=[...pilot,...locations()].find(s=>s.key===batch.store)
 if(!store||!['Walmart','Publix','ALDI','Winn-Dixie'].includes(store.banner)||batch.zip!==store.zip||batch.address!==store.street)
   throw Error('Check branch number, address and ZIP')
 const day=batch.day
 const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/New_York'}).format(now)
 if(typeof day!=='string'||!/^\d{4}-\d\d-\d\d$/.test(day)||!Number.isFinite(Date.parse(day))||
    new Date(day).toISOString().slice(0,10)!==day||day>today||Date.parse(day)+604800000<=now.getTime())
   throw Error('Receipt date unavailable or expired')
 const codes=batch.items.map(i=>barcode(i?.upc))
 const keys=batch.items.map((i,index)=>codes[index]||JSON.stringify([typeof i?.product==="string"?i.product.trim().toLowerCase():null,i?.qty,i?.unit]))
 const review=[]
 const skipped=[]
 for(const [index,line] of batch.items.entries()){
   const code=codes[index]
   const noBarcode=line && (line.upc==null||line.upc==='')
   const generic=noBarcode && typeof line.product==='string' && line.product.length<=120 &&
     /[a-z]/i.test(line.product) && !/[@\x00-\x1f]|(\d[^a-z]*){7}|\b(customer|payment|card|address|cashier|name|phone|email|credit|debit|account|loyalty|coupon|savings|discount|bogo|total|tax)\b/i.test(line.product) &&
     Number.isFinite(line.qty)&&line.qty>0&&line.qty<=999999&&Number(line.qty.toFixed(3))===line.qty &&
     ['ct','oz','fl oz','lb','kg','g','ml','l','gal'].includes(line.unit)
   const matches=generic?[line]:refs.filter(r=>code&&r.upc===code&&r.product===line.product&&
     Number(r.qty)===line.qty&&r.unit===line.unit)
   if(matches.length!==1||keys.indexOf(keys[index])!==keys.lastIndexOf(keys[index])||line.count!==1||
      line.unconditional!==true||!Number.isInteger(line.cents)||line.cents<1||line.cents>999999){
     skipped.push(index+1)
     continue
   }
   review.push({store:store.key,day,source:'receipt',product:matches[0].product,upc:code,
     size:String(line.qty),unit:matches[0].unit,cents:line.cents})
 }
 const result={review,skipped}
 if(review.length&&!skipped.length){
   result.batch={store:store.key,zip:store.zip,address:store.street,consent:true,day,
     items:review.map(({product,upc,size,unit,cents})=>({product,upc,qty:Number(size),unit,cents,count:1,unconditional:true}))}
 }
 return result
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
 try{
   const {batch,refs}=JSON.parse(readFileSync(0,'utf8').replace(/^\uFEFF/,''))
   console.log(JSON.stringify(receiptReview(batch,refs),null,2))
 }catch{
   console.error('Review failed. Check input, consent, address, ZIP and date.')
   process.exitCode=1
 }
}
