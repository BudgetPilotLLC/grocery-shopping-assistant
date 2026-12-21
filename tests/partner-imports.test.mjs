import test from 'node:test'
import assert from 'node:assert/strict'
import {createHash} from 'node:crypto'
import {mkdtempSync,writeFileSync,mkdirSync,rmSync,symlinkSync} from 'node:fs'
import {join} from 'node:path'
import {tmpdir} from 'node:os'
import {importFeed,unitPrice,matchItem} from '../scripts/partner-imports.mjs'
import {pilot,collectPilot} from '../scripts/pilot-catalog.mjs'
import {baskets} from '../scripts/pricing-audit.mjs'

const [wm,aldi,,publix,sams]=pilot,day='2026-12-20'
function fixture(store,data){
 const bytes=Buffer.from(JSON.stringify(data))
 return {bytes,scope:{store_key:store.key,street:store.street,zip:store.zip,checked:day,starts:day,ends:day,channel:'in_store',currency:'USD',authorized:true,terms:'unconditional',sha256:createHash('sha256').update(bytes).digest('hex')}}
}
const flipp={name:'Whole milk 1 gallon',current_price:3.49,merchant_name:'Walmart',valid_from:day,valid_to:day,item_type:'flyer'}
function feed(store,data,format='flipp-cli'){
 const {bytes,scope}=fixture(store,data)
 return importFeed(bytes,scope,store,day,format)
}
test('all pilot identities survive normalization, ambiguous packs remain separate',()=>{
 for(const item of baskets.flat())assert.equal(matchItem(item),item)
 assert.equal(matchItem('Whole milk 1gal'),'Whole milk 1 gal')
 assert.equal(matchItem('Whole milk 2 x 0.5 gal'),undefined)
 assert.equal(unitPrice('Yogurt 2 x 500 g',599).dollars,5.99)
 assert.equal(unitPrice('Soda 12 fl oz',499).unit,'L')
 assert.equal(unitPrice('Soda 12 oz',499).unit,'kg')
 assert.equal(unitPrice('Tea 12 oz OR soda 6 oz',499),null)
 assert.equal(unitPrice('Chips 8 oz 16 oz',499),null)
})
test('reject discount, merchant, date and ambiguous price fields',()=>{
 assert.deepEqual(feed(wm,[flipp]).rows,[{store_key:wm.key,label:'Whole milk 1 gal',cents:349}])
 for(const delta of [{sale_story:'coupon'},{post_price_text:'each'},{current_price:1.001},{valid_to:'2026-02-29'},{merchant_name:'Other'},{item_type:'ecom'}])
 assert.equal(feed(wm,[{...flipp,...delta}]).rows.length,0)
 assert.equal(feed(sams,[{...flipp,merchant_name:sams.banner}]).rows.length,0)
})
test('BOGOs and save-up-to amounts never become Florida prices',()=>{
 const row={text:'Whole milk 1 gal — $3.49',price:'3.49'}
 const data={store:'Publix',fetched_at:day+'T15:00:00Z',week_starting:'2026-12-16',deals:{bogos:[row],sale_items:[row,{...row,half_price:'1.75'},{...row,text:'Whole milk 1 gal — save $3.49'}],other:[]}}
 const r=feed(publix,data,'groceries-mcp')
 assert.equal(r.rows.length,1)
 assert.equal(r.held.conditional,3)
})
test('ALDI requires actual size, not comparison unit',()=>{
 const row={sku:'A',name:'Whole milk',formatted_price:'$3.99',price_unit:'1 gal'}
 assert.equal(feed(aldi,[row],'aldi').rows.length,0)
 assert.equal(feed(aldi,[{...row,name:'Whole milk 1 gal'}],'aldi').rows[0].cents,399)
})
test('operator evidence must match branch, channel and exact bytes',()=>{
 const {bytes,scope}=fixture(wm,[flipp])
 for(const delta of [{street:'Other'},{authorized:false},{channel:'pickup'},{sha256:'invalid'},{zip:'12345'},{checked:'2026-12-19'}])
 assert.throws(()=>importFeed(bytes,{...scope,...delta},wm,day,'flipp-cli'))
})
test('scheduled merge isolates untrusted fields and blocks conflicts and alterations',()=>{
 const dir=mkdtempSync(join(tmpdir(),'pilot-'))
 try{
 const name=wm.key+'.flipp-cli.json'
 const path=k=>join(dir,k,day,name)
 for(const k of ['authorized','approvals'])mkdirSync(join(dir,k,day),{recursive:true})
 const {bytes,scope}=fixture(wm,[{...flipp,image_url:'https://example.org/private'}])
 writeFileSync(path('authorized'),bytes)
 const run=()=>collectPilot(dir,day)[wm.key]
 assert.equal(run().rows.length,0)
 writeFileSync(path('approvals'),JSON.stringify(scope))
 assert.equal(run().rows.length,1)
 assert.ok(!JSON.stringify(run()).includes('example.org'))
 writeFileSync(path('authorized').replace('.flipp-cli.json','.csv'),'store_key,zip,item,price_usd,starts,ends,channel,terms,stock\n'+[wm.key,wm.zip,'Whole milk 1 gal',4,day,day,'in_store','unconditional','in_stock'].join(','))
 assert.equal(run().conflicts.length,1)
 writeFileSync(path('authorized'),'[]')
 assert.equal(run().status,'file unavailable')
 }finally{rmSync(dir,{recursive:true})}
})
test('source cannot override store evidence',()=>{
 for(const delta of [{postal_code:'32818'},{currency:'CAD'},{channel:'delivery'}])
 assert.throws(()=>feed(wm,[{...flipp,...delta}]))
})
