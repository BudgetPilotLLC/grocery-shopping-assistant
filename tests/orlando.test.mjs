import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,writeFileSync,readFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {audit,baskets,stores} from '../scripts/pricing-audit.mjs'
import {parse,collect,flyerWindows} from '../scripts/collect-ads.mjs'

test('unavailable differs from confirmed empty',()=>{
 assert.equal(audit(null).verified,null)
 assert.equal(audit([]).verified,0)
 assert.equal(new Set(baskets.flat()).size,100)
 assert.equal(audit([]).pairs.length,500)
})
test('only reviewed package matches count and two complete stores qualify',()=>{
 const approved={},rows=[]
 baskets[0].forEach((item,i)=>{
   const upc=String(i).padStart(12,'0')
   approved[item]=upc
   for(const store_key of stores.slice(0,2))rows.push({upc,store_key,price:3,source:'receipt',
    captured_at:'2026-12-17Z',expires_at:'2026-12-20Z',package_qty:[1,12,20,16,52][i],package_unit:['gal','ct','oz','oz','fl oz'][i]})
 })
 const run=()=>audit(rows,approved,Date.parse('2026-12-18Z'))
 assert.equal(run().comparable,1)
 assert.equal(audit(rows,{},Date.parse('2026-12-18Z')).verified,0)
 rows[0].package_qty=2
 assert.equal(run().comparable,0)
 rows[1].expires_at='2026-12-18Z'
 assert.equal(run().verified,8)
})
test('dated CSV imports replay safely and errors preserve prior queue',()=>{
 const dir=mkdtempSync(join(tmpdir(),'pc-test-')), day='2026-12-18'
 collect(dir,day)
 const file=join(dir,'reviewed',day+'-sample.csv')
 const csv='banner,market,product,pack,cents,terms,source_url,starts,ends,checked,audience\nALDI,Orlando,"Milk, whole",1 gal,399,Public,https://www.aldi.us/,2026-12-17,2026-12-21,2026-12-18,public'
 assert.equal(parse(csv)[0].product,'Milk, whole')
 writeFileSync(file,csv)
 assert.equal(collect(dir,day).ready,1)
 assert.equal(collect(dir,day).staged,1)
 writeFileSync(file,csv.replace('399','3.99'))
 assert.throws(()=>collect(dir,day))
 assert.equal(JSON.parse(readFileSync(join(dir,'queue.json')))[0].cents,399)
})
test('weekly flyer dates are discovery hints only',()=>{
 assert.throws(()=>flyerWindows('Valid 12/16 - 12/24','2026-12-18'))
 assert.deepEqual(flyerWindows('Winter Park North Valid 12/29 - 1/4 Valid 1/8 - 1/12','2027-01-02'),['2026-12-29 through 2027-01-04'])
})
import {locations,barcode,candidates,nearby} from '../scripts/orlando-sources.mjs'
const now='2026-12-18'
const sample={id:42,date:now,product_code:'0072486002205',product:{quantity:'8.5 oz'},
 currency:'USD',price:0.6,type:'PRODUCT',price_is_discounted:false,receipt_quantity:1,proof:{type:'RECEIPT'},
 location:{osm_address_country_code:'US',osm_brand:'Publix',osm_address_postcode:'32839',
 osm_display_name:'Publix, 5265, S John Young Pkwy, Orlando, Orange County, Florida, 32839, United States'}}
test('directory, check digits and exact pack',()=>{
 assert.ok(locations().length>=60)
 assert.equal(barcode('0072486002205'),'072486002205')
 for(const bad of [72486002205,'000000000000','051000246377','1072486002205'])assert.equal(barcode(bad),null)
 assert.deepEqual(candidates([sample],now).review,[{store:'publix-605',upc:'072486002205',pack:'8.5 oz',
   cents:60,date:now,source:'https://prices.openfoodfacts.org/api/v1/prices/42'}])
})
test('no guesses for address, discount, multipack or stale evidence',()=>{
 for(const changes of [{date:'2026-12-11'},{date:'2026-12-19'},{price_is_discounted:true},{price:1.345},
   {receipt_quantity:2},{product:{quantity:'2 x 8.5 oz'}},{location:{...sample.location,
   osm_display_name:sample.location.osm_display_name.replace('S John Young Pkwy','Americana Boulevard')}}])
   assert.equal(candidates([{...sample,...changes}],now).review.length,0)
})
test('partial or unavailable feeds never imply complete coverage',async()=>{
 const page=await nearby(now,async()=>({ok:true,json:async()=>({total:51,items:[sample]})}))
 assert.equal(page.truncated,true)
 await assert.rejects(nearby(now,async()=>({ok:false})))
})
import {receiptReview} from '../scripts/receipt-review.mjs'
const ref={product:'Jiffy corn muffin mix',upc:'072486002205',qty:8.5,unit:'oz'}
const line={...ref,count:1,cents:79,unconditional:true}
const receipt={consent:true,day:now,store:'walmart-4588',zip:'32808',address:'3101 W Princeton St',items:[line]}
const check=changes=>receiptReview({...receipt,...changes},[ref],new Date('2026-12-18T20:00:00Z'))
test('redacted review preserves actual paid cents and does not echo private fields',()=>{
 const result=check({items:[{...line,other:'private'}]})
 assert.equal(result.review[0].cents,79)
 assert.equal(JSON.stringify(result).includes('private'),false)
})
test('reject unconfirmed receipts, branch conflicts and stale dates',()=>{
 for(const changes of [{consent:false},{day:'2026-12-11'},{day:'2026-12-19'},{store:'walmart-4425'},{zip:'32818'}])
   assert.throws(()=>check(changes))
})
test('ambiguous lines and conditional prices stay out of review',()=>{
 for(const change of [{count:2},{qty:17},{cents:0},{unconditional:false},{upc:'07248600220'},{product:'Honey'}])
   assert.deepEqual(check({items:[{...line,...change}]}).skipped,[1])
 assert.deepEqual(check({items:[line,line]}).skipped,[1,2])
})
test('operator batch is allowlisted, normalized and all-or-nothing',()=>{
 for(const s of locations()){
   const fields={store:s.key,zip:s.zip,address:s.street}
   if(s.banner==="Sam's Club"){assert.throws(()=>check(fields));continue}
   const result=check({...fields,items:[{...line,upc:'0072486002205',private:'ignore'}]})
   assert.deepEqual(result.batch.items,[line])
   assert.equal(result.batch.store,s.key)
 }
 assert.equal(check({items:[line,{...line,upc:'invalid'}]}).batch,undefined)
})

test('optional barcode preserves distinct products and requires a valid package',()=>{
 const milk={...line,upc:null,product:'Whole milk',qty:1,unit:'gal'}
 const result=check({items:[milk,{...milk,product:'Skim milk'}]})
 assert.equal(result.batch.items.length,2)
 assert.equal(result.batch.items[0].upc,null)
 for(const bad of [{qty:0},{unit:'unknown'},{upc:'bad'},{product:'phone 123456789'}])
   assert.deepEqual(check({items:[{...milk,...bad}]}).skipped,[1])
 assert.deepEqual(check({items:[milk,milk]}).skipped,[1,2])
})

test('audit accepts exact reviewed names with the correct pack and no UPC',()=>{
 const row={store_key:stores[0],product_name:'whole milk',package_qty:1,package_unit:'gal',upc:'',
   price:3.99,source:'receipt',captured_at:'2026-12-17Z',expires_at:'2026-12-20Z'}
 const run=r=>audit([r],{},Date.parse('2026-12-18Z')).verified
 assert.equal(run(row),1)
 assert.equal(run({...row,product_name:'almond milk'}),0)
 assert.equal(run({...row,package_qty:0.5}),1)
 assert.equal(run({...row,package_qty:0.75}),0)
})

import {wholeFoodsDeals} from '../scripts/collect-ads.mjs'
import {stage} from '../scripts/ad-queue.mjs'
test('Whole Foods stages the public price separately from Prime',()=>{
 const day='2026-12-19'
 const html='Winter Park North Valid 12/16 - 12/24 Exp. 12/24 Sale Bug Organic Apples * $3.29/lb with Prime $3.66/lb $3.99/lb View All'
 const rows=wholeFoodsDeals(html,day)
 assert.equal(stage([],rows,day).ready[0].cents,366)
 assert.equal(wholeFoodsDeals(html,'2026-12-25').length,0)
 assert.equal(wholeFoodsDeals(html.replace('Organic Apples','Apples or Pears'),day).length,0)
})

import {freshLeads} from '../scripts/collect-ads.mjs'
test('Fresh discovery requires matching price displays and cannot stage without evidence',()=>{
 const leads=freshLeads(' $1.92 $ 1 . 92 Amazon Grocery Pretzels 16 oz $4.79 $ 4 . 78 Bad 12 oz $2.10 $ 2 . 10 ')
 assert.equal(leads.length,1)
 assert.equal(leads[0].cents,192)
 assert.throws(()=>stage([],leads,'2026-12-19'))
})
test('Good Homes Plaza requires the exact Ocoee location, consent and no promotion',()=>{
 const home={store:'publix-405',zip:'34761',address:'8863 W Colonial Dr'}
 assert.equal(check(home).batch.store,home.store)
 assert.throws(()=>check({...home,zip:'32818'}))
 assert.throws(()=>check({...home,consent:false}))
 assert.equal(check({...home,items:[{...line,unconditional:false}]}).batch,undefined)
})
