(() => {
  'use strict';
  const root = document.getElementById('nrpackages');
  const el = id => document.getElementById('pk-' + id);
  const labels = {add: '安装', del: '卸载', upgrade: '更新', 'store-add':'安装', 'store-upgrade':'更新', 'store-del':'卸载', 'store-sync':'检查更新', 'core-update':'OpenClash 内核更新'};
  const profiles = {official:'原厂软件源', '39':'imm软件源', custom:'自定义软件源'};
  let page = 1, pages = 1, serial = 0, preview = null, pending = false, active = false, lastJob = '', timer;
  let settings, scope = 'repositories', ticket, riskTimer, readUntil;
  let submitted, failureTrigger;
  const node = (tag, text, cls) => {
    const n = document.createElement(tag);
    if (text != null) n.textContent = text;
    if (cls) n.className = cls;
    return n;
  };
  const size = bytes => bytes >= 1073741824 ? (bytes / 1073741824).toFixed(1)+' GiB' : bytes >= 1048576 ? (bytes / 1048576).toFixed(1)+' MiB' : Math.ceil(bytes / 1024)+' KiB';
  const downloads=window.NrDownloads(root);
  const readNames={job:'任务状态',apps:'商店应用列表',list:'软件包列表',sources:'软件源信息'};
  async function api(method,values,post) {
    const notice=el('notice');
    try {
      const data=await downloads.request(method,values,post);
      if(!post && notice.dataset.failedRead===method) {
        notice.replaceChildren();delete notice.dataset.failedRead;
      }
      return data;
    } catch(e) {
      if(!post && readNames[method]) e.failedRead=method;
      throw e;
    }
  }
  function buttons() {
    downloads.busy(pending || active);
    const locked = pending || active || !settings?.mode;
    el('update').disabled = locked;
    el('manage').disabled = pending || active || !settings;
    root.querySelectorAll('.pk-buttons button').forEach(b => { b.disabled = locked; });
  }
  function error(e) {
    const notice=el('notice');
    delete notice.dataset.failedRead;
    notice.textContent=String(e.message || e);
    if(e.failedRead) {
      notice.dataset.failedRead=e.failedRead;
      notice.textContent='读取'+readNames[e.failedRead]+'失败（'+notice.textContent+'）。 ';
      const retry=node('button','重新读取','pk-link nr:btn nr:btn-link nr:btn-sm');retry.type='button';
      retry.onclick=()=>location.reload();notice.append(retry);
    }
  }
  function showPackageFailure(title, pkg, output, trigger) {
    const log = String(output || '').trim();
    const reasons = [];
    const conflict = log.match(/^\s+([^\s:]+):\n\s+conflicts:\s+([^\s\[]+)/m);
    if (conflict) {
      const names = conflict.slice(1).map(name => name.replace(/-\d[^-]*(?:-r\d+)?$/, ''));
      reasons.push(names.join(' 和 ') + ' 不能同时安装。');
    } else if (/^\s*conflicts:/m.test(log)) reasons.push('依赖的软件包之间存在冲突。');
    const missing = [...new Set(Array.from(log.matchAll(/^\s*([^\s]+) \(no such package\):/gm), m => m[1]))];
    if (missing.length) {
      const count = missing.length > 3 ? ' 等 '+missing.length+' 个包' : '';
      reasons.push('当前软件源缺少 '+missing.slice(0,3).join('、')+count+'。');
    }
    if (!reasons.length) {
      if (/unable to select packages/i.test(log)) reasons.push('当前软件源和已安装的软件包无法满足依赖要求。');
      else if (log && !log.includes('\n') && log.length <= 140) reasons.push(log);
      else reasons.push('请展开错误详情查看 APK 返回的原因。');
    }
    el('failure-title').textContent = title;
    el('failure-pkg').textContent = pkg || '';
    el('failure-summary').textContent = reasons.join(' ');
    el('failure-details').open = false;
    el('failure-details').hidden = !log || log === reasons.join(' ');
    el('failure-log').textContent = log;
    failureTrigger = trigger;
    if (!el('failure').open) el('failure').showModal();
  }
  function action(parent, op, name, label=labels[op]) {
    const remove = op === 'del' || op === 'store-del';
    const b = node('button', label, remove ? 'pk-btn nr:btn nr:btn-sm nr:btn-ghost nr:text-base-content/75 nr:hover:text-error' : 'pk-btn nr:btn nr:btn-sm nr:btn-primary');
    b.type = 'button';
    b.onclick = async () => {
      pending = true; buttons(); el('notice').textContent = '';
      try {
        const p = await api('preview', {op, pkg:name}, true);
        preview = {op, pkg:name, digest:p.digest};
        el('action').textContent = label;
        el('action-package').textContent = name;
        el('run').textContent = remove ? '确认卸载' : '确认执行';
        el('run').classList.toggle('nr:btn-error', remove);
        el('run').classList.toggle('nr:btn-primary', !remove);
        el('plan').textContent = p.plan; el('confirm').showModal();
      } catch (e) { showPackageFailure(labels[op]+'预览失败',name,e.message,b); }
      finally { pending = false; buttons(); }
    };
    parent.append(b);
  }
  function appendCredits(parent, app) {
    const parts=[];
    if(app.author) parts.push('作者 '+app.author);
    if(app.publisher && app.publisher!==app.author) parts.push('发布者 '+app.publisher);
    if(app.maintainer && ![app.author,app.publisher].includes(app.maintainer)) parts.push('维护者 '+app.maintainer);
    const line=node('div',parts.join(' · '),'pk-meta nr:text-[12px] nr:text-base-content/75 nr:[&_a]:text-primary nr:[&_a]:underline');
    if(app.homepage) {
      let url;
      try { url=new URL(app.homepage); } catch {}
      if(url && ['https:','http:'].includes(url.protocol) && !url.username && !url.password) {
        const link=node('a','项目主页');
        link.href=url.href;link.target='_blank';link.rel='noopener noreferrer';
        if(parts.length) line.append(' · ');
        line.append(link);
      }
    }
    if(app.migrationSource) {
      const badge=node('span','兼容迁移','nr:badge nr:badge-sm nr:badge-outline nr:text-[12px] nr:h-auto nr:px-[6px] nr:leading-normal nr:mr-[6px] nr:align-middle');
      badge.title='迁移来源：'+app.migrationSource;
      line.prepend(badge);
    }
    if(line.textContent) parent.append(line);
  }
  function renderStore(apps, revision, manager) {
    const frag=document.createDocumentFragment();
    const status=el('store-status');
    const updates=apps.filter(a=>a.upgradable && a.status!=='maintenance').length;
    const selfUpdate=manager?.upgradable && manager.status==='active';
    const summary=['管理器 '+(manager?.current || '版本未知')];
    if(!revision || !manager?.version) summary.push('请检查更新');
    else {
      if(manager.current===manager.version) summary.push('已是最新');
      else if(selfUpdate) summary.push('可更新至 '+manager.version);
      else if(manager.current) summary.push('仓库版本 '+manager.version);
      if(updates) summary.push(updates+' 个插件可更新');
    }
    status.textContent=summary.join(' · ');
    const managerAction=el('manager-action');
    managerAction.replaceChildren();
    if(selfUpdate) action(managerAction,'store-upgrade',manager.pkg,'更新管理器');
    const query=el('query').value.trim().toLowerCase();
    const matches=apps.filter(a=>[a.title,a.pkg,a.author,a.publisher].some(value=>value && value.toLowerCase().includes(query)));
    for(const app of matches) {
      const card=node('article',null,'pk-row pk-app nr:grid nr:grid-cols-[46px_minmax(0,1fr)_auto] nr:items-center nr:gap-x-[16px] nr:gap-y-[12px] nr:py-[21px] nr:border-0 nr:border-b nr:border-solid nr:border-base-300 nr:max-md:grid-cols-[38px_minmax(0,1fr)] nr:max-md:gap-[10px] nr:max-md:py-[16px] nr:[&>img]:self-start nr:[&>img]:size-[46px] nr:[&>img]:rounded-[9px] nr:[&>img]:object-contain nr:max-md:[&>img]:size-[38px] nr:max-md:[&>.pk-buttons]:col-start-2'), main=node('div',null,'pk-main nr:min-w-0 nr:wrap-anywhere nr:[&>strong]:font-mono nr:[&>strong]:text-[14px] nr:[&>h2]:border-0! nr:[&>h2]:m-0 nr:[&>h2]:p-0 nr:[&>h2]:text-[18px] nr:[&>h2]:font-semibold nr:[&>h2]:text-base-content');
      const icon=node('img');icon.src=(app.logo || '/luci-static/nradio/images/icon/nrpackages.png')+'?v='+encodeURIComponent(root.dataset.version);icon.alt='';icon.width=48;icon.height=48;card.append(icon);
      const version=!app.current?'版本 '+app.version:app.current===app.version?'已安装 '+app.current+(revision?' · 已是最新':''):
        '已安装 '+app.current+(app.upgradable?' → '+app.version:' · 仓库 '+app.version);
      main.append(node('h2',app.title),node('p',app.description,'pk-desc nr:mt-[4px] nr:text-[14px] nr:text-base-content'),node('div',version+(app.bundled && !app.current?' · 可离线安装':''),'pk-meta nr:text-[12px] nr:text-base-content/75 nr:[&_a]:text-primary nr:[&_a]:underline'));
      appendCredits(main,app);
      const available=app.status!=='maintenance';
      if(!available) main.append(node('p','维护中 · '+app.maintenanceReason,'pk-meta nr:text-[12px] nr:text-base-content/75 nr:[&_a]:text-primary nr:[&_a]:underline'));
      const controls=node('div',null,'pk-buttons nr:flex nr:flex-wrap nr:items-center nr:gap-[6px] nr:justify-end nr:max-md:justify-start');
      if(app.current){
        const open=node('a','打开',available && app.upgradable ? 'pk-btn nr:btn nr:btn-sm' : 'pk-btn nr:btn nr:btn-sm nr:btn-primary');open.href=root.dataset.root.replace(/\/$/,'')+'/'+app.route+'?nr_nav=full';open.target='_top';controls.append(open);
        if(available && app.upgradable) action(controls,'store-upgrade',app.pkg,'更新至 '+app.version);
        if(app.managed){
          const manage=node('a','前往原厂应用中心卸载','pk-btn nr:btn nr:btn-sm nr:btn-ghost nr:text-base-content/75 nr:hover:text-error');manage.href=root.dataset.root.replace(/\/$/,'')+'/nradioadv/system/appcenter';manage.target='_top';controls.append(manage);
        } else action(controls,'store-del',app.pkg);
      }else if(available) action(controls,'store-add',app.pkg);
      card.append(main,controls);
      if(app.pkg==='luci-app-openclash' && app.current) {
        const host=node('div',null,'nr-app-core nr:col-[2/-1] nr:max-md:col-[1/-1]');
        downloads.core(host,()=>start({op:'core-update'}));card.append(host);
      }
      frag.append(card);
    }
    if(!matches.length) frag.append(node('p',query?'没有匹配的应用。':'当前清单暂无应用。','pk-empty nr:py-[24px] nr:text-base-content/75'));
    el('result').replaceChildren(frag);
    el('count').textContent=matches.length+' 个应用';
    buttons();
  }
  async function list() {
    const seq = ++serial;
    try {
      downloads.store(scope==='store');
      el('store-status').hidden=scope!=='store';
      if(scope!=='store') el('manager-action').replaceChildren();
      el('copyright').hidden=scope!=='store';
      el('update').textContent=scope==='store'?'检查更新':'刷新索引';
      el('query').placeholder=scope==='store'?'搜索名称、包名或作者':'输入软件包名称';
      el('query').setAttribute('aria-label',el('query').placeholder);
      el('prev').parentElement.hidden=scope==='store';
      if(scope==='store'){
        const data=await api('apps',{downloads:1});
        if(seq===serial) {
          downloads.settings(data.downloads);
          renderStore(Array.isArray(data.catalog)?data.catalog:[],data.revision,data.manager);
        }
        return;
      }
      if (!settings?.mode) {
        el('result').replaceChildren(node('p','选择默认软件源后即可查看软件包。','pk-empty nr:py-[24px] nr:text-base-content/75'));
        el('count').textContent=''; el('prev').disabled=el('next').disabled=true;
        return;
      }
      const d = await api('list', {q:el('query').value.trim(), scope, page});
      if (seq !== serial) return;
      page=d.page; pages=d.pages;
      const frag = document.createDocumentFragment();
      for (const p of Array.isArray(d.items) ? d.items : []) {
        const row = node('div', null, 'pk-row nr:grid nr:grid-cols-[minmax(0,1fr)_auto] nr:items-center nr:gap-x-[16px] nr:gap-y-[8px] nr:py-[16px] nr:border-0 nr:border-b nr:border-solid nr:border-base-300 nr:max-md:grid-cols-1'), main=node('div',null,'pk-main nr:min-w-0 nr:wrap-anywhere nr:[&>strong]:font-mono nr:[&>strong]:text-[14px] nr:[&>h2]:border-0! nr:[&>h2]:m-0 nr:[&>h2]:p-0 nr:[&>h2]:text-[18px] nr:[&>h2]:font-semibold nr:[&>h2]:text-base-content'), controls=node('div',null,'pk-buttons nr:flex nr:flex-wrap nr:items-center nr:gap-[6px] nr:justify-end nr:max-md:justify-start');
        main.append(node('strong',p.name));
        const meta=[];
        if (p.current) meta.push('已安装 '+p.current);
        if (p.candidate) meta.push('软件源 '+p.candidate);
        if (p.size != null) meta.push(size(p.size));
        if (p.kernel && settings.kernelPackage && p.kernel!==settings.kernelPackage)
          meta.push('模块 ABI 与本机不匹配（需要 '+p.kernel+'）');
        else if (p.kernel && p.kernel===settings.kernelPackage) meta.push('匹配本机内核 ABI');
        main.append(node('div',meta.join(' · '),'pk-meta nr:text-[12px] nr:text-base-content/75 nr:[&_a]:text-primary nr:[&_a]:underline'),node('div',p.description || '','pk-desc nr:mt-[4px] nr:text-[14px] nr:text-base-content'));
        if(p.name.startsWith('luci-app-')) appendCredits(main,p);
        if (p.managed) controls.append(node('span','应用中心管理','pk-meta nr:text-[12px] nr:text-base-content/75 nr:[&_a]:text-primary nr:[&_a]:underline'));
        else {
          if (!p.current && p.candidate) action(controls,'add',p.name);
          if (p.current && p.candidate && p.current !== p.candidate) action(controls,'upgrade',p.name);
          if (p.current) action(controls,'del',p.name);
        }
        row.append(main,controls); frag.append(row);
      }
      if (!d.total) frag.append(node('p','没有匹配的软件包。可刷新索引或更改搜索条件。','pk-empty nr:py-[24px] nr:text-base-content/75'));
      el('result').replaceChildren(frag); el('count').textContent = d.total+' 个软件包 · 第 '+page+' / '+pages+' 页';
      el('prev').disabled = page <= 1; el('next').disabled = page >= pages; buttons();
    } catch(e) { if (seq === serial) error(e); }
  }
  async function sources() {
    settings=await api('sources');
    el('storage').textContent = [profiles[settings.mode] || '尚未选源',settings.arch,settings.free!=null?'可用 '+size(settings.free):''].filter(Boolean).join(' · ');
    buttons();
  }
  const array = v => Array.isArray(v) ? v : [];
  const selected = () => root.querySelector('input[name="pk-source"]:checked').value;
  function showChoice() {
    const mode=selected();
    el('editor').hidden=mode!=='custom'; el('addresses').hidden=mode==='custom';
    const feeds=mode==='39'?settings.feeds39:settings.official;
    el('feeds').replaceChildren(...array(feeds).map(url=>node('li',url)));
  }
  function openSources(message='') {
    el('source-title').textContent=settings.mode?'管理软件源':'选择默认软件源';
    el('source-error').textContent=message; el('source-cancel').hidden=!settings.mode;
    el('source-log').hidden=!message || el('task').dataset.state!=='error';
    root.querySelector('input[value="'+(settings.mode || 'official')+'"]').checked=true;
    el('urls').value=array(settings.custom).join('\n'); el('addresses').open=false;
    showChoice(); if(!el('source').open) el('source').showModal();
  }
  function countdown() {
    const left=Math.max(0,Math.ceil((readUntil-performance.now())/1000));
    el('accept').disabled=el('risk-back').disabled=left>0;
    el('accept').textContent=left?'请阅读 '+left+' 秒':'已了解，启用此源';
    if (!left) clearInterval(riskTimer);
  }
  async function choose() {
    el('choose').disabled=true; el('source-error').textContent='';
    try {
      const mode=selected();
      const d=await api('propose',{mode,urls:mode==='custom'?el('urls').value:''},true);
      ticket=d.ticket; el('source').close();
      el('risk-source').textContent=profiles[mode]+' · 本机内核 '+settings.kernel;
      el('risk').showModal(); readUntil=performance.now()+7000;
      countdown(); riskTimer=setInterval(countdown,100);
    } catch(e){el('source-error').textContent=String(e.message || e);}
    finally{el('choose').disabled=false;}
  }
  function backToChoice() {
    clearInterval(riskTimer); el('risk').close(); el('source').showModal();
  }
  async function poll() {
    clearTimeout(timer);
    try {
      const d=await api('job'), was=active;
      active=!!d.active;
      if (d.id) {
        const title=labels[d.op] || {configure:'软件源切换',update:'索引刷新'}[d.op] || '任务';
        downloads.progress(el('progress'),active?d:null);
        const show=!!settings?.mode || active || was || d.op==='core-update';
        downloads.taskNotice(el('task'),show?d:null,el('last-log'));
        el('log').textContent=d.log || '暂无输出';
        el('task').dataset.state=active?'active':d.code===0?'done':'error';
        el('task-title').textContent=!active&&d.code===0&&d.indexPending?'软件源已保存，在线索引待刷新':title+(active?'中…':d.code===0?'完成':'失败');
        if (!active && was && d.code===0 && d.op==='store-upgrade' && d.pkg==='luci-app-nradio-apk-manager') {
          location.reload();return;
        }
        if (!active && submitted?.id === d.id) {
          if (d.code !== 0) showPackageFailure(title+'失败',submitted.pkg,d.log);
          submitted=null;
        }
        if (!active && (was || d.id !== lastJob)) {
          await sources(); await list();
          if (d.op!=='core-update' && was && !settings.mode && !el('source').open) openSources('未能启用此源，请检查地址、网络和签名。详细错误可在任务日志中查看。');
        }
        lastJob=d.id;
      }
      buttons(); if (active) timer=setTimeout(poll,1000);
    } catch(e) { error(e); if(active) timer=setTimeout(poll,2500); }
  }
  async function start(values, endpoint='apply') {
    pending=true; buttons(); el('notice').textContent='';
    try {
      const job=await api(endpoint,values,true);
      submitted=labels[values.op]?{id:job.id,pkg:values.pkg}:null;
      active=true; await poll();
    } catch(e){
      if(labels[values.op]) showPackageFailure(labels[values.op]+'失败',values.pkg,e.message);
      else if(endpoint==='activate' && !settings.mode) openSources(e.message);
      else error(e);
    } finally { pending=false; buttons(); }
  }
  el('search').onsubmit=e=>{e.preventDefault();page=1;el('notice').textContent='';list();};
  function markScope() {
    for(const tab of el('scope').children) {
      const current = tab.dataset.scope === scope;
      tab.setAttribute('aria-selected', String(current));
      tab.tabIndex = current ? 0 : -1;
    }
    el('library').setAttribute('aria-labelledby','pk-tab-'+scope);
  }
  el('scope').onkeydown=e=>{
    const tabs=Array.from(el('scope').children), index=tabs.indexOf(e.target);
    const next={ArrowRight:(index+1)%tabs.length, ArrowLeft:(index+tabs.length-1)%tabs.length, Home:0, End:tabs.length-1}[e.key];
    if(index<0 || next===undefined) return;
    e.preventDefault();tabs[next].focus();tabs[next].click();
  };
  el('scope').onclick=e=>{
    const b=e.target.closest('[data-scope]'); if(!b || b.dataset.scope===scope) return;
    scope=b.dataset.scope; page=1; el('query').value=''; el('notice').textContent='';
    const u=new URL(location.href);u.searchParams.set('scope',scope);history.replaceState(null,'',u);
    markScope();
    list();
  };
  el('prev').onclick=()=>{if(page>1){page--;list();}};
  el('next').onclick=()=>{if(page<pages){page++;list();}};
  el('cancel').onclick=()=>el('confirm').close();
  el('confirm').onclose=()=>{preview=null;};
  el('run').onclick=()=>{const p=preview;el('confirm').close();if(p)start(p);};
  el('update').onclick=()=>start({op:scope==='store'?'store-sync':'update'});
  el('manage').onclick=()=>openSources();
  el('choices').onchange=showChoice; el('choose').onclick=choose;
  el('source-cancel').onclick=()=>el('source').close();
  el('source').oncancel=e=>{if(!settings.mode)e.preventDefault();};
  el('risk').oncancel=e=>{e.preventDefault();if(performance.now()>=readUntil)backToChoice();};
  el('risk-back').onclick=backToChoice;
  el('accept').onclick=()=>{if(performance.now()<readUntil)return;clearInterval(riskTimer);el('risk').close();start({ticket},'activate');};
  el('details').onclick=el('last-log').onclick=()=>el('history').showModal(); el('close-log').onclick=()=>el('history').close();
  el('source-log').onclick=()=>el('history').showModal();
  el('failure-close').onclick=()=>el('failure').close();
  el('failure').onclose=()=>{if(failureTrigger?.isConnected) failureTrigger.focus(); failureTrigger=null;};
  const params=new URLSearchParams(location.search);
  if(params.get('scope')==='installed'||params.get('scope')==='store')scope=params.get('scope');
  if(params.get('q'))el('query').value=params.get('q').slice(0,128);
  markScope();
  (async()=>{buttons(); await sources(); await poll(); if(active || !lastJob) await list();
    if(!settings.mode && !active && !el('source').open) openSources();
  })().catch(error);
})();
