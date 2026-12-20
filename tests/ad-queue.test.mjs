import test from 'node:test'
import assert from 'node:assert/strict'
import {stage} from '../scripts/ad-queue.mjs'
const today='2026-12-18'
const ad={banner:'Publix',market:'Orlando',product:'Test product',pack:'12 oz',cents:299,terms:'Regular ad',audience:'public',source_url:'https://www.publix.com/savings/weekly-ad',starts:'2026-12-01',ends:'2026-12-31',checked:today}
test('monthly leads deduplicate, require fresh verification and expire',()=>{
  const {all,ready}=stage([], [ad,ad],today)
  assert.equal(ready.length,1)
  assert.equal('audience' in ready[0],false)
  assert.equal(stage(all,[],'2026-12-31').ready.length,0)
  assert.equal(stage(all,[],'2027-01-01').all.length,0)
  assert.throws(()=>stage([], [ad,{...ad,cents:100}],today))
})
test('preview remains private until started and rechecked',()=>{
  const {all,ready}=stage([], [{...ad,starts:'2026-12-20'}],today)
  assert.equal(ready.length,0)
  assert.equal(stage(all,[],'2026-12-20').ready.length,0)
  assert.equal(stage(all,[{...all[0],checked:'2026-12-20'}],'2026-12-20').ready.length,1)
})
test('exclude personalized, untrusted and invalid records',()=>{
  for (const change of [{audience:'personal'},{terms:'Just for you'},{source_url:ad.source_url+'?id=7'},
    {source_url:'https://www.publix.com.evil.test/'},{ends:'2026-12-17'},{ends:'2027-02-01'},
    {audience:'member'},{cents:2.5},{starts:'2026-11-31'}])
    assert.throws(()=>stage([],[{...ad,...change}],today))
  const row={...ad,terms:'Member price',audience:'member',body:'ignored'}
  assert.equal('body' in stage([],[row],today).all[0],false)
})

test('Amazon grocery channels keep distinct sources and Prime conditions',()=>{
 const a={...ad,banner:'Amazon Fresh',source_url:'https://www.amazon.com/fmc/deals?almBrandId=QW1hem9uIEZyZXNo'}
 const b={...ad,banner:'Whole Foods Market',source_url:'https://www.wholefoodsmarket.com/sales-flyer?store-id=10580',terms:'Prime member',audience:'member'}
 assert.equal(stage([], [a,b],today).ready.length,2)
 for(const row of [{...b,audience:'public'},{...a,source_url:b.source_url},{...a,source_url:a.source_url+'&id=1'}])assert.throws(()=>stage([], [row],today))
})
