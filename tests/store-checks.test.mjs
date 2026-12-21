import test from 'node:test'
import assert from 'node:assert/strict'
import {checkedRows} from '../scripts/store-checks.mjs'
const today='2026-12-20'
const row={store_key:'amazon-fresh-delivery-32818',confirmed_location:'amazon-fresh-delivery-32818',
 zip:'32818',channel:'delivery',proof:'https://www.amazon.com/dp/example',product:'Whole Milk',
 qty:1,unit:'gal',cents:349,starts:today,ends:today,checked:today,audience:'public',terms:'unconditional',display_allowed:true}
test('only scoped public offers with display clearance qualify',()=>{
 const check=delta=>checkedRows([{...row,...delta}],today)[0].unrestricted
 assert.equal(check({}),true)
 for(const d of [{audience:'member'},{terms:'BOGO'},{display_allowed:undefined}]) assert.equal(check(d),false)
 for(const d of [{confirmed_location:null},{proof:row.proof+'?user=1'},{channel:'in_store'},{zip:'32801'},{checked:'2026-12-19'}]) assert.throws(()=>check(d))
})
