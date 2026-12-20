export const origin='https://lrrzzznsdgclfdmdrsxp.supabase.co'

// Serialized into the private report. All credentials stay in memory.
export function startReview(root,key){
 const el=id=>document.getElementById(id)
 const form=el('login'),panel=el('panel'),notice=el('notice'),list=el('reviews')
 let token='',epoch=0,timer,offset=0,stores=new Map()
 const money=cents=>'$'+(cents/100).toFixed(2)
 async function request(path,body,access=token){
   const res=await fetch(root+path,{method:'POST',cache:'no-store',redirect:'error',credentials:'omit',
     referrerPolicy:'no-referrer',signal:AbortSignal.timeout(18000),
     headers:{apikey:key,'Content-Type':'application/json',...(access?{Authorization:'Bearer '+access}:{})},
     body:JSON.stringify(body)})
   if(!res.ok)throw Error(res.status===401?'session':'request')
   return res.status===204?null:res.json()
 }
 const rpc=(action,payload={})=>request('/rest/v1/rpc/community_scan',{action,payload})
 function lock(msg){
   epoch++
   clearTimeout(timer)
   const old=token
   token=''
   list.replaceChildren()
   stores.clear()
   form.reset()
   method()
   offset=0
   el('mode').value='queue'
   panel.hidden=true
   form.hidden=false
   el('signin').disabled=false
   notice.textContent=msg
   if(old)request('/auth/v1/logout?scope=local',{},old).catch(()=>{})
 }
 async function load(msg=''){
   const current=++epoch,mode=el('mode').value
   list.replaceChildren()
   notice.textContent='Loading prices…'
   el('next').disabled=el('prev').disabled=true
   try{
     const rows=await rpc(mode,{offset})
     if(current!==epoch)return
     el('prev').disabled=offset===0
     el('next').disabled=rows.length<50
     notice.textContent=msg+' '+(rows.length?'Showing '+(offset+1)+'–'+(offset+rows.length):'No prices on this page.')
     for(const row of rows){
       const card=document.createElement('article')
       const title=document.createElement('strong')
       title.textContent=money(row.cents)+' · '+row.product
       const details=[stores.get(row.store)||row.store,row.size+' '+row.unit,row.upc?'UPC '+row.upc:'Matched by product and size',row.source,row.day,row.conditions].filter(Boolean).join(' · ')
       const info=document.createElement('p')
       info.textContent=details
       card.append(title,info)
       for(const action of mode==='queue'?['approve','reject']:['withdraw']){
         const button=document.createElement('button')
         const label={approve:'Approve and publish',reject:'Reject',withdraw:'Withdraw'}[action]
         button.textContent=label
         button.disabled=action==='approve'&&!!row.conditions
         button.onclick=async()=>{
           if(epoch!==current||!confirm(label+'?\n'+title.textContent+'\n'+details))return
           const version=++epoch
           el('controls').disabled=true
           list.replaceChildren()
           notice.textContent='Saving decision…'
           let message='Decision unconfirmed. Check both lists before retrying.'
           try{
             if(await rpc(action,{id:row.id})===true)message='Saved.'
           }catch{}finally{
             el('controls').disabled=false
             if(version===epoch)await load(message)
           }
         }
         card.append(button)
       }
       list.append(card)
     }
   }catch(error){
     if(current!==epoch)return
     if(error.message==='session')lock('Session expired. Sign in again.')
     else notice.textContent=msg+' Queue unavailable. Refresh or sign in again.'
   }
 }
 function method(){
   const code=el('method').value==='email'
   el('password').hidden=el('password').disabled=code
   el('sendCode').hidden=!code
   el('otp').hidden=el('otp').disabled=!code
   el('otp').value=el('password').value=''
   el('signin').textContent=code?'Verify code':'Sign in'
   notice.textContent=code?'Enter the code sent to your business email.':'Use your verified PantryCents reviewer account.'
 }
 el('method').onchange=method
 el('sendCode').onclick=async()=>{
   if(!el('email').reportValidity())return
   const email=el('email').value.trim()
   if(!confirm('Send a sign-in code to '+email+'? This creates a PantryCents account if needed.'))return
   el('sendCode').disabled=true
   try{
     await request('/auth/v1/otp',{email,create_user:true},'')
     notice.textContent='Check your email for a code.'
   }catch{notice.textContent='Could not request a code. Check the account or try again later.'}
   finally{el('sendCode').disabled=false}
 }
 form.onsubmit=async event=>{
   event.preventDefault()
   const current=++epoch
   el('signin').disabled=true
   notice.textContent='Checking reviewer access…'
   try{
     const email=el('email').value.trim()
     const pending=el('method').value==='email'
       ?request('/auth/v1/verify',{email,token:el('otp').value.trim(),type:'email'})
       :request('/auth/v1/token?grant_type=password',{email,password:el('password').value})
     el('otp').value=''
     el('password').value=''
     const auth=await pending
     if(current!==epoch)return
     if(!auth.access_token)throw Error('session')
     token=auth.access_token
     const setup=await rpc('setup')
     if(current!==epoch)return
     if(setup.admin!==true){
       notice.textContent='Email verified. Reviewer access is not yet assigned. Use Refresh access after the transfer.'
       form.hidden=true
       panel.hidden=false
       el('controls').disabled=true
       const retry=document.createElement('button')
       retry.textContent='Refresh access'
       retry.onclick=async()=>{
         try{
           const updated=await rpc('setup')
           if(epoch!==current||updated.admin!==true)return
           stores=new Map(updated.stores.map(s=>[s.id,s.label]))
           el('controls').disabled=false
           await load()
         }catch{if(epoch===current)lock('Sign in again.')}
       }
       list.replaceChildren()
       list.append(retry)
       timer=setTimeout(()=>lock('Review session ended.'),15*60*1000)
       return
     }
     el('controls').disabled=false
     stores=new Map(setup.stores.map(s=>[s.id,s.label]))
     timer=setTimeout(()=>lock('Review session ended.'),15*60*1000)
     panel.hidden=false
     form.hidden=true
     await load()
   }catch{
     if(current===epoch)lock('Could not verify access. Check your PantryCents login and connection.')
   }
 }
 el('logout').onclick=()=>lock('Signed out on this page.')
 el('refresh').onclick=()=>load()
 el('mode').onchange=()=>{offset=0;return load()}
 el('prev').onclick=()=>{offset=Math.max(0,offset-50);return load()}
 el('next').onclick=()=>{offset+=50;return load()}
 window.addEventListener('pagehide',()=>lock('Please sign in again.'))
}
