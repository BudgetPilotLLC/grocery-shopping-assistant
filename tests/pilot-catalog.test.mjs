import assert from 'node:assert/strict'
import test from 'node:test'
import {pilot,extract} from '../scripts/pilot-catalog.mjs'
import {baskets} from '../scripts/pricing-audit.mjs'
import {readFileSync} from 'node:fs'
const day='2026-12-20'
function card(s,name,options={}){
 return {'@type':'Product',name,offers:{'@type':'Offer',price:'3.49',priceCurrency:'USD',validFrom:day,priceValidUntil:day,availability:'InStock',availableAtOrFrom:{address:{streetAddress:s.street,addressLocality:s.city??'Orlando',addressRegion:'FL',postalCode:s.zip}},...options}}
}
const html=rows=>'<script type="application/ld+json">'+JSON.stringify({'@graph':[{itemListElement:rows.map(item=>({item}))}]})+'</script>'
test('500 exact targets align with the SQL coverage view',()=>{
 const sql=readFileSync(new URL('../supabase/migrations/20261220154000_orlando_pilot_coverage.sql',import.meta.url),'utf8')
 for(const s of pilot){
  const rows=extract(html(baskets.flat().map(i=>card(s,i))),s,day).rows
  assert.equal(rows.length,100)
  for(const r of rows)assert.ok(sql.includes("'"+r.label+"'")&&r.store_key===s.key)
 }
})
test('wrong location, wrong pack, invalid dates, conditions and conflicts',()=>{
 const [a,b]=pilot,n='Whole milk 1 gal'
 const entries=[card(b,n),card(a,'Whole milk 2 gal'),...[{validFrom:'2026-02-30'},{priceValidUntil:'2026-12-19'},{description:'coupon'},{availability:'OutOfStock'},{validForMemberTier:'Prime'}].map(v=>card(a,n,v))]
 assert.deepEqual(extract(html(entries),a,day).rows,[])
 assert.deepEqual(extract(html([card(a,n),card(a,n,{price:4})]),a,day),{rows:[],conflicts:[n]})
})
import {columns,csvCatalog,collectPilot} from '../scripts/pilot-catalog.mjs'
import {mkdtempSync,writeFileSync,mkdirSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
test('authorized spreadsheet import validates scope and holds cross-source conflicts',()=>{
 const s=pilot[0],label='Whole milk 1 gal'
 const line=[s.key,s.zip,label,'3.99',day,day,'in_store','unconditional','in_stock'].join(',')
 const csv=columns+'\n'+line
 assert.equal(csvCatalog(csv,s,day).rows[0].cents,399)
 assert.throws(()=>csvCatalog(csv,pilot[2],day))
 for(const term of ['member','coupon',''])assert.equal(csvCatalog(csv.replace('unconditional',term),s,day).rows.length,0)
 assert.equal(csvCatalog(csv,s,'2026-12-21').rows.length,0)
 const dir=mkdtempSync(join(tmpdir(),'pc-test-'))
 try{
  const folder=join(dir,'authorized',day)
  mkdirSync(folder,{recursive:true})
  writeFileSync(join(folder,s.key+'.csv'),csv)
  writeFileSync(join(folder,s.key+'.html'),html([card(s,label)]))
  const report=collectPilot(dir,day)[s.key]
  assert.deepEqual(report.conflicts,[label])
  assert.deepEqual(report.rows,[])
 }finally{rmSync(dir,{recursive:true})}
})
