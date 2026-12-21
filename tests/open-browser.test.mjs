import test from 'node:test'
import assert from 'node:assert/strict'
import {check,branch} from '../scripts/open-browser.mjs'
const row={id:1,location_id:2,location:{id:2,osm_address_country_code:'US',osm_address_postcode:'32808',osm_display_name:'Walmart, 3101, West Princeton Street, Orlando, Orange County, Florida, 32808, United States'},product:{product_name:'Whole milk',quantity:'1 gal'},currency:'USD',type:'PRODUCT',price:3.99,date:'2026-12-20',price_is_discounted:false,receipt_quantity:1}
const body='Walmart, Orlando 🇺🇸\n3101, West Princeton Street\nWhole milk\n$3.99'
test('Open Prices requires rendered price, location, package and current evidence',()=>{
 const run=(p={},s=body)=>check({...row,...p},s,'2026-12-20')
 assert.equal(run().status,'current lead')
 assert.equal(run({price:2.99}),undefined)
 assert.equal(run({},body.replace('3101','1234')),undefined)
 assert.equal(run({date:'2025-12-20'}).status,'historical or invalid date')
 assert.equal(run({price_is_discounted:true}).status,'terms review')
 assert.equal(run({product:{product_name:'Whole milk'}}).status,'pack or product review')
 assert.equal(branch({...row.location,osm_address_postcode:'32818'}),undefined)
})
