extension RemoteApprovalServer {
    static let page = #"""
<!doctype html><html lang="zh"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Meridian · 手机审批</title>
<style>
*{box-sizing:border-box}body{margin:auto;padding:20px 16px 40px;max-width:590px;background:white;color:#181921;font:15px/1.5 system-ui;overflow-wrap:anywhere}
h1,h2,p{margin:0}h1{font-size:23px;letter-spacing:-.7px}h2{font-size:17px;margin:22px 0 8px}
p,small{color:#626571}article,form{border:1px solid #dedfe6;border-radius:15px;margin:14px 0;padding:16px}
button,input{appearance:none;font:inherit;border:0;border-radius:10px;background:#efeff3;color:inherit;padding:11px;min-width:0;flex:1}
button:first-child,form button{background:#5045d7;color:white}button:disabled{opacity:.6}
input{width:100%;background:#f6f6f9;letter-spacing:2px;font-size:18px}
div,section{display:flex;gap:10px;margin-top:14px;align-items:center}section{justify-content:space-between;margin-top:4px}
article div{height:46px}article small{width:8em;text-align:right}
.done div,.receipt{color:#545969;font-size:14px}.receipt{background:#f7f7fa;padding:12px}
pre{font:14px/1.55 ui-monospace,monospace;white-space:pre-wrap;overflow-wrap:anywhere;background:#f7f7fa;border:1px solid #e5e6eb;border-radius:9px;padding:10px;margin:13px 0 6px}
pre span,.receipt span{display:inline-block;max-width:100%}em,summary{color:#5548c2;font-size:13px;font-style:normal}summary{cursor:pointer}small{flex:none}aside{padding:13px 0;border-top:1px solid #e7e7ed}
output{display:block;margin-top:8px;color:#545969}#count{float:right;background:#f3f2fd;border-radius:16px;padding:6px 12px;color:#4e45be;font-size:14px}
</style>
<span id="count" hidden></span><h1>Meridian</h1><p id="status">手机审批</p>
<form hidden><b>与 Mac 配对</b><p>在交付流水线的时间线里打开「手机审批」。</p>
<div><input aria-label="配对码" placeholder="8 位配对码" inputmode="numeric" required maxlength="8" pattern="[0-9]{8}"><button>连接</button></div></form>
<main></main><output></output><footer></footer>
<template><article><b></b><section><span></span><small></small></section><pre></pre><em></em>
<details><summary>查看完整内容</summary><pre></pre></details><div><button>批准</button><button>拒绝</button></div></article></template>
<script>
const $=s=>document.querySelector(s),form=$('form'),tip=$('#status'),cards=$('main'),tasks=$('footer'),count=$('#count'),note=$('output')
let key=sessionStorage.meridianApproval,seq=0
function login(msg){
 sessionStorage.removeItem('meridianApproval');key='';seq=0;tip.textContent=msg;form.hidden=false;count.hidden=true
 cards.replaceChildren();tasks.replaceChildren();note.textContent=''
}
async function api(url,body){
 let r=await fetch(url,{method:body?'POST':'GET',headers:{'Content-Type':'application/json',Authorization:'Bearer '+(key||'')},body:JSON.stringify(body)})
 if(r.status==401){login(body?.code?'配对码无效或已过期':'连接已撤销，请重新配对');return}
 if(r.status==409){note.textContent='此请求已结束';return}
 if(!r.ok)throw Error()
 return r.json()
}
form.onsubmit=async e=>{
 e.preventDefault();let btn=$('form button');btn.disabled=true
 try{
  let d=await api('/pair',{code:$('input').value})
  if(d){key=sessionStorage.meridianApproval=d.token;form.hidden=true;form.reset();sync()}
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
 tip.textContent='手机审批 · 已连接 Mac'
 cards.hidden=count.hidden=false;count.textContent='待审批 '+d.approvals.length;note.textContent=''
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
   seq=0;cards.hidden=count.hidden=true;tasks.replaceChildren()
   tip.textContent='与 Mac 连接中断，正在重连';await new Promise(r=>setTimeout(r,2500))
  }
 }
}
if(key)sync();else login('手机审批 · 尚未连接')
</script></html>
"""#
}
