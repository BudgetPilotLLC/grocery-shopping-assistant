import {readFileSync} from 'node:fs'
import {pathToFileURL} from 'node:url'
import {resolve} from 'node:path'

const stores = {
  publix:['publix.com','405','34761'],
  walmart:['walmart.com','4588','32808','4425','32818'],
  aldi:['aldi.us','fl-32808-1768','32808','fl-32817-10537','32817','fl-32822-7031','32822','fl-32822-1900','32822','fl-32835-1401','32835','fl-32839-4607','32839'],
  'winn-dixie':['winndixie.com','2269','32826','2215','32836','2288','32806'],
  'sams-club':['samsclub.com','6218','32818'],
  'amazon-fresh':['amazon.com','delivery-32818','32818']
}

export function checkedRows(batch, today) {
  if (!Array.isArray(batch) || batch.length>200) throw Error('Expected up to 200 observations')
  return batch.map(r=>{
    const {store_key,zip,channel,product,qty,unit,cents,proof,starts,ends}=r
    const retailer=Object.keys(stores).find(k=>store_key.startsWith(k+'-'))
    const [host,...locations]=stores[retailer]??[]
    const url=new URL(proof)
    if (!host || !locations.some((id,i)=>i%2===0 && retailer+'-'+id===store_key && locations[i+1]===zip)
      || channel!==(retailer==='amazon-fresh'?'delivery':'in_store')
      || r.confirmed_location!==store_key || r.checked!==today || starts>today || ends<today
      || ![starts,ends].every(d=>/^\d{4}-\d\d-\d\d$/.test(d))
      || proof!=='https://www.'+host+url.pathname || !/^\/[A-Za-z0-9/_-]+$/.test(url.pathname)
      || /account|login|unsubscribe/i.test(proof)
      || typeof product!=='string' || /@|https?:|\d{10}|[\x00-\x1f]/i.test(product)
      || !Number.isInteger(cents) || cents<=0 || !Number.isFinite(qty) || qty<=0
      || !['oz','fl oz','lb','g','kg','ml','l','ct','gal'].includes(unit))
      throw Error('Missing or invalid current store evidence')
    return {store_key,zip,channel,product,qty,unit,cents,proof,starts,ends,
      unrestricted:r.audience==='public' && r.terms==='unconditional' && r.display_allowed===true}
  })
}
if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href===import.meta.url) {
  const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/New_York'}).format(new Date())
  console.log(JSON.stringify(checkedRows(JSON.parse(readFileSync(0,'utf8').replace(/^\uFEFF/,'')),today)))
}
