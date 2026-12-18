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
 assert.equal(new Set(baskets.flat()).size,50)
 assert.equal(audit([]).pairs.length,150)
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
