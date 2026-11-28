(function () {
'use strict';
const root=document.getElementById('nrdual');
function syncTheme(){
  for(let p=root.parentElement;p;p=p.parentElement){
    const rgb=getComputedStyle(p).backgroundColor.match(/[\d.]+/g);
    if(rgb&&rgb.length>=3&&Number(rgb[3]??1)>.7){
      root.classList.toggle('nd-dark',(+rgb[0]*.213+rgb[1]*.715+rgb[2]*.072)<130);return;
    }
  }
  root.classList.toggle('nd-dark',matchMedia('(prefers-color-scheme: dark)').matches);
}
syncTheme();
matchMedia('(prefers-color-scheme: dark)').addEventListener('change',syncTheme);
const el=id=>document.getElementById('nd-'+id);
const tabs=Array.from(el('tabs').querySelectorAll('[role="tab"]'));
function showTab(tab) {
  for(const item of tabs) {
    const active=item===tab;
    item.setAttribute('aria-selected',String(active));
    item.tabIndex=active?0:-1;
    document.getElementById(item.getAttribute('aria-controls')).hidden=!active;
  }
}
function restoreTab() {
  showTab(tabs.find(tab=>'#'+tab.id.slice(7)===location.hash)||tabs[0]);
}
for(const tab of tabs) {
  tab.addEventListener('click',()=>{
    const hash='#'+tab.id.slice(7);
    if(location.hash!==hash) history.pushState(null,'',hash);
    showTab(tab);
  });
  tab.addEventListener('keydown',event=>{
    const i=tabs.indexOf(tab);
    const next={ArrowLeft:(i+tabs.length-1)%tabs.length,ArrowRight:(i+1)%tabs.length,Home:0,End:tabs.length-1}[event.key];
    if(next===undefined)return;
    event.preventDefault();tabs[next].focus();tabs[next].click();
  });
}
restoreTab();
window.addEventListener('hashchange',restoreTab);
const types={expr:'组合表达式',domain:'域名及子域',cidr:'IP 地址 / 网段',group:'地区 / ASN',tcp:'TCP 目的端口',udp:'UDP 目的端口'};
const macPattern=/^(?:[0-9a-f]{2}:){5}[0-9a-f]{2}$/i;
let live, saved, ruleDraft=[], pins=new Map(), protection=new Set(), priority=false;
let busy=false, loading=false, queued=false, editing=null, deviceSig='', prioritySig='', policyDirty=false, devicesDirty=false;
let lastTime=0, lastLinks=[], apnDirty=false, epoch=0;
let hits=null, enableNotice="";
const advancedDirty=new Set();
const editor=window.createNradioRuleEditor(el,node,button);
const notices=new Map();
function notice(box,value){
  notices.set(box,value);box.textContent=privacy.format(value);
}
const privacy=window.createNradioPrivacy(el('form'),[el('eye'),el('editor-eye')],()=>{
  for(const [box,value] of notices)box.textContent=privacy.format(value);
  if(live){deviceSig='';prioritySig='';cards(live);drawDevices();advancedStatus();controls();}
  drawRules();board.repaint();
});
const board=window.createNradioTopology(refresh,privacy.format);
el('topology').append(board.node);

function node(tag,text,cls){
  const n=document.createElement(tag);
  if(text!=null)n.textContent=text;
  if(cls)n.className=cls;
  return n;
}
function button(text,fn,title){
  const b=node('button',text); b.type='button'; b.addEventListener('click',fn);
  if(title){b.title=title;b.setAttribute('aria-label',title);}
  return b;
}
function parse(text){
  const result={priority:false,protected:[],pins:new Map(),rules:[]};
  for(const line of text.trim().split(/\n/)){
    const [kind,pdu,value,filter='']=line.trim().split(/\s+/);
    if(kind==='expr')result.rules.push({kind,pdu,value:line.trim().replace(/^expr\s+[12]\s+/,''),filter:''});
    else if(kind==='priority')result.priority=pdu==='1';
    else if(kind==='protect')result.protected.push(value.toLowerCase());
    else if(kind==='device'){const key=value.toLowerCase();if(!result.pins.has(key))result.pins.set(key,pdu);}
    else if(kind in types)result.rules.push({kind,pdu,value,filter});
  }
  return result;
}
function serialize(p){
  const lines=['priority '+Number(p.priority)+' -'];
  for(const m of p.protected)lines.push('protect 1 '+m);
  for(const [m,pdu] of p.pins)lines.push('device '+pdu+' '+m);
  for(const r of p.rules)lines.push([r.kind,r.pdu,r.value,r.filter].filter(Boolean).join(' '));
  return lines.join('\n')+'\n';
}
function restorePolicy(p){
  priority=p.priority;protection=new Set(p.protected);
  policyDirty=false;prioritySig='';el('priority').checked=priority;drawRules();
}
function restoreDevices(p){pins=new Map(p.pins);devicesDirty=false;deviceSig='';}
function advancedStatus(){
  const upstream=Array.isArray(live.dns.upstream)?live.dns.upstream:[];
  if(!advancedDirty.has('dns')){
    el('dns').value=live.dns.mode;
    el('servers').value=live.dns.mode==='custom'?upstream.join(' '):'';
  }
  if(!advancedDirty.has('fallback6'))el('fallback6').value=live.fallback6;
  if(!advancedDirty.has('lan4'))el('lan4').checked=live.lan4;
  el('upstream').textContent=live.dns.note||(upstream.length?'当前上游 '+privacy.format(upstream.join('、')):'尚未取得上游 DNS');
}
function controls(){
  const ready=!!live&&!busy&&!live.enabling;
  for(const section of root.querySelectorAll('section,details.dp-settings'))section.inert=busy||!!(live&&live.enabling);
  for(const k of ['rule-add','priority','device-add'])el(k).disabled=!ready;
  el('probe').disabled=!ready||!!live?.probing;
  el('probe').textContent=live?.probing?'正在查询外网 IP…':'刷新外网 IP 与协商参数';
  for(const [key,dirty] of [['policy',policyDirty],['device',devicesDirty]]){
    el(key+'-save').disabled=!ready||!dirty;el(key+'-undo').disabled=!ready||!dirty;
    el(key+'-dirty').textContent=dirty?'有未保存的修改':'';
  }
  const locked=!ready||live.enabled||live.recovery;
  el('proto').disabled=locked;el('apn').disabled=locked||el('proto').value==='KEEP';
  el('apn-save').disabled=locked||!apnDirty;
  const dnsLocked=!ready||!!live.dns.locked;
  el('dns').disabled=el('servers').disabled=dnsLocked;
  el('servers').hidden=el('servers-label').hidden=el('dns').value!=='custom';
  el('servers').type=privacy.hidden&&document.activeElement!==el('servers')?'password':'text';
  el('dns-save').disabled=dnsLocked||el('dns').value==='system'||!advancedDirty.has('dns');
  el('fallback6').disabled=el('lan4').disabled=!ready;
  el('fallback-save').disabled=!ready||!advancedDirty.has('fallback6');
  el('lan4-save').disabled=!ready||!advancedDirty.has('lan4');
  if(el('power'))el('power').disabled=!ready;
}
function dirty(which){
  if(which==='policy')policyDirty=true;else devicesDirty=true;
  controls();
}
async function request(path,form){
  const opts={cache:'no-store'};
  if(form){opts.method='POST';opts.body=new URLSearchParams({...form,token:root.dataset.token});}
  const res=await fetch(root.dataset.base+'/'+path,opts);
  if(!res.ok)throw Error('请求失败（HTTP '+res.status+'）');
  try{return await res.json();}catch(e){throw Error('登录状态已过期，请重新登录。');}
}
async function perform(op,data,done,errorBox=el('msg'),extra={}){
  if(busy)return false;
  busy=true;epoch++;controls();notice(errorBox,'正在处理…');
  try{
    const r=await request('action',{op,data:data||'',...extra});
    if(!r.ok)throw Error(r.message||'操作失败');
    if(done)done();
    notice(errorBox,'');
    return true;
  }catch(e){notice(errorBox,e.message);return false;}
  finally{busy=false;controls();refresh();}
}
function commit(which){
  if(!saved)return;
  const p=parse(saved);
  if(which==='policy'){p.priority=priority;p.protected=[...protection];}
  else p.pins=pins;
  const payload=serialize(p);
  perform('save',payload,()=>{saved=payload;hits=null;drawRules();if(which==='policy')policyDirty=false;else devicesDirty=false;},el('msg'),{base:saved});
}
function nameOf(c){return privacy.format(c.name||c.ip||c.mac);}
function devices(){
  const m=new Map();
  for(const c of (Array.isArray(live?.clients)?live.clients:[]))m.set(c.mac.toLowerCase(),c);
  for(const mac of [...protection,...pins.keys()])if(!m.has(mac))m.set(mac,{mac,ip:'',name:live.client_names?.[mac]||''});
  return [...m].sort((a,b)=>a[0].localeCompare(b[0]));
}
function drawDevices(){
  const entries=devices();
  const ps=JSON.stringify([entries,priority,[...protection]]);
  if(ps!==prioritySig){
    const items=entries.map(([mac,c])=>{
      const label=node('label'),box=node('input');box.type='checkbox';box.checked=protection.has(mac);box.disabled=!priority;
      box.onchange=()=>{if(box.checked)protection.add(mac);else protection.delete(mac);dirty('policy');};
      label.title=privacy.format([c.ip,mac].filter(Boolean).join(' · '));label.append(box,document.createTextNode(nameOf(c)));return label;
    });
    el('priority-devices').replaceChildren(...(items.length?items:[node('small','暂无可选设备','dp-muted')]));
    prioritySig=ps;
  }
  const ds=JSON.stringify([entries,[...pins]]);
  if(ds===deviceSig)return;deviceSig=ds;
  const rows=entries.map(([mac,c])=>{
    const row=node('div',null,'nd-row'),title=node('div'),sel=node('select');
    title.append(node('strong',nameOf(c)),node('small',privacy.format([mac,c.name&&c.ip].filter(Boolean).join(' · '))));
    for(const [v,t] of [['','自动分流'],['1','PDU 1'],['2','PDU 2']])sel.add(new Option(t,v));
    sel.value=pins.get(mac)||'';sel.setAttribute('aria-label',nameOf(c)+' 的出口');sel.dataset.mac=mac;
    sel.onchange=()=>{if(sel.value)pins.set(mac,sel.value);else pins.delete(mac);dirty('device');deviceSig='';};
    row.append(title,sel);return row;
  });
  el('devices').replaceChildren(...(rows.length?rows:[node('p','暂未发现设备，可手动添加 MAC。','nd-empty')]));
}
async function writeRules(rules,errorBox=el('rule-notice')){
  const p=parse(saved);p.rules=rules;const payload=serialize(p);
  return perform('save',payload,()=>{saved=payload;hits=null;ruleDraft=rules;drawRules();},errorBox,{base:saved});
}
function swap(i,j){const rules=ruleDraft.slice();[rules[i],rules[j]]=[rules[j],rules[i]];writeRules(rules);}
function removeRule(i){
  if(window.confirm('删除这条规则？\n'+privacy.format(editor.summary(ruleDraft[i]))))writeRules(ruleDraft.filter((_,j)=>i!==j));
}
function drawRules(){
  const rows=ruleDraft.map((r,i)=>{
    const row=node('div',null,'nd-row'), info=node('div'), actions=node('div',null,'nd-row-actions');
    info.append(node('strong',privacy.format(editor.summary(r))));
    if(hits?.[i])info.append(node('small','本轮命中 · IPv4 '+hits[i].v4+' 次 / IPv6 '+hits[i].v6+' 次'));
    const up=button('↑',()=>swap(i,i-1),'上移规则'),down=button('↓',()=>swap(i,i+1),'下移规则');
    up.disabled=!i;down.disabled=i===ruleDraft.length-1;
    actions.append(button('编辑',()=>openRule(i)),up,down,button('删除',()=>removeRule(i)));
    row.append(info,node('span','PDU '+r.pdu,'nd-chip'),actions);return row;
  });
  el('rules').replaceChildren(...(rows.length?rows:[node('p','尚无自定义规则','nd-empty')]));
}
function dialogMode(kind){
  notice(el('error'),'');el('rule-fields').hidden=kind==='device';el('presets').hidden=kind==='device';
  el('mac-fields').hidden=kind!=='device';el('presets').open=false;
}
function fill(r){editor.set(r);el('target').value=r?.pdu||'2';}
function openRule(i){
  if(busy)return;
  editing={kind:'rule',index:i,baseRules:JSON.stringify(ruleDraft)};dialogMode('rule');
  el('editor-title').textContent=i==null?'新建分流规则':'编辑分流规则';
  el('confirm').textContent='保存规则';fill(i==null?null:ruleDraft[i]);el('editor').showModal();privacy.syncFields();if(privacy.hidden)el('editor-eye').focus();else editor.focus();
}
async function confirm(event){
  event.preventDefault();if(busy)return;
  try{
    if(editing.kind==='device'){
      const m=el('mac').value.trim().toLowerCase();if(!macPattern.test(m))throw Error('请填写完整的设备 MAC 地址。');
      pins.set(m,el('target').value);dirty('device');drawDevices();
    }else{
      if(editing.baseRules!==JSON.stringify(ruleDraft))throw Error('规则列表已在别处修改，请关闭后重新编辑。');
      const value=editor.value(),pdu=el('target').value,old=ruleDraft[editing.index];
      const r=old&&editor.exprOf(old)===value?{...old,pdu}:{kind:'expr',pdu,value,filter:''};
      const rules=ruleDraft.slice();if(editing.index==null)rules.push(r);else rules[editing.index]=r;
      el('form').inert=true;
      try{if(!await writeRules(rules,el('error')))return;}
      finally{el('form').inert=false;}
      notice(el('rule-notice'),live.enabled?'规则已保存，对新连接生效。':'规则已保存，启用第二路后生效。');
    }
    el('editor').close();
  }catch(e){notice(el('error'),e.message);}
}
el('editor').addEventListener('cancel',event=>{if(busy)event.preventDefault();});
function metric(value){return Number.isFinite(value)?Number(value.toFixed(value<10?2:1))+' Mbps':'—';}
function renderPublic(card,p,family,now){
  const field=card.querySelector('[data-k="public'+family+'"]'), sample=p['observed'+family];
  if(!sample){field.textContent=privacy.format(p['public'+family])||(p['v'+family]?'待查询':'—');return;}
  const rows=Array.isArray(sample.rows)?sample.rows:[], children=[];
  if(!rows.some(row=>row.current)){
    const label=!p['v'+family]?'—':!sample.checked?'待查询':now-sample.checked>=3600?'记录已过期，请刷新':'本次未查到';
    children.push(node('span',label));
  }
  for(const row of rows){
    const item=node('div',null,'nd-public-row');
    const time=new Date(row.seen*1000).toLocaleTimeString('zh-CN',{hour:'2-digit',minute:'2-digit',hour12:false});
    item.append(node('span',privacy.format(row.ip)),node('small',
      (row.current?'最近查询':'此前见过')+' '+time,'dp-muted'));
    children.push(item);
  }
  field.replaceChildren(...children);
}
function cards(d){
  const dt=d.time-lastTime;
  d.links.forEach((p,i)=>{
    const card=el('cards').children[i],set=(k,v)=>{card.querySelector('[data-k="'+k+'"]').textContent=v;};
    set('state',p.name?(p.up?'已连接':'未连接'):'未检测到');card.querySelector('[data-k=state]').classList.toggle('dp-good',p.up);
    renderPublic(card,p,4,d.time);renderPublic(card,p,6,d.time);
    set('local',privacy.format([p.name,p.v4,p.v6].filter(Boolean).join(' · '))||'—');
    set('down',p.down_kbps?metric(p.down_kbps/1000):'—');set('up',p.up_kbps?metric(p.up_kbps/1000):'—');
    set('quality',p.qos||'');const old=lastLinks[i];
    if(dt!==0||!old){
      const ok=old&&p.up&&old.up&&old.name===p.name&&dt>0&&dt<=20&&p.rx>=old.rx&&p.tx>=old.tx;
      set('traffic','实时下行 '+metric(ok?(p.rx-old.rx)*8e-6/dt:NaN)+' · 上行 '+metric(ok?(p.tx-old.tx)*8e-6/dt:NaN));
    }
  });
  el('power').textContent=d.enabling?'正在启用…':d.recovery?'重试恢复':d.enabled?'关闭第二路':'启用第二路';
  lastTime=d.time;lastLinks=d.links;
}
function initCards(){
  for(const i of [1,2]){
    const c=node('section',null,'dp-card'), h=node('div',null,'dp-cardhead');
    function field(k,cls,tag='div'){const a=node(tag,'—',cls);a.dataset.k=k;return a;}
    h.append(node('h3',i===1?'PDU 1 · 主连接':'PDU 2 · 第二路'),field('state','dp-badge'));
    const addresses=node('dl',null,'nd-addresses');
    for(const family of [4,6]) addresses.append(node('dt','外网 IPv'+family),field('public'+family,'nd-address','dd'));
    c.append(h,addresses,field('traffic','dp-traffic'));
    const negotiated=node('details',null,'nd-negotiated');
    negotiated.append(node('summary','接口与协商参数'),field('local','dp-muted'));
    const grid=node('div',null,'dp-qos-grid');
    for(const [k,title] of [['down','下行 AMBR'],['up','上行 AMBR']]){const part=node('div');part.append(node('div',title,'dp-muted'),field(k,'dp-qos-value'));grid.append(part);}
    negotiated.append(grid,field('quality','dp-quality'));c.append(negotiated);
    if(i===2){const b=button('读取中',()=>{
      if(live.enabled||live.recovery)return perform('disable');
      const single=!live.links[1]?.name;
      if(single&&!window.confirm('首次启用需要备份并初始化第二个 USB 网卡，可能重启模组一次。所有设备的蜂窝网络会短暂中断。继续吗？'))return;
      return perform('enable','',null,el('msg'),{prepare_usb:single?'1':'0'});
    });b.id='nd-power';b.disabled=true;const a=node('div',null,'dp-actions');a.append(b);c.append(a);}
    el('cards').append(c);
  }
}
async function refresh(){
  if(document.hidden||busy)return;if(loading){queued=true;return;}
  loading=true;const version=epoch;
  try{
    const d=await request('status'+(board.wantsSample()?'?topology=1':''));
    if(version!==epoch||!Array.isArray(d.links))return;
    const initial=!live;live=d;
    const enableMessage=d.enabling?'正在启用第二路，等待模组和主会话就绪…':d.enable_error||'';
    if(enableMessage||enableNotice){notice(el('msg'),enableMessage);enableNotice=enableMessage;}
    if(initial||saved!==d.policy){
      saved=d.policy;hits=null;const p=parse(saved);ruleDraft=p.rules;drawRules();if(!policyDirty)restorePolicy(p);if(!devicesDirty)restoreDevices(p);
    }
    if(!apnDirty){el('proto').value=d.proto;el('apn').value=d.apn;}
    advancedStatus();
    const fallback=parse(saved);const route=fallback.priority&&fallback.protected.length?'2':'1';
    el('hits').hidden=!d.enabled||!ruleDraft.length;
    el('rule-state').textContent=d.recovery?'第二路正在恢复，暂不能分流。':!d.enabled?'第二路已关闭，流量走 PDU 1。':!d.links[1]?.up?'第二路已启用，正在等待连接。':'从上往下匹配。未命中的设备和流量走 PDU '+route+'。';
    cards(d);drawDevices();controls();
    board.update({time:d.time,devices:Array.isArray(d.clients)?d.clients:[],pdps:d.links.map((p,i)=>({...p,cid:i+1,device:p.name})),topology:d.topology});
  }catch(e){notice(el('msg'),e.message);}
  finally{loading=false;if(queued){queued=false;refresh();}}
}
el('priority').onchange=()=>{priority=el('priority').checked;dirty('policy');drawDevices();};
el('rule-add').onclick=()=>openRule(null);
el('hits').onclick=async()=>{
  el('hits').disabled=true;
  try{const d=await request('hits');if(!d.ok||d.policy!==saved)throw Error(d.message||'规则已更新，请重新查询');
    hits=d.rows;drawRules();notice(el('rule-notice'),'按新连接首次匹配计数，重新应用分流链后清零。');
  }catch(e){notice(el('rule-notice'),e.message);}finally{el('hits').disabled=false;}
};
el('form').onsubmit=confirm;
for(const id of ['cancel','close'])el(id).onclick=()=>el('editor').close();
const templates={cn:{kind:'expr',value:'country eq CN',pdu:'1'},cf:{kind:'expr',value:'asn eq AS13335',pdu:'2'},douyin:{kind:'expr',value:'domain glob push-rtmp-*.douyincdn.com AND proto eq tcp AND port in 1935,443',pdu:'2'}};
for(const b of el('presets').querySelectorAll('button'))b.onclick=()=>{fill(templates[b.dataset.preset]);el('presets').open=false;notice(el('error'),'');};
el('device-add').onclick=()=>{editing={kind:'device'};dialogMode('device');el('editor-title').textContent='手动添加设备';el('confirm').textContent='加入设备列表';el('mac').value='';el('target').value='2';el('editor').showModal();privacy.syncFields();if(privacy.hidden)el('editor-eye').focus();else el('mac').focus();};
for(const k of ['policy','device'])el(k+'-save').onclick=()=>commit(k);
el('policy-undo').onclick=()=>{restorePolicy(parse(saved));drawDevices();controls();};
el('device-undo').onclick=()=>{restoreDevices(parse(saved));drawDevices();controls();};
el('proto').onchange=el('apn').oninput=()=>{apnDirty=true;controls();};
el('apn-save').onclick=()=>perform('apn',el('proto').value+'\n'+el('apn').value+'\n',()=>{apnDirty=false;});
for(const key of ['dns','servers','fallback6','lan4']){
  el(key).addEventListener('input',()=>{advancedDirty.add(key==='servers'?'dns':key);controls();});
}
el('servers').onfocus=()=>{el('servers').type='text';};
el('servers').onblur=()=>{if(privacy.hidden)el('servers').type='password';};
for(const [id,key,read] of [
  ['dns-save','dns',()=>el('dns').value+'\n'+el('servers').value],
  ['fallback-save','fallback6',()=>el('fallback6').value],
  ['lan4-save','lan4',()=>el('lan4').checked?'1':'0']
])el(id).onclick=()=>perform(key,read()+'\n',()=>advancedDirty.delete(key));
el('probe').onclick=()=>perform('probe','',()=>{live.probing=true;});
initCards();drawRules();refresh();
setInterval(refresh,5000);document.addEventListener('visibilitychange',refresh);
})();
