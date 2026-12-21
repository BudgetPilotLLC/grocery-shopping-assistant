import test from 'node:test'
import assert from 'node:assert/strict'
import {audit} from '../scripts/audit-fresh.mjs'
const row={asin:'B000000001',label:'Milk 16 oz',cents:299,delivery_zip:'32818'}
const card='<a id="alm-cards-desktop-link-location-B000000001" href="/dp/B000000001?x"> $2.99 $ 2 . 99 '
test('audit separates price evidence from publication and checkout offers',()=>{
 const check=(text,zip='32818')=>audit([row],'Delivering to Orlando '+zip+card+text)[0]
 assert.equal(check('Milk 16 oz').status,'same advertised price')
 assert.equal(check('Milk 16 oz').display_allowed,false)
 assert.equal(check('$3.99 25% off Milk 16 oz').status,'same promotional price')
 assert.equal(check('Save 25% at checkout › Milk 16 oz').status,'checkout discount')
 assert.equal(check('Milk 16 oz','32801').status,'wrong area')
 assert.equal(check('Milk 32 oz').status,'ambiguous product')
})
