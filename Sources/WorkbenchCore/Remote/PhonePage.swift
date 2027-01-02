extension RemoteApprovalServer {
    static var page: String { pageHead + pageScript + "</script></body></html>" }

    private static let pageHead = #"""
<!doctype html><html lang="zh"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-status-bar-style" content="default">
<meta name="theme-color" content="#F7F7F9" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#111114" media="(prefers-color-scheme: dark)">
<title>Meridian · 手机遥控</title>
<style>
:root{--bg:#F7F7F9;--card:#FFFFFF;--sub:#F2F2F6;--ink:#1C1C21;--ink2:#4B4B53;--mut:#6E6E77;--line:#E3E3E8;--line2:#ECECF0;--sage:#5B8A74;--sage-bg:rgba(91,138,116,.13);--ochre:#AE7D53;--ochre-bg:rgba(174,125,83,.14);--lav:#786BA3;--sh:0 1px 2px rgba(20,20,28,.04),0 4px 12px rgba(20,20,28,.03);--glass:rgba(247,247,249,.86)}
@media(prefers-color-scheme:dark){:root{--bg:#111114;--card:#1A1A1F;--sub:#24242B;--ink:#F4F4F7;--ink2:#C4C4CC;--mut:#8B8B96;--line:#2C2C35;--line2:#23232B;--sage:#78B296;--sage-bg:rgba(120,178,150,.18);--ochre:#D4A06E;--ochre-bg:rgba(212,160,110,.18);--lav:#A697D4;--sh:0 1px 3px rgba(0,0,0,.35);--glass:rgba(17,17,20,.86)}}
*{box-sizing:border-box;-webkit-tap-highlight-color:transparent}[hidden]{display:none!important}
html,body{margin:0;padding:0;background:var(--bg);color:var(--ink);font:15px/1.5 -apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang SC",system-ui,sans-serif;-webkit-font-smoothing:antialiased;overflow-wrap:anywhere}
body{max-width:560px;margin:0 auto;padding:max(16px,env(safe-area-inset-top)) 16px max(34px,env(safe-area-inset-bottom))}
body.chatting{padding:0;max-width:560px}
h1,h2,p{margin:0}p,small{color:var(--mut)}
.top{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-bottom:2px}
.brand{display:flex;align-items:center;gap:8px}
.brand h1{font-size:22px;font-weight:700;letter-spacing:-.5px;line-height:1.15}
.dot{width:8px;height:8px;border-radius:99px;background:var(--mut);flex:none}
.dot.live{background:var(--sage);box-shadow:0 0 0 4px var(--sage-bg)}
.dot.idle{background:var(--line)}
#status{font-size:12.5px;color:var(--mut);margin:2px 0 12px}
#count{font-size:12px;font-weight:600;padding:4px 10px;border-radius:99px;background:var(--card);border:.5px solid var(--line);color:var(--ink2);white-space:nowrap}
nav{display:flex;gap:4px;padding:3px;height:40px;background:var(--sub);border-radius:12px;margin:0 0 14px}
nav button{flex:1;padding:0;border:0;border-radius:9.5px;background:transparent;color:var(--mut);font-size:13.5px;font-weight:600;cursor:pointer}
nav button.on{background:var(--card);color:var(--ink);box-shadow:0 1px 3px rgba(0,0,0,.08)}
form,.card,article{background:var(--card);border:.5px solid var(--line);border-radius:16px;padding:15px;margin:12px 0;box-shadow:var(--sh)}
form b{display:block;font-size:16px;margin-bottom:4px}form p{font-size:13px}
form div{display:flex;gap:8px;margin-top:14px;align-items:center}
input,textarea{appearance:none;font:inherit;color:var(--ink);background:var(--sub);border:.5px solid transparent;border-radius:12px;padding:10px 12px;width:100%;min-width:0;outline:none}
input:focus,textarea:focus{border-color:var(--ink2);background:var(--card)}
form input{font-size:18px;letter-spacing:3px;font-weight:600;text-align:center;flex:1}
button{appearance:none;font:inherit;border:0;border-radius:11px;background:var(--sub);color:var(--ink);padding:10px 14px;min-width:0;cursor:pointer;transition:opacity .15s,transform .1s}
button:active{transform:scale(.98)}button:disabled{opacity:.45;transform:none}
form button,article div button:first-child,.pri{background:var(--ink);color:var(--card);font-weight:600}
article b{display:block;font-size:15px;font-weight:650;letter-spacing:-.2px}
article section{display:flex;justify-content:space-between;align-items:center;gap:8px;margin-top:4px;font-size:12.5px;color:var(--mut)}
article small{width:7.5em;text-align:right;flex:none;font-size:12px}
article pre{font:12.5px/1.55 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre-wrap;overflow-wrap:anywhere;background:var(--bg);border:.5px solid var(--line);border-radius:10px;padding:10px 11px;margin:11px 0 6px;color:var(--ink)}
article pre span,.receipt span{display:inline-block;max-width:100%;color:var(--lav)}
article em{display:block;font-style:normal;font-size:12px;color:var(--ochre);margin:4px 0}
article summary{cursor:pointer;font-size:12.5px;color:var(--ink2);margin-top:4px}
article div{display:flex;gap:8px;height:44px;margin-top:13px;align-items:center}
article div button{flex:1;height:42px;padding:0 12px;font-size:14px}
.done div,.receipt{color:var(--mut);font-size:13.5px}.receipt{background:var(--card);padding:13px;border-radius:14px}
footer h2{font-size:13px;font-weight:600;color:var(--mut);letter-spacing:.3px;margin:20px 2px 8px}
aside{background:var(--card);border:.5px solid var(--line);border-radius:14px;padding:12px 14px;margin:8px 0;box-shadow:var(--sh)}
aside .t-row{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-top:7px}
aside .t-title{font-size:14.5px;font-weight:600;color:var(--ink)}
aside .t-meta{display:flex;align-items:center;gap:6px;font-size:12px;color:var(--mut)}
.badge{display:inline-flex;align-items:center;gap:4px;font-size:11.5px;font-weight:600;padding:2px 8px;border-radius:99px;background:var(--sub);color:var(--ink2)}
.badge.run{background:var(--sage-bg);color:var(--sage)}.badge.wait{background:var(--ochre-bg);color:var(--ochre)}
.chips{display:flex;gap:7px;overflow-x:auto;padding:2px 0 8px;margin:0 -16px;padding-left:16px;padding-right:16px;scrollbar-width:none}
.chips::-webkit-scrollbar{display:none}
.chips button{flex:none;display:inline-flex;align-items:center;gap:6px;padding:7px 12px;border-radius:99px;font-size:13px;font-weight:500;background:var(--card);border:.5px solid var(--line);color:var(--ink2);white-space:nowrap}
.chips button svg{width:14px;height:14px;flex:none}
.chips button.on{background:var(--ink);color:var(--card);border-color:var(--ink);font-weight:600}
.chips button.off{opacity:.42}
.sec-h{display:flex;align-items:center;justify-content:space-between;margin:14px 2px 8px}
.sec-h h2{font-size:13px;font-weight:600;color:var(--mut)}
.sec-r{display:flex;align-items:center;gap:8px}
.ico-btn{width:32px;height:32px;padding:0;border-radius:99px;display:inline-flex;align-items:center;justify-content:center;background:var(--card);border:.5px solid var(--line);color:var(--ink2);flex:none}
.ico-btn svg{width:15px;height:15px}
.qcard{border:.5px solid var(--line);background:var(--card);padding:15px;border-radius:16px;margin:8px 0 12px;box-shadow:var(--sh)}
.qhead{display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:6px}
.qhead b{font-size:14.5px;font-weight:650}.qhead span{font-size:11.5px;color:var(--ochre);font-weight:600}
.qbody{font-size:13.5px;color:var(--ink2);line-height:1.45;margin-bottom:10px}
.qopts{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px}
.qopt{padding:5px 11px;border-radius:99px;font-size:12.5px;background:var(--bg);border:.5px solid var(--line);color:var(--ink);flex:none}
.qopt.sel{background:var(--ink);color:var(--card);border-color:var(--ink)}
.qbar{display:flex;align-items:center;gap:6px;background:var(--sub);border-radius:14px;padding:4px 4px 4px 12px}
.qbar input{background:transparent;border:0;padding:6px 0;font-size:14px}
.qbar button{width:32px;height:32px;padding:0;border-radius:99px;flex:none;display:inline-flex;align-items:center;justify-content:center}
.sitem{display:flex;align-items:center;justify-content:space-between;gap:12px;background:var(--card);border:.5px solid var(--line);border-radius:15px;padding:13px 14px;margin:8px 0;box-shadow:var(--sh);cursor:pointer;transition:transform .1s}
.sitem:active{transform:scale(.99)}
.sinfo{min-width:0;flex:1}
.sitem b{display:block;font-size:14.5px;font-weight:600;color:var(--ink);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.smeta{display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-top:5px;font-size:12px;color:var(--mut)}
.wstag{background:var(--sub);color:var(--ink2);padding:1px 7px;border-radius:6px;font-size:11.5px;font-weight:500}
.fab{position:fixed;right:max(18px,calc(50% - 262px));bottom:max(22px,env(safe-area-inset-bottom));width:50px;height:50px;border-radius:99px;background:var(--ink);color:var(--card);display:flex;align-items:center;justify-content:center;box-shadow:0 6px 20px rgba(0,0,0,.22);z-index:20;padding:0}
.fab svg{width:22px;height:22px}
.sheet-bg{position:fixed;inset:0;background:rgba(15,15,20,.38);backdrop-filter:blur(4px);z-index:40;display:flex;align-items:flex-end;justify-content:center}
.sheet{width:100%;max-width:560px;background:var(--card);border-radius:22px 22px 0 0;padding:10px 18px max(22px,env(safe-area-inset-bottom));box-shadow:0 -8px 30px rgba(0,0,0,.16)}
.grab{width:36px;height:4px;border-radius:99px;background:var(--line);margin:0 auto 12px}
.sheet h3{margin:0 0 12px;font-size:16.5px;font-weight:700}
.ws-pills{display:flex;gap:6px;flex-wrap:wrap;margin-bottom:10px}
.ws-pills button{padding:5px 11px;border-radius:99px;font-size:12.5px;background:var(--sub);color:var(--ink2);flex:none}
.ws-pills button.on{background:var(--ink);color:var(--card)}
.pill-row{display:flex;gap:6px;align-items:center;flex-wrap:wrap;margin:10px 0}
.pill-t{padding:5px 10px;border-radius:99px;font-size:12px;font-weight:500;background:var(--sub);color:var(--ink2);border:.5px solid var(--line);display:inline-flex;align-items:center;gap:5px;flex:none}
.pill-t svg{width:12px;height:12px;flex:none}
.pill-t.on{background:var(--card);border-color:var(--ink2);color:var(--ink);font-weight:600}
#chat-view{display:flex;flex-direction:column;min-height:100dvh;background:var(--bg)}
.c-head{position:sticky;top:0;z-index:15;display:flex;align-items:center;gap:10px;padding:max(10px,env(safe-area-inset-top)) 14px 10px;background:var(--glass);backdrop-filter:blur(18px);-webkit-backdrop-filter:blur(18px);border-bottom:.5px solid var(--line)}
.c-tit{flex:1;min-width:0}
.c-tit b{display:block;font-size:15px;font-weight:650;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.c-sub{display:flex;align-items:center;gap:6px;font-size:11.5px;color:var(--mut);margin-top:1px}
.steer-btn{padding:6px 12px;border-radius:99px;font-size:12.5px;font-weight:600;background:var(--card);border:.5px solid var(--line);color:var(--ink);white-space:nowrap;flex:none}
.c-msgs{flex:1;padding:12px 14px 156px;display:flex;flex-direction:column;gap:10px}
.msg{max-width:100%;font-size:14.5px;line-height:1.58;color:var(--ink)}
.msg.user{align-self:flex-end;max-width:85%;background:var(--sub);border-radius:18px 18px 5px 18px;padding:10px 14px;white-space:pre-wrap}
.msg.agent{align-self:stretch;background:var(--card);border:.5px solid var(--line);border-radius:16px;padding:13px 14px;box-shadow:var(--sh)}
.msg.agent h4{margin:6px 0 4px;font-size:14.5px;font-weight:700}
.msg.agent p{color:var(--ink);margin:4px 0}
.msg.agent code{font:12.5px/1.4 ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--sub);padding:1px 5px;border-radius:5px}
.msg.agent pre{margin:8px 0;padding:10px 12px;border-radius:10px;background:var(--bg);border:.5px solid var(--line);overflow-x:auto;font:12.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;white-space:pre}
.msg.agent pre code{background:transparent;padding:0}
.msg.agent ul{margin:5px 0;padding-left:18px}.msg.agent li{margin:2px 0}
.c-foot{position:fixed;left:50%;transform:translateX(-50%);bottom:0;width:100%;max-width:560px;padding:8px 12px max(12px,env(safe-area-inset-bottom));background:linear-gradient(to top,var(--bg) 76%,transparent);z-index:18}
.composer{background:var(--card);border:.5px solid var(--line);border-radius:18px;padding:8px 8px 8px 12px;box-shadow:0 4px 18px rgba(0,0,0,.07)}
.composer textarea{background:transparent;border:0;padding:4px 0 6px;min-height:36px;max-height:132px;resize:none;font-size:14.5px;line-height:1.45}
.c-bar{display:flex;align-items:center;justify-content:space-between;gap:6px;margin-top:2px}
.c-togs{display:flex;align-items:center;gap:6px;flex-wrap:wrap}
.send-btn{width:34px;height:34px;padding:0;border-radius:99px;display:inline-flex;align-items:center;justify-content:center;flex:none}
.send-btn svg{width:16px;height:16px}
output{display:block;font-size:12.5px;color:var(--mut);margin:6px 2px}
#c-out{text-align:center;margin:0 0 6px;min-height:16px;font-size:12px;color:var(--ink2)}
.empty{text-align:center;padding:34px 16px;color:var(--mut);font-size:13.5px}
</style>
<body>
<div id="chrome">
 <div class="top"><div class="brand"><h1>Meridian</h1><span class="dot" id="sdot"></span></div><span id="count" hidden></span></div>
 <p id="status">手机遥控</p>
 <form hidden><b>与 Mac 配对</b><p>在交付流水线的时间线里打开「手机遥控」。</p>
 <div><input aria-label="配对码" placeholder="8 位配对码" inputmode="numeric" required maxlength="8" pattern="[0-9]{8}"><button>连接</button></div></form>
 <nav id="tabs" hidden><button id="t-main" class="on">审批与任务</button><button id="t-ctrl">遥控 Agent</button></nav>
</div>
<main></main><output></output><footer></footer>
<div id="ctrl" hidden>
 <div id="list-view">
  <div class="chips" id="clients"></div>
  <div id="qs"></div>
  <div class="sec-h"><h2>活跃会话</h2><div class="sec-r"><small id="ax-tip"></small><button class="ico-btn" id="b-ref" aria-label="刷新"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><path d="M21 3v6h-6"/></svg></button></div></div>
  <div id="sess"></div>
  <output id="l-out"></output>
  <button class="fab" id="b-new" aria-label="新建对话"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg></button>
 </div>
 <div class="sheet-bg" id="newbox" hidden>
  <div class="sheet">
   <div class="grab"></div>
   <h3>发起新对话</h3>
   <div class="ws-pills" id="ws-pills"></div>
   <input id="n-path" placeholder="工作区绝对路径（留空则用上方项目）">
   <div class="pill-row">
    <button type="button" class="pill-t on" id="n-m-exec"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M13 2L3 14h9l-1 8 10-12h-9l1-8z"/></svg><span>允许执行</span></button>
    <button type="button" class="pill-t" id="n-m-plan"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="9"/><circle cx="12" cy="12" r="3"/></svg><span>仅规划</span></button>
   </div>
   <textarea id="n-msg" rows="3" placeholder="输入要派给该客户端的任务内容..."></textarea>
   <div class="pill-row" style="margin-top:12px">
    <button class="pri" id="n-go" style="flex:1">发起对话</button>
    <button id="n-cancel">取消</button>
   </div>
  </div>
 </div>
 <div id="chat-view" hidden>
  <div class="c-head">
   <button class="ico-btn" id="b-back" aria-label="返回"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M15 18l-6-6 6-6"/></svg></button>
   <div class="c-tit"><b id="c-title"></b><div class="c-sub"><span class="dot" id="c-dot"></span><span id="c-stat">空闲</span><span id="c-meta"></span></div></div>
   <button class="ico-btn" id="b-crefresh" aria-label="刷新对话"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M21 12a9 9 0 1 1-2.64-6.36"/><path d="M21 3v6h-6"/></svg></button>
   <button class="steer-btn" id="b-steer" hidden>引导</button>
  </div>
  <div class="c-msgs" id="c-msgs"></div>
  <div class="c-foot">
   <output id="c-out"></output>
   <div class="composer">
    <textarea id="c-msg" rows="1" placeholder="回复 Agent..."></textarea>
    <div class="c-bar">
     <div class="c-togs">
      <button type="button" class="pill-t on" id="c-m-btn"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M13 2L3 14h9l-1 8 10-12h-9l1-8z"/></svg><span>执行</span></button>
      <button type="button" class="pill-t on" id="c-d-btn"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M22 2L11 13M22 2l-7 20-4-9-9-4 20-7z"/></svg><span>发并引导</span></button>
     </div>
     <button class="pri send-btn" id="c-send" aria-label="发送"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"><path d="M12 19V5M5 12l7-7 7 7"/></svg></button>
    </div>
   </div>
  </div>
 </div>
</div>
<template><article><b></b><section><span></span><small></small></section><pre></pre><em></em>
<details><summary>查看完整内容</summary><pre></pre></details><div><button>批准</button><button>拒绝</button></div></article></template>
<script>
"""#
}
