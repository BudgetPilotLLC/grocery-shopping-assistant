import test from 'node:test'
import assert from 'node:assert/strict'
import {render} from '../scripts/pricing-dashboard.mjs'
import {audit} from '../scripts/pricing-audit.mjs'
test('missing snapshots stay unknown',()=>{
 const html=render(null,null,'2026-12-18')
 assert.match(html,/Queue unavailable/)
 assert.equal(html.match(/<td>unavailable/g).length,500)
})
test('zero coverage is explicit and input cannot inject markup or private fields',()=>{
 const a=audit([])
 a.review.push({name:'<script>bad()</script>',email:'PRIVATE_EMAIL'})
 const html=render(a,{all:[]},'2026-12-18')
 assert.match(html,/0 \/ 500/)
 assert.match(html,/&lt;script&gt;/)
 assert.doesNotMatch(html,/PRIVATE_EMAIL|<script>/)
})
import {runInNewContext} from 'node:vm'
import {createHash} from 'node:crypto'

function dashboard(admin=true){
 const html=render(null,null,'2026-12-18','public-key')
 const source=html.match(/<script>(.*?)<\/script>/s)[1]
 assert.ok(html.includes("sha256-"+createHash('sha256').update(source).digest('base64')))
 const element=()=>({children:[],append(...items){this.children.push(...items)},replaceChildren(){this.children=[]},reset(){}})
 const ui={email:element(),password:element(),otp:element()},calls=[]
 const document={getElementById:id=>ui[id]??=element(),createElement:element}
 const state={admin,document,window:{addEventListener(){}},setTimeout(){},clearTimeout(){},AbortSignal,confirm:()=>true,
 async fetch(url,opts){
    assert.ok(url.startsWith('https://lrrzzznsdgclfdmdrsxp.supabase.co/'))
    const {action,payload}=JSON.parse(opts.body)
    if(action) {
      assert.equal(opts.headers.Authorization,'Bearer fake')
      calls.push([action,payload])
    }
    const row={id:'one',product:'<img>',store:'s',size:'1',unit:'gal',cents:325,day:'2026-12-18',upc:'123',source:'receipt'}
    const data=action==='setup'?{admin:state.admin,stores:[{id:'s',label:'Orlando'}]}:
      action==='queue'||action==='published'?[row,{...row,conditions:'member only'}]:action?true:{access_token:'fake'}
    return {ok:true,json:async()=>data}
 }}
 runInNewContext(source,state)
 const login=async()=>{ui.email.value='example@example.org';ui.password.value='example';ui.mode.value='queue';await ui.login.onsubmit({preventDefault(){}})}
 return {ui,calls,state,login}
}
test('non-reviewer cannot load pending observations',async()=>{
 const {login,ui,calls}=dashboard(false)
 await login()
 assert.equal(ui.controls.disabled,true)
 assert.equal(ui.reviews.children[0].textContent,"Refresh access")
 assert.deepEqual(calls,[['setup',{}]])
})
test('only confirmed individual decisions send IDs and refresh; logout clears records',async()=>{
 const {login,ui,calls,state}=dashboard()
 await login()
 assert.equal(ui.password.value,'')
 const [one,two]=ui.reviews.children
 assert.equal(two.children[2].disabled,true)
 assert.equal(one.children[0].textContent,'$3.25 · <img>')
 state.confirm=()=>false
 await one.children[2].onclick()
 assert.equal(calls.length,2)
 state.confirm=()=>true
 await one.children[2].onclick()
 assert.deepEqual(calls.slice(-2),[['approve',{id:'one'}],['queue',{offset:0}]])
 await ui.reviews.children[0].children[3].onclick()
 assert.equal(calls.at(-2)[0],'reject')
 ui.mode.value='published'
 await ui.mode.onchange()
 await ui.reviews.children[0].children[2].onclick()
 assert.equal(calls.at(-2)[0],'withdraw')
 ui.logout.onclick()
 assert.equal(ui.reviews.children.length,0)
})
test('email code sign-in waits for server-confirmed reviewer transfer',async()=>{
 const {ui,state,calls}=dashboard(false)
 ui.mode.value='queue';ui.method.value='email'
 ui.method.onchange()
 ui.email.value='example@example.org'
 ui.otp.value='00000000'
 await ui.login.onsubmit({preventDefault(){}})
 assert.equal(ui.otp.value,'')
 assert.equal(ui.controls.disabled,true)
 const retry=ui.reviews.children[0]
 await retry.onclick()
 assert.equal(calls.at(-1)[0],'setup')
 state.admin=true
 await retry.onclick()
 assert.equal(ui.controls.disabled,false)
 assert.equal(calls.at(-1)[0],'queue')
})
