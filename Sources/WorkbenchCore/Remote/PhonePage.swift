extension RemoteApprovalServer {
    static let page = #"""
<!doctype html><html lang="zh"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Meridian · 手机遥控</title>
<style>
*{box-sizing:border-box}[hidden]{display:none!important}body{margin:auto;padding:20px 16px 40px;max-width:590px;background:white;color:#181921;font:15px/1.5 system-ui;overflow-wrap:anywhere}
h1,h2,p{margin:0}h1{font-size:23px;letter-spacing:-.7px}h2{font-size:17px;margin:22px 0 8px}
p,small{color:#626571}article,form,.card{border:1px solid #dedfe6;border-radius:15px;margin:12px 0;padding:14px}
button,input,textarea,select{appearance:none;font:inherit;border:0;border-radius:10px;background:#efeff3;color:inherit;padding:10px 12px;min-width:0}
button{cursor:pointer}article button,form button{flex:1}
article div button:first-child,form button,.pri{background:#5045d7;color:white}button:disabled{opacity:.55}
input,textarea,select{width:100%;background:#f6f6f9}
form input{letter-spacing:2px;font-size:18px;flex:1}
textarea{resize:vertical;min-height:74px;line-height:1.45}
article div,form div,section,.row{display:flex;gap:8px;margin-top:10px;align-items:center}section{justify-content:space-between;margin-top:4px}
article div{height:46px;margin-top:14px}article small{width:8em;text-align:right}
.done div,.receipt{color:#545969;font-size:14px}.receipt{background:#f7f7fa;padding:12px}
pre{font:13.5px/1.5 ui-monospace,monospace;white-space:pre-wrap;overflow-wrap:anywhere;background:#f7f7fa;border:1px solid #e5e6eb;border-radius:9px;padding:10px;margin:12px 0 6px}
pre span,.receipt span{display:inline-block;max-width:100%}em,summary{color:#5548c2;font-size:13px;font-style:normal}summary{cursor:pointer}small{flex:none}aside{padding:12px 0;border-top:1px solid #e7e7ed}
output{display:block;margin-top:8px;color:#545969;font-size:13.5px}#count{float:right;background:#f3f2fd;border-radius:16px;padding:6px 12px;color:#4e45be;font-size:14px}
nav{display:flex;gap:6px;margin:12px 0 6px;padding:4px;background:#f2f2f6;border-radius:12px;height:44px}
nav button{flex:1;padding:0;background:transparent;color:#555966;font-size:14px;font-weight:500;border-radius:9px}
nav button.on{background:white;color:#181921;font-weight:600}
.chips{display:flex;gap:6px;flex-wrap:wrap;margin:10px 0}.chips button{flex:none;padding:6px 11px;font-size:13px;background:#f2f2f6;color:#3c404d}
.chips button.on{background:#181921;color:white}.chips button.off{opacity:.45}
.tag{display:inline-block;font-size:12px;padding:2px 8px;border-radius:99px;background:#efeff3;color:#4c5160}
.tag.run{background:#eae8ff;color:#4e45be}.tag.warn{background:#fff1e6;color:#b24d00}
.sitem{padding:12px;border:1px solid #e4e5ec;border-radius:12px;margin:8px 0;cursor:pointer}
.sitem b{display:block;font-size:14.5px;margin-bottom:3px}.sitem p{font-size:12.5px}
.msgs{max-height:360px;overflow:auto;border:1px solid #e8e9ef;border-radius:12px;padding:10px;background:#fafafc;margin:10px 0}
.msg{padding:8px 10px;border-radius:10px;margin:6px 0;font-size:13.5px;white-space:pre-wrap;background:white;border:1px solid #ececf2}
.msg.user{background:#f3f2fd;border-color:#e0dcfb}.msg small{display:block;margin-bottom:3px;font-size:11.5px}
.ctrl-bar{display:flex;gap:6px;align-items:center;margin-top:8px}.ctrl-bar select{width:auto;padding:7px 10px;font-size:13px}
.qcard{border-color:#d8d2ff;background:#faf9ff}.qcard button{white-space:nowrap;flex:none}
</style>
<span id="count" hidden></span><h1>Meridian</h1><p id="status">手机遥控</p>
<form hidden><b>与 Mac 配对</b><p>在交付流水线的时间线里打开「手机遥控」。</p>
<div><input aria-label="配对码" placeholder="8 位配对码" inputmode="numeric" required maxlength="8" pattern="[0-9]{8}"><button>连接</button></div></form>
<nav id="tabs" hidden><button id="t-main" class="on">审批与任务</button><button id="t-ctrl">遥控 Agent</button></nav>
<main></main><output></output><footer></footer>
<div id="ctrl" hidden>
 <div class="chips" id="clients"></div>
 <div id="qs"></div>
 <div id="list-view">
  <div class="row"><button class="pri" id="b-new" style="flex:none">+ 新建对话</button><button id="b-ref" style="flex:none">刷新</button><small id="ax-tip" style="margin-left:auto"></small></div>
  <div class="card" id="newbox" hidden>
   <b>发起新对话</b>
   <div class="row"><select id="n-ws"></select><select id="n-mode" style="width:auto"><option value="execute">允许执行</option><option value="plan">仅规划</option></select></div>
   <div class="row"><input id="n-path" placeholder="工作区绝对路径（留空则用上方所选）"></div>
   <div class="row"><textarea id="n-msg" placeholder="输入要派给该客户端的任务内容..."></textarea></div>
   <div class="row"><button class="pri" id="n-go">发送并新建</button><button id="n-cancel">取消</button></div>
  </div>
  <div id="sess"></div>
 </div>
 <div id="chat-view" hidden>
  <div class="row"><button id="b-back" style="flex:none">← 返回</button><b id="c-title" style="flex:1;font-size:14.5px"></b><span class="tag" id="c-stat"></span></div>
  <div class="row"><button id="b-crefresh" style="flex:none">刷新对话</button><button class="pri" id="b-steer" style="flex:none" hidden>立即引导</button><small id="c-meta" style="margin-left:auto"></small></div>
  <div class="msgs" id="c-msgs"></div>
  <textarea id="c-msg" placeholder="输入消息发往该会话..."></textarea>
  <div class="ctrl-bar">
   <select id="c-mode"><option value="execute">执行</option><option value="plan">仅规划</option></select>
   <select id="c-del"><option value="steer">发并引导</option><option value="queue">仅排队</option></select>
   <button class="pri" id="c-send" style="flex:1">发送</button>
  </div>
 </div>
 <output id="c-out"></output>
</div>
<template><article><b></b><section><span></span><small></small></section><pre></pre><em></em>
<details><summary>查看完整内容</summary><pre></pre></details><div><button>批准</button><button>拒绝</button></div></article></template>
<script>
const $=s=>document.querySelector(s),form=$('form'),tip=$('#status'),cards=$('main'),tasks=$('footer'),count=$('#count'),note=$('output'),tabs=$('#tabs'),ctrl=$('#ctrl'),cout=$('#c-out')
let key=localStorage.meridianApproval||sessionStorage.meridianApproval||'',seq=0,view='main',agList=[],wsList=[],curClient='codex',curSess=null,agentOn=false,ctrlLoaded=false
function login(msg){
 localStorage.removeItem('meridianApproval');sessionStorage.removeItem('meridianApproval');key='';seq=0;ctrlLoaded=false
 tip.textContent=msg;form.hidden=false;tabs.hidden=true;ctrl.hidden=true;count.hidden=true;cards.hidden=true;tasks.hidden=true
 cards.replaceChildren();tasks.replaceChildren();note.textContent='';cout.textContent=''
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
 view=v;$('#t-main').classList.toggle('on',v=='main');$('#t-ctrl').classList.toggle('on',v=='ctrl')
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
 tip.textContent='手机遥控 · 已连接 Mac';agentOn=!!d.agentEnabled
 tabs.hidden=false;count.hidden=false;count.textContent='待审批 '+d.approvals.length;note.textContent=''
 cards.hidden=tasks.hidden=(view!='main');ctrl.hidden=(view!='ctrl')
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
  let row=document.createElement('aside'),p=document.createElement('p');row.textContent=t.title;p.textContent=t.project+' · '+t.state;row.append(p);tasks.append(row)
 }
}
async function loadControl(){
 if(!agentOn){cout.textContent='当前运行模式未开启本机客户端遥控。';return}
 cout.textContent='正在读取本机 Agent 客户端...'
 try{
  let d=await api('/agent/list');if(!d)return
  ctrlLoaded=true;agList=d.agents||[];wsList=d.workspaces||[]
  $('#ax-tip').textContent=d.accessibilityTrusted?'辅助功能已授权':'辅助功能未授权（运行中将退回排队）'
  let ready=agList.find(a=>a.id==curClient&&a.ready)||agList.find(a=>a.ready)||agList[0]
  if(ready)curClient=ready.id
  renderClients();renderWorkspaces();await loadSessions()
 }catch(e){cout.textContent=e.message}
}
function renderClients(){
 let box=$('#clients');box.replaceChildren()
 for(let a of agList){
  let b=document.createElement('button');b.textContent=a.name+(a.ready?'':' · 未就绪')
  b.className=(a.id==curClient?'on ':'')+(a.ready?'':'off')
  b.onclick=()=>{curClient=a.id;curSess=null;$('#chat-view').hidden=true;$('#list-view').hidden=false;renderClients();loadSessions()}
  box.append(b)
 }
}
function renderWorkspaces(){
 let sel=$('#n-ws');sel.replaceChildren()
 let empty=document.createElement('option');empty.value='';empty.textContent=wsList.length?'选择已配置项目':'手动输入路径';sel.append(empty)
 for(let w of wsList){let o=document.createElement('option');o.value=w.path;o.textContent=w.name;sel.append(o)}
}
async function loadSessions(){
 cout.textContent='正在加载会话...';$('#qs').replaceChildren()
 try{
  if(curClient=='codex')loadQuestions()
  let d=await api('/agent/sessions?client='+encodeURIComponent(curClient)+'&limit=16');if(!d)return
  let box=$('#sess');box.replaceChildren();let list=d.sessions||[]
  if(!list.length){let p=document.createElement('p');p.style.margin='14px 4px';p.textContent='暂无历史会话，可点击上方「+ 新建对话」直接发起。';box.append(p)}
  for(let s of list){
   let el=document.createElement('div');el.className='sitem'
   let b=document.createElement('b');b.textContent=s.title||s.id.slice(0,12)
   let p=document.createElement('p');let st=s.status=='running'?'运行中':(s.status=='idle'?'空闲':'')
   let ws=(s.workspace||s.workspaceGroup||'').split('/').filter(Boolean).pop()||''
   p.textContent=[st,ws,s.queuedCount?('排队 '+s.queuedCount):'',s.pendingQuestions?('待答 '+s.pendingQuestions):''].filter(Boolean).join(' · ')||s.id
   el.append(b,p);el.onclick=()=>openSession(s);box.append(el)
  }
  cout.textContent=''
 }catch(e){cout.textContent=e.message}
}
async function loadQuestions(){
 try{
  let d=await api('/agent/questions?client=codex');if(!d)return
  let box=$('#qs');box.replaceChildren()
  for(let t of (d.threads||[])){
   for(let q of (t.pendingQuestions||[])){
    let c=document.createElement('div');c.className='card qcard'
    let h=document.createElement('b');h.textContent='Codex 提问卡片 · '+(t.title||t.session.slice(0,8))
    let p=document.createElement('p');p.style.margin='6px 0';p.textContent=q.title+(q.options?.length?('（选项：'+q.options.join(' / ')+'）'):'')
    let inp=document.createElement('input');inp.placeholder='输入自定义回复，自动提交到第 3 行...'
    let row=document.createElement('div');row.className='row'
    let btn=document.createElement('button');btn.className='pri';btn.textContent='提交回复'
    btn.onclick=async()=>{
     if(!inp.value.trim())return;btn.disabled=true;cout.textContent='正在提交提问回复...'
     try{let r=await api('/agent/answer',{client:'codex',session:t.session,questionId:q.questionItemId||'',message:inp.value.trim()});cout.textContent='提问已提交（'+(r.via||'ok')+'）';loadQuestions()}
     catch(e){cout.textContent=e.message;btn.disabled=false}
    }
    row.append(inp,btn);c.append(h,p,row);box.append(c)
   }
  }
 }catch{}
}
async function openSession(s){
 curSess=s;$('#list-view').hidden=true;$('#chat-view').hidden=false
 $('#c-title').textContent=s.title||s.id.slice(0,12)
 $('#c-del').hidden=(curClient!='codex')
 await refreshSession()
}
async function refreshSession(keep){
 if(!curSess)return;if(!keep)cout.textContent='正在读取对话...'
 try{
  let st=await api('/agent/status?client='+encodeURIComponent(curClient)+'&session='+encodeURIComponent(curSess.id))
  if(st){
   let run=st.status=='running'
   $('#c-stat').textContent=run?'运行中':'空闲';$('#c-stat').className='tag '+(run?'run':'')
   $('#b-steer').hidden=!(curClient=='codex'&&run)
   $('#c-meta').textContent=st.queuedCount?('排队 '+st.queuedCount):''
  }
  let rd=await api('/agent/read?client='+encodeURIComponent(curClient)+'&session='+encodeURIComponent(curSess.id)+'&limit=16')
  let box=$('#c-msgs');box.replaceChildren()
  for(let m of (rd?.messages||[])){
   let d=document.createElement('div');d.className='msg '+(m.role=='user'?'user':'')
   let sm=document.createElement('small');sm.textContent=m.role=='user'?'你':'Agent'
   d.append(sm,document.createTextNode(m.text||''));box.append(d)
  }
  if(!box.children.length){let p=document.createElement('p');p.textContent='暂无可展示的消息记录。';box.append(p)}
  box.scrollTop=box.scrollHeight;if(!keep)cout.textContent=''
 }catch(e){cout.textContent=e.message}
}
$('#b-ref').onclick=loadSessions
$('#b-new').onclick=()=>{$('#newbox').hidden=!$('#newbox').hidden}
$('#n-cancel').onclick=()=>{$('#newbox').hidden=true}
$('#n-go').onclick=async()=>{
 let msg=$('#n-msg').value.trim(),ws=$('#n-path').value.trim()||$('#n-ws').value
 if(!msg){cout.textContent='请先输入任务内容。';return}
 $('#n-go').disabled=true;cout.textContent='正在发起新对话...'
 try{
  let d=await api('/agent/new',{client:curClient,workspace:ws,mode:$('#n-mode').value,message:msg})
  $('#n-msg').value='';$('#newbox').hidden=true
  cout.textContent='已发起（'+(d.via||d.delivered||'ok')+'）'
  if(d.session)openSession({id:d.session,title:msg.slice(0,24),workspace:ws});else loadSessions()
 }catch(e){cout.textContent=e.message}finally{$('#n-go').disabled=false}
}
$('#b-back').onclick=()=>{curSess=null;$('#chat-view').hidden=true;$('#list-view').hidden=false;loadSessions()}
$('#b-crefresh').onclick=()=>refreshSession(false)
$('#b-steer').onclick=async()=>{
 if(!curSess)return;$('#b-steer').disabled=true;cout.textContent='正在点击引导...'
 try{let d=await api('/agent/steer',{client:'codex',session:curSess.id,all:true});cout.textContent='已触发引导（剩余排队 '+(d.remainingQueued??0)+'）';refreshSession(true)}
 catch(e){cout.textContent=e.message}finally{$('#b-steer').disabled=false}
}
$('#c-send').onclick=async()=>{
 if(!curSess)return;let msg=$('#c-msg').value.trim();if(!msg)return
 $('#c-send').disabled=true;cout.textContent='正在发送...'
 try{
  let d=await api('/agent/send',{client:curClient,session:curSess.id,workspace:curSess.workspace||'',mode:$('#c-mode').value,delivery:$('#c-del').value,message:msg})
  $('#c-msg').value=''
  let state=d.delivered=='steered'?'已直接引导':(d.delivered=='queued_fallback'||d.delivered=='queued'?'已入队等待':(d.reply?'已回复':'已发送'))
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
   seq=0;cards.hidden=count.hidden=tabs.hidden=ctrl.hidden=true;tasks.replaceChildren()
   tip.textContent='与 Mac 连接中断，正在重连';await new Promise(r=>setTimeout(r,2500))
  }
 }
}
if(key)sync();else login('手机遥控 · 尚未连接')
</script></html>
"""#
}
