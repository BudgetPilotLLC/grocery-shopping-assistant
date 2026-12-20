import {createHash} from 'node:crypto'
import {origin,startReview} from './reviewer.mjs'
import {existsSync,readFileSync,writeFileSync,readdirSync,mkdirSync} from 'node:fs'
import {homedir} from 'node:os'
import {join,resolve} from 'node:path'
import {pathToFileURL} from 'node:url'
import {audit,stores} from './pricing-audit.mjs'
import {stage} from './ad-queue.mjs'

const esc=x=>String(x??'—').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')
const read=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''))
function latest(dir,pattern){
 const f=readdirSync(dir).filter(f=>pattern.test(f)).sort((a,b)=>b.slice(-15).localeCompare(a.slice(-15))||b.localeCompare(a))[0]
 return f?read(join(dir,f)):null
}
export function render(a,ads,today,key=''){
 if(key&&!/^[A-Za-z0-9_.-]+$/.test(key))throw Error('Invalid public key')
 const script=key?'('+startReview.toString().replaceAll('\r','')+')('+JSON.stringify(origin)+','+JSON.stringify(key)+')':''
 const hash=createHash('sha256').update(script).digest('base64')
 const security=key?"connect-src "+origin+"; script-src 'sha256-"+hash+"'; ":''

 const pairs=a?.pairs??audit(null).pairs
 const labels=['Walmart · 4588','ALDI · John Young Pkwy','Walmart · 4425','Publix · 405','Sam’s Club · 6218']
 const count=(s,k)=>pairs.filter(p=>p.store===s&&p.status===k).length
 const table=(heads,rows)=>'<div><table><thead><tr>'+heads.map(h=>'<th>'+esc(h)+'</th>').join('')+'</tr></thead><tbody>'+rows.map(row=>'<tr>'+row.map(x=>'<td>'+esc(x)+'</td>').join('')+'</tr>').join('')+'</tbody></table></div>'
 const cards=[['Verified pairs',a?a.verified+' / '+a.targets:'—'],['Comparable baskets',a?a.comparable+' / '+a.baskets.length:'—'],['Unmatched lines',a?.review.length],['Ad leads',ads?.all.length]]
 return `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; ${security}style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"><title>PantryCents · Orlando operations</title>
<style>body{background:#f1f5ef;color:#163e34;font:16px/1.5 system-ui;margin:4% auto;padding:0 5%;max-width:1100px}header,section{display:flex;gap:12px;flex-wrap:wrap;justify-content:space-between}header{font-weight:700}h1{font-size:clamp(32px,5vw,56px);letter-spacing:-.05em;margin:32px 0 0}h2{margin:32px 0 10px}article,div,details{background:white;padding:18px;border-radius:14px;overflow:auto}article{flex:1 0 145px;background:#104537;color:#eaffed}strong{display:block;font-size:30px;color:#d2f599}table{width:100%;text-align:left;border-collapse:collapse}td,th{padding:10px;border-bottom:1px solid #dde8dc}th{font-size:13px;color:#48675d}details{margin-top:12px}summary{cursor:pointer;font-weight:650}p{max-width:80ch}small{color:#576b62}button,input,select{font:inherit;border:1px solid #8ab29f;background:white;color:#103c32;padding:10px;border-radius:9px;margin:4px;max-width:95%}button{cursor:pointer;font-weight:650}button:disabled{opacity:.5;cursor:default}fieldset{border:0;padding:0}#reviews{display:grid;gap:12px;padding:0}#reviews article strong{font-size:21px}#signin,#refresh{background:#164839;color:white}#notice{font-weight:600}#panel{background:transparent;padding:0}</style>
<header>PantryCents <span>PRIVATE &nbsp; / &nbsp; ORLANDO</span></header>
${key?`<h1>Price review</h1><p>Live Supabase queue · Reviewer access only · 15-minute session</p>
<form id="login" autocomplete="off"><input id="email" aria-label="Email" type="email" placeholder="PantryCents email" required><select id="method" aria-label="Sign-in method"><option value="password">Password</option><option value="email">Email code</option></select><input id="password" aria-label="Password" type="password" placeholder="Password" required><button hidden type="button" id="sendCode">Send code</button><input hidden disabled id="otp" placeholder="Email code" aria-label="Email code" inputmode="numeric" autocomplete="one-time-code" pattern="[0-9]{6,10}" required><button id="signin">Sign in</button></form>
<p id="notice" role="status">Use your verified PantryCents reviewer account.</p>
<div id="panel" hidden><button id="logout">Sign out</button>
<fieldset id="controls"><select id="mode" aria-label="Price status"><option value="queue">Pending review</option><option value="published">Approved · unexpired</option></select><button id="refresh">Refresh</button><button id="prev">Previous</button><button id="next">Next</button></fieldset>
<p>Exact repeats of current reviewer-approved receipts can publish automatically. Withdrawing the original also withdraws linked repeats. Check branch, date, UPC if available, pack and single-item price. Reject personal details, discounts and questionable matches. Approval makes prices visible to shoppers.</p><div id="reviews"></div></div>
<script>${script}</script>`:''}
<h2>Price coverage</h2>
<p>Audit snapshot · ${esc(a?.asOf??'Unavailable')} · ${esc(a?.source??'No export')}<br><small>Historical counts only. Recheck expiry before using a price. A dash means no data.</small></p>
<section>${cards.map(([k,v])=>'<article>'+k+'<strong>'+esc(v)+'</strong></article>').join('')}</section>
<h2>Store coverage</h2>${table(['Store','Verified','Missing','Expired','Review','Conflict'],stores.map((s,i)=>[labels[i],...['verified','missing','expired','review','conflict'].map(k=>a?count(s,k):null)]))}
<details><summary>Inspect the 100-product basket</summary>${table(['Item',...labels],pairs.filter(p=>p.store===stores[0]).map(p=>[p.item,...stores.map(s=>pairs.find(q=>q.store===s&&q.item===p.item)?.status)]))}</details>
<details><summary>Unmatched products for review</summary>${table(['Store','Product','UPC','Size','Unit'],(a?.review??[]).map(r=>[r.store,r.name,r.upc,r.qty,r.unit]))}</details>
<h2>Free circulars · ${esc(today)}</h2><p>Private leads only. Confirm store, dates, terms and display rights before publishing.</p>
${ads?table(['Retailer','Active, checked today','Needs recheck','Upcoming'],['Publix','ALDI','Walmart',"Sam’s Club".replace('’',"'"),'Winn-Dixie'].map(b=>{const rows=ads.all.filter(r=>r.banner===b);return [b,rows.filter(r=>r.starts<=today&&r.checked===today).length,rows.filter(r=>r.starts<=today&&r.checked!==today).length,rows.filter(r=>r.starts>today).length]})):'Queue unavailable'}
<details><summary>Review circulars</summary>${table(['Store','Market','Product','Pack','Price','Terms','Ends'],(ads?.all??[]).map(r=>[r.banner,r.market,r.product,r.pack,'$'+(r.cents/100).toFixed(2),r.terms,r.ends]))}</details>
<h2>Collection priorities</h2><p>Start with consented receipts and licensed partner feeds. Keep restricted vendor samples out of public comparisons.</p></html>`
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
 const dir=join(homedir(),'.pantrycents')
 mkdirSync(join(dir,'audit'),{recursive:true})
 const today=new Intl.DateTimeFormat('en-CA',{timeZone:'America/New_York'}).format(new Date())
 const a=latest(join(dir,'audit'),/^(live|export)-\d{4}-\d\d-\d\d\.json$/)
 let ads=null
 try{ads=stage(read(join(dir,'private-ads','queue.json')),[],today)}catch(e){if(e.code!=='ENOENT')throw e}
 const file=join(dir,'pricing.html')
 const path=join(dir,'anon-key')
 const key=existsSync(path)?readFileSync(path,'utf8').trim():''
 if(key){
   const claims=JSON.parse(Buffer.from(key.split('.')[1],'base64url'))
   if(claims.role!=='anon'||origin!=='https://'+claims.ref+'.supabase.co') throw Error('Only the app public anon key is allowed')
 }
 writeFileSync(file,render(a,ads,today,key),{mode:0o600})
 console.log(file)
}
