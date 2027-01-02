extension RemoteApprovalServer {
    static let pageScript = #"""
const $=s=>document.querySelector(s),form=$('form'),tip=$('#status'),cards=$('main'),tasks=$('footer'),count=$('#count'),note=$('body>output'),tabs=$('#tabs'),ctrl=$('#ctrl'),cout=$('#c-out'),lout=$('#l-out'),sdot=$('#sdot')
const ICONS={
 codex:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M8 9l-3 3 3 3M16 9l3 3-3 3M14 6l-4 12"/></svg>',
 antigravity:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 4L4 20l8-4 8 4-8-16z"/></svg>',
 'claude-code':'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M12 3v18M4.2 7.5l15.6 9M19.8 7.5l-15.6 9"/></svg>',
 dsh:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polygon points="12 3 20 7.5 20 16.5 12 21 4 16.5 4 7.5"/></svg>',
 opencode:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="8"/></svg>'
}
const UP_SVG='<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19V5M5 12l7-7 7 7"/></svg>'
let key=localStorage.meridianApproval||sessionStorage.meridianApproval||'',seq=0,view='main',agList=[],wsList=[],curClient='codex',curSess=null,agentOn=false,ctrlLoaded=false
let newWs='',newMode='execute',chatMode='execute',chatDel='steer',pollTimer=null

function ago(ts){
 if(!ts)return ''
 let s=Math.max(0,Math.floor(Date.now()/1000-ts))
 if(s<60)return '刚刚'
 if(s<3600)return Math.floor(s/60)+'分钟前'
 if(s<86400)return Math.floor(s/3600)+'小时前'
 return Math.floor(s/86400)+'天前'
}
function stopPoll(){if(pollTimer){clearInterval(pollTimer);pollTimer=null}}
function login(msg){
 stopPoll();localStorage.removeItem('meridianApproval');sessionStorage.removeItem('meridianApproval')
 key='';seq=0;ctrlLoaded=false;curSess=null;document.body.classList.remove('chatting')
 $('#chrome').hidden=false;tip.textContent=msg;sdot.className='dot'
 form.hidden=false;tabs.hidden=true;ctrl.hidden=true;count.hidden=true;cards.hidden=true;tasks.hidden=true
 cards.replaceChildren();tasks.replaceChildren();note.textContent='';cout.textContent='';lout.textContent=''
}
async function api(url,body){
 let r=await fetch(url,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',Authorization:'Bearer '+(key||'')},body:body?JSON.stringify(body):undefined})
 if(r.status==401){login(body?.code?'配对码无效或已过期':'连接已撤销，请重新配对');return}
 if(r.status==409){note.textContent='此请求已结束';return}
 let d=await r.json().catch(()=>({}))
 if(!r.ok)throw Error(d.error||'请求失败')
 return d
}
function setTab(v){
 view=v;if(v!='ctrl')leaveChat()
 $('#t-main').classList.toggle('on',v=='main');$('#t-ctrl').classList.toggle('on',v=='ctrl')
 cards.hidden=tasks.hidden=note.hidden=(v!='main');ctrl.hidden=(v!='ctrl')
 if(v=='ctrl'&&!ctrlLoaded)loadControl()
}
$('#t-main').onclick=()=>setTab('main');$('#t-ctrl').onclick=()=>setTab('ctrl')
form.onsubmit=async e=>{
 e.preventDefault();let btn=$('form button');btn.disabled=true
 try{
  let d=await api('/pair',{code:$('input').value})
  if(d){key=localStorage.meridianApproval=d.token;form.hidden=true;form.reset();sync()}
 }catch{tip.textContent='连不上 Mac，请检查连接后重试'}finally{btn.disabled=false}
}
async function decide(card,id,decision){
 let buttons=card.querySelectorAll('button')
 buttons.forEach(b=>b.disabled=true);card.querySelector('small').textContent='等待进程确认'
 try{await api('/decision',{id,decision})}
 catch{note.textContent='未收到回执，请核对 Mac 上的审批状态';buttons.forEach(b=>b.disabled=false)}
}
function command(pre,text){
 pre.replaceChildren()
 for(let part of text.split(/(--[\w-]+)/)){
  if(part.startsWith('--')){let span=document.createElement('span');span.textContent=part;pre.append(span)}
  else pre.append(part)
 }
}
function show(d){
 tip.textContent='手机遥控 · 已连接 Mac';sdot.className='dot live';agentOn=!!d.agentEnabled
 tabs.hidden=false;count.hidden=false;count.textContent='待审批 '+d.approvals.length;note.textContent=''
 if(!curSess){cards.hidden=tasks.hidden=(view!='main');ctrl.hidden=(view!='ctrl')}
 for(let card of Array.from(cards.children)){
  let result=d.receipts[card.id]
  if(!result){if(!d.approvals.some(a=>a.id==card.id))card.remove();continue}
  if(card.className=='receipt')continue
  if(d.approvals.length){
   card.className='done';card.querySelector('small').textContent='';card.querySelector('div').textContent=result
  }else{
   card.className='receipt';command(card,result+' · '+card.querySelector('pre').textContent.replace('\n',' · '))
  }
 }
 for(let a of d.approvals){
  let card=document.getElementById(a.id)||$('template').content.firstElementChild.cloneNode(true),find=s=>card.querySelector(s)
  card.id=a.id;find('b').textContent='权限审批 · '+a.source;find('span').textContent=a.project+' · '+a.title
  find('small').textContent=a.status;command(find('pre'),a.preview);find('em').textContent=a.warning
  find('details').hidden=!a.full;command(find('details pre'),a.full)
  card.querySelectorAll('button').forEach((b,i)=>{b.disabled=!a.pending;b.onclick=()=>decide(card,a.id,i?'deny':'allow')})
  if(!card.isConnected)cards.append(card)
 }
 tasks.replaceChildren()
 let title=document.createElement('h2');title.textContent='活跃任务 · '+d.tasks.length;tasks.append(title)
 for(let t of d.tasks){
  let row=document.createElement('aside'),ti=document.createElement('div');ti.className='t-title';ti.textContent=t.title
  let meta=document.createElement('div');meta.className='t-row'
  let left=document.createElement('div');left.className='t-meta'
  let b=document.createElement('span');b.className='badge '+(t.state.includes('等')||t.state.includes('卡')?'wait':(t.state.includes('忙')||t.state.includes('进行')?'run':''))
  b.textContent=t.state
  let p=document.createElement('span');p.textContent=t.project
  left.append(b,p);meta.append(left)
  if(t.client){let cl=document.createElement('span');cl.className='wstag';cl.textContent=t.client;meta.append(cl)}
  row.append(ti,meta);tasks.append(row)
 }
}
async function loadControl(){
 if(!agentOn){lout.textContent='当前运行模式未开启本机客户端遥控。';return}
 lout.textContent='正在读取本机客户端...'
 try{
  let d=await api('/agent/list');if(!d)return
  ctrlLoaded=true;agList=d.agents||[];wsList=d.workspaces||[]
  $('#ax-tip').textContent=d.accessibilityTrusted?'辅助功能就绪':'未授权辅助功能'
  let ready=agList.find(a=>a.id==curClient&&a.ready)||agList.find(a=>a.ready)||agList[0]
  if(ready)curClient=ready.id
  renderClients();renderWorkspaces();await loadSessions()
 }catch(e){lout.textContent=e.message}
}
function renderClients(){
 let box=$('#clients');box.replaceChildren()
 for(let a of agList){
  let b=document.createElement('button')
  b.className=(a.id==curClient?'on ':'')+(a.ready?'':'off')
  b.innerHTML=(ICONS[a.id]||ICONS.opencode)+'<span></span>'
  b.querySelector('span').textContent=a.name+(a.ready?'':' · 未就绪')
  b.onclick=()=>{curClient=a.id;renderClients();loadSessions()}
  box.append(b)
 }
}
function renderWorkspaces(){
 let box=$('#ws-pills');box.replaceChildren()
 for(let w of wsList){
  let b=document.createElement('button');b.type='button';b.textContent=w.name
  b.className=(newWs==w.path?'on':'')
  b.onclick=()=>{newWs=(newWs==w.path?'':w.path);renderWorkspaces()}
  box.append(b)
 }
}
async function loadSessions(){
 lout.textContent='正在加载会话...';$('#qs').replaceChildren()
 try{
  if(curClient=='codex')loadQuestions()
  let d=await api('/agent/sessions?client='+encodeURIComponent(curClient)+'&limit=16');if(!d)return
  let box=$('#sess');box.replaceChildren();let list=d.sessions||[]
  if(!list.length){let e=document.createElement('div');e.className='empty';e.textContent='暂无历史会话，点右下角 + 直接发起新对话';box.append(e)}
  for(let s of list){
   let el=document.createElement('div');el.className='sitem'
   let info=document.createElement('div');info.className='sinfo'
   let b=document.createElement('b');b.textContent=s.title||s.id.slice(0,12)
   let meta=document.createElement('div');meta.className='smeta'
   let ws=(s.workspace||s.workspaceGroup||'').split('/').filter(Boolean).pop()||''
   if(ws){let w=document.createElement('span');w.className='wstag';w.textContent=ws;meta.append(w)}
   let tm=ago(s.updatedAt);if(tm){let t=document.createElement('span');t.textContent=tm;meta.append(t)}
   if(s.queuedCount){let q=document.createElement('span');q.className='badge';q.textContent='排队 '+s.queuedCount;meta.append(q)}
   if(s.pendingQuestions){let pq=document.createElement('span');pq.className='badge wait';pq.textContent='待答 '+s.pendingQuestions;meta.append(pq)}
   info.append(b,meta)
   let dot=document.createElement('span');dot.className='dot '+(s.status=='running'?'live':'idle')
   el.append(info,dot);el.onclick=()=>openSession(s);box.append(el)
  }
  lout.textContent=''
 }catch(e){lout.textContent=e.message}
}
async function loadQuestions(){
 try{
  let d=await api('/agent/questions?client=codex');if(!d)return
  let box=$('#qs');box.replaceChildren()
  for(let t of (d.threads||[])){
   for(let q of (t.pendingQuestions||[])){
    let c=document.createElement('div');c.className='qcard'
    let hd=document.createElement('div');hd.className='qhead'
    let hb=document.createElement('b');hb.textContent='决策确认 · '+(t.title||t.session.slice(0,8))
    let hs=document.createElement('span');hs.textContent='Codex 提问'
    hd.append(hb,hs)
    let p=document.createElement('div');p.className='qbody';p.textContent=q.title
    c.append(hd,p)
    let inp=document.createElement('input');inp.placeholder='输入自定义回复，提交到第 3 行...'
    if(q.options?.length){
     let opts=document.createElement('div');opts.className='qopts'
     for(let opt of q.options){
      let ob=document.createElement('button');ob.type='button';ob.className='qopt';ob.textContent=opt
      ob.onclick=()=>{inp.value=opt;opts.querySelectorAll('.qopt').forEach(x=>x.classList.remove('sel'));ob.classList.add('sel')}
      opts.append(ob)
     }
     c.append(opts)
    }
    let bar=document.createElement('div');bar.className='qbar'
    let btn=document.createElement('button');btn.className='pri';btn.setAttribute('aria-label','提交回复');btn.innerHTML=UP_SVG
    btn.onclick=async()=>{
     if(!inp.value.trim())return;btn.disabled=true;lout.textContent='正在提交提问回复...'
     try{let r=await api('/agent/answer',{client:'codex',session:t.session,questionId:q.questionItemId||'',message:inp.value.trim()});lout.textContent='提问已提交（'+(r.via||'ok')+'）';loadQuestions()}
     catch(e){lout.textContent=e.message;btn.disabled=false}
    }
    bar.append(inp,btn);c.append(bar);box.append(c)
   }
  }
 }catch{}
}
function renderMarkdown(box,raw){
 let parts=(raw||'').split(/```([\s\S]*?)```/g)
 for(let i=0;i<parts.length;i++){
  if(i%2==1){
   let pre=document.createElement('pre'),code=document.createElement('code')
   let lines=parts[i].replace(/^\n/,'').split('\n')
   if(lines.length>1&&/^[a-z0-9_+-]{1,16}$/i.test(lines[0].trim()))lines.shift()
   code.textContent=lines.join('\n').replace(/\n$/,'');pre.append(code);box.append(pre)
   continue
  }
  let ul=null
  for(let line of parts[i].split('\n')){
   let t=line.trim();if(!t){ul=null;continue}
   if(/^#{1,4}\s+/.test(t)){ul=null;let h=document.createElement('h4');inlineMd(h,t.replace(/^#{1,4}\s+/,''));box.append(h)}
   else if(/^[-*•]\s+/.test(t)){if(!ul){ul=document.createElement('ul');box.append(ul)}let li=document.createElement('li');inlineMd(li,t.replace(/^[-*•]\s+/,''));ul.append(li)}
   else{ul=null;let p=document.createElement('p');inlineMd(p,line);box.append(p)}
  }
 }
}
function inlineMd(el,text){
 for(let tok of text.split(/(`[^`]+`|\*\*[^*]+\*\*)/g)){
  if(!tok)continue
  if(tok.startsWith('`')&&tok.endsWith('`')){let c=document.createElement('code');c.textContent=tok.slice(1,-1);el.append(c)}
  else if(tok.startsWith('**')&&tok.endsWith('**')){let b=document.createElement('strong');b.textContent=tok.slice(2,-2);el.append(b)}
  else el.append(document.createTextNode(tok))
 }
}
function leaveChat(){
 stopPoll();curSess=null;document.body.classList.remove('chatting')
 $('#chrome').hidden=false;$('#chat-view').hidden=true;$('#list-view').hidden=false
}
async function openSession(s){
 curSess=s;document.body.classList.add('chatting')
 $('#chrome').hidden=true;$('#list-view').hidden=true;$('#chat-view').hidden=false
 $('#c-title').textContent=s.title||s.id.slice(0,12)
 $('#c-d-btn').hidden=(curClient!='codex')
 cout.textContent='';await refreshSession(false)
 stopPoll();pollTimer=setInterval(()=>{if(curSess&&$('#c-stat').textContent=='运行中')refreshSession(true)},4500)
}
async function refreshSession(keep){
 if(!curSess)return;if(!keep)cout.textContent='正在同步对话...'
 try{
  let st=await api('/agent/status?client='+encodeURIComponent(curClient)+'&session='+encodeURIComponent(curSess.id))
  if(st){
   let run=st.status=='running'
   $('#c-dot').className='dot '+(run?'live':'idle')
   $('#c-stat').textContent=run?'运行中':'空闲'
   $('#b-steer').hidden=!(curClient=='codex'&&run)
   $('#c-meta').textContent=st.queuedCount?('· 排队 '+st.queuedCount):''
  }
  let rd=await api('/agent/read?client='+encodeURIComponent(curClient)+'&session='+encodeURIComponent(curSess.id)+'&limit=20')
  let box=$('#c-msgs');box.replaceChildren()
  for(let m of (rd?.messages||[])){
   let d=document.createElement('div');d.className='msg '+(m.role=='user'?'user':'agent')
   if(m.role=='user')d.textContent=m.text||'';else renderMarkdown(d,m.text||'')
   box.append(d)
  }
  if(!box.children.length){let e=document.createElement('div');e.className='empty';e.textContent='暂无可展示的消息记录';box.append(e)}
  if(!keep)window.scrollTo(0,document.body.scrollHeight)
  if(!keep)cout.textContent=''
 }catch(e){cout.textContent=e.message}
}
$('#b-ref').onclick=loadSessions
$('#b-new').onclick=()=>{$('#newbox').hidden=false}
$('#n-cancel').onclick=()=>{$('#newbox').hidden=true}
$('#newbox').onclick=e=>{if(e.target==$('#newbox'))$('#newbox').hidden=true}
$('#n-m-exec').onclick=()=>{newMode='execute';$('#n-m-exec').classList.add('on');$('#n-m-plan').classList.remove('on')}
$('#n-m-plan').onclick=()=>{newMode='plan';$('#n-m-plan').classList.add('on');$('#n-m-exec').classList.remove('on')}
$('#c-m-btn').onclick=()=>{chatMode=chatMode=='execute'?'plan':'execute';$('#c-m-btn span').textContent=chatMode=='execute'?'执行':'仅规划'}
$('#c-d-btn').onclick=()=>{chatDel=chatDel=='steer'?'queue':'steer';$('#c-d-btn span').textContent=chatDel=='steer'?'发并引导':'仅排队'}
$('#c-msg').oninput=e=>{e.target.style.height='auto';e.target.style.height=Math.min(132,e.target.scrollHeight)+'px'}
$('#n-go').onclick=async()=>{
 let msg=$('#n-msg').value.trim(),ws=$('#n-path').value.trim()||newWs
 if(!msg){lout.textContent='请先输入任务内容。';return}
 $('#n-go').disabled=true;lout.textContent='正在发起新对话...'
 try{
  let d=await api('/agent/new',{client:curClient,workspace:ws,mode:newMode,message:msg})
  $('#n-msg').value='';$('#newbox').hidden=true;lout.textContent=''
  if(d.session)openSession({id:d.session,title:msg.slice(0,24),workspace:ws});else loadSessions()
 }catch(e){lout.textContent=e.message}finally{$('#n-go').disabled=false}
}
$('#b-back').onclick=()=>{leaveChat();loadSessions()}
$('#b-crefresh').onclick=()=>refreshSession(false)
$('#b-steer').onclick=async()=>{
 if(!curSess)return;$('#b-steer').disabled=true;cout.textContent='正在触发引导...'
 try{let d=await api('/agent/steer',{client:'codex',session:curSess.id,all:true});cout.textContent='已触发引导（剩余排队 '+(d.remainingQueued??0)+'）';refreshSession(true)}
 catch(e){cout.textContent=e.message}finally{$('#b-steer').disabled=false}
}
$('#c-send').onclick=async()=>{
 if(!curSess)return;let msg=$('#c-msg').value.trim();if(!msg)return
 $('#c-send').disabled=true;cout.textContent='正在发送...'
 try{
  let d=await api('/agent/send',{client:curClient,session:curSess.id,workspace:curSess.workspace||'',mode:chatMode,delivery:chatDel,message:msg})
  $('#c-msg').value='';$('#c-msg').style.height='auto'
  let state=d.delivered=='steered'?'已直接引导':(d.delivered=='queued_fallback'||d.delivered=='queued'?'已入队等待':(d.reply?'已收到回复':'已发送'))
  cout.textContent=state+(d.steerError?(' · '+d.steerError):'')
  refreshSession(true)
 }catch(e){cout.textContent=e.message}finally{$('#c-send').disabled=false}
}
async function sync(){
 while(key){
  try{
   let d=await api('/state?after='+seq)
   if(!d)return
   if(seq==d.seq)continue
   seq=d.seq
   if(d.name)tip.textContent=d.name+' · 请在 Mac 上允许该设备'
   else show(d)
  }catch{
   seq=0;sdot.className='dot';cards.hidden=count.hidden=tabs.hidden=ctrl.hidden=true;tasks.replaceChildren()
   leaveChat();tip.textContent='与 Mac 连接中断，正在重连';await new Promise(r=>setTimeout(r,2500))
  }
 }
}
if(key)sync();else login('手机遥控 · 尚未连接')
"""#
}
