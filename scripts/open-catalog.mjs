import {renameSync,existsSync,writeFileSync,mkdirSync,readFileSync} from 'node:fs'
import {join} from 'node:path'
import {homedir} from 'node:os'
const root=join(homedir(),'.pantrycents','open-data')
mkdirSync(root,{recursive:true})
const codes=[...readFileSync(new URL('../supabase/migrations/20261218150000_orlando_matching.sql',import.meta.url),'utf8').matchAll(/\('(\d{12})','/g)].map(x=>x[1])
const file=join(root,'catalog.json')
const rows=existsSync(file)?JSON.parse(readFileSync(file,'utf8')).rows:[]
const state=join(root,'florida.json')
if(existsSync(state))for(const r of JSON.parse(readFileSync(state,'utf8')).rows){
 if(/^\d{8,14}$/.test(r.code??''))codes.push(r.code.replace(/^0(?=\d{12}$)/,''))
}
for(const code of new Set(process.argv.includes('--offline')?[]:codes)){
 if(rows.some(row=>row.code===code))continue
 try{
 const r=await fetch('https://world.openfoodfacts.org/api/v2/product/'+(code.length===12?'0':'')+code+'.json?fields=code,product_name,quantity,brands',{headers:{'User-Agent':'PantryCents/1.0 (support@edgebusinessventures.com)'},redirect:'error',signal:AbortSignal.timeout(12000)})
 if(r.status===429)break
 if(!r.ok){await new Promise(done=>setTimeout(done,1000));continue}
 const {product:p}=await r.json()
 if(p?.code?.replace(/^0(?=\d{12}$)/,'')===code&&p.product_name&&p.quantity)rows.push({code,name:p.product_name.slice(0,120),pack:p.quantity.slice(0,60),brand:p.brands?.slice(0,60)})
 }catch{}
 await new Promise(done=>setTimeout(done,1000))
}
function save(path,data){
 writeFileSync(path+'.tmp',JSON.stringify({source:'Open Food Facts / Open Prices',license:'ODbL 1.0',...data},null,2))
 renameSync(path+'.tmp',path)
}
if(rows.length)save(file,{rows})
if(existsSync(state)){
 const feed=JSON.parse(readFileSync(state,'utf8'))
 const index=new Map(rows.map(r=>[r.code,r]))
 const matches=feed.rows.map(r=>({...r,hint:index.get(r.code?.replace(/^0(?=\d{12}$)/,''))??null}))
 save(join(root,'open-matches.json'),{checked:feed.checked,complete:feed.complete,rows:matches})
 console.log({catalog:rows.length,total:matches.length,hints:matches.filter(r=>r.hint).length})
}
