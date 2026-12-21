import test from 'node:test'
import assert from 'node:assert/strict'
import {delivery} from '../scripts/orlando-daily.mjs'
const card='<a id="alm-cards-desktop-link-location-B07RTJWCMS" href="/x/dp/B07RTJWCMS?fpw=alm"><img alt="Test Product, 16 oz"></a>$4.97 $ 4 . 97 Test Product, 16 oz'
test('delivery scope and conflicting observations',()=>{
 const ok='Delivering to Orlando 32818'
 assert.equal(delivery(ok+card)[0].cents,497)
 assert.deepEqual(delivery(card),[])
 assert.deepEqual(delivery('Delivering to San Jose 95141'+card),[])
 assert.deepEqual(delivery(ok+card+card.replaceAll('97','98')),[])
})
import {branchOffers} from '../scripts/orlando-daily.mjs'
test('structured offer must identify the branch inside the offer',()=>{
 const offer={price:3.49,priceCurrency:'USD',availableAtOrFrom:{address:{addressLocality:'Orlando',addressRegion:'FL',streetAddress:'3101 W Princeton St',postalCode:'32808'}}}
 const parse=()=>branchOffers('<script type="application/ld+json">'+JSON.stringify({'@type':'Product',name:'Milk',offers:offer})+'</script>','Walmart','2026-12-20')
 assert.equal(parse()[0].store_key,'walmart-4588')
 delete offer.availableAtOrFrom
 assert.deepEqual(parse(),[])
})
