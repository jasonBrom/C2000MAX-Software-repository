(() => {
  'use strict';
  const asset = '/luci-static/nrpackages/';
  function element(tag, text, cls) {
    const n=document.createElement(tag);
    if(text) n.textContent=text;
    if(cls) n.className=cls;
    return n;
  }
  function logo(p) {
    if(!p.logo) return [];
    const img=element('img',null,'nr-provider-logo nr:size-[22px] nr:shrink-0 nr:object-contain nr:bg-white nr:rounded-[4px] nr:p-[2px]');
    img.src=asset+p.logo; img.alt=''; img.width=24; img.height=24;
    return [img];
  }
  const size=n=>n<1024?n+' B':n<1048576?(n/1024).toFixed(1)+' KiB':(n/1048576).toFixed(1)+' MiB';
  function progress(host,job) {
    host.hidden=!job?.id;
    if(host.hidden) return;
    let bar=host.querySelector('progress'), detail=host.querySelector('span');
    if(!bar) {
      bar=element('progress',null,'nr:progress nr:progress-primary nr:w-full nr:h-[5px]! nr:motion-reduce:animate-none'); bar.max=100;
      detail=element('span'); host.append(detail,bar);
    }
    const p=job.progress || {};
    let pct=Number.isFinite(p.percent)?p.percent:null;
    let label=p.stage || '准备任务';
    if(Number.isFinite(p.bytes)) {
      label+=' · '+size(p.bytes);
      if(p.total>0) {label+=' / '+size(p.total); pct=Math.floor(100*p.bytes/p.total);}
    }
    if(!job.active && job.code===0) {label='已完成'; pct=100;}
    else if(!job.active) label='失败 · '+label;
    if(pct!==null) {
      bar.value=Math.max(0,Math.min(100,pct)); label+=' · '+bar.value+'%';
    } else if(job.active) bar.removeAttribute('value');
    else bar.value=0;
    bar.setAttribute('aria-label',label); detail.textContent=label;
  }
  function controls(root) {
    // An embedded LuCI page follows the nearest painted vendor surface.
    for(let surface=root.parentElement; surface; surface=surface.parentElement) {
      const rgb=getComputedStyle(surface).backgroundColor.match(/[\d.]+/g);
      if(!rgb || Number(rgb[3])===0) continue;
      root.dataset.theme=.21*rgb[0]+.72*rgb[1]+.07*rgb[2]<120?'nr-dark':'nr-light';
      break;
    }
    let data, locked=false, saving=false, pendingCore=null, providerRequest=0;
    const latency=new Map(), probes=new Map();
    let noticeTimer;
    function taskNotice(host,job,logLink) {
      clearTimeout(noticeTimer);
      host.hidden=!job;
      if(logLink) logLink.hidden=true;
      if(!job || job.active || job.code!==0 || job.indexPending) return;
      const remaining=5000-(job.completedAgo || 0)*1000;
      function dismiss() {
        host.hidden=true;
        if(logLink) logLink.hidden=false;
      }
      if(remaining>0) noticeTimer=setTimeout(dismiss,remaining);
      else dismiss();
    }
    async function request(method,values={},post=false) {
      const url=new URL(root.dataset.url+'/'+method,location.href);
      const params=new URLSearchParams(values), opts={cache:'no-store'};
      if(post) {params.set('token',root.dataset.token);opts.method='POST';opts.body=params;}
      else url.search=params;
      let resp=await fetch(url,opts);
      // LuCI may be rebuilding its controller cache while a package is removed.
      if(!post) {
        for(const delay of [500,1500]) {
          if(![500,502,503,504].includes(resp.status)) break;
          await new Promise(resolve=>setTimeout(resolve,delay));
          resp=await fetch(url,opts);
        }
      }
      if(!resp.ok) throw Error('HTTP '+resp.status);
      const result=await resp.json();
      if(result.error) throw Error(result.error);
      return result;
    }
    function sync() {
      root.querySelectorAll('.nr-core-toggle').forEach(n=>{
        n.setAttribute('aria-checked',String(pendingCore ?? !!data?.coreEnabled));
        n.disabled=locked || saving || !data?.coreInstalled;
      });
      root.querySelectorAll('.nr-core-update').forEach(n=>{n.disabled=locked || saving || !data?.coreInstalled || !data.coreEnabled;});
      root.querySelectorAll('[data-nr-provider]').forEach(n=>{
        n.disabled=locked || saving;
        n.setAttribute('aria-pressed',String(n.dataset.nrProvider===data?.selected));
      });
    }
    async function measure(p) {
      if(probes.has(p.id)) return probes.get(p.id);
      const cached=latency.get(p.id);
      if(cached && Date.now()-cached.time<60000) return cached.text;
      const task=request('cdn_probe',{provider:p.id},true)
        .then(r=>r.ok && Number.isFinite(r.ms)?r.ms+' ms':'不可达',()=>'检测失败')
        .then(text=>{latency.set(p.id,{text,time:Date.now()});probes.delete(p.id);return text;});
      probes.set(p.id,task);return task;
    }
    function providerLine(p,selectable=false) {
      const name=element('strong',p.name), domain=element('small',p.domain);
      if(selectable) {
        const check=element('span','✓','nr:hidden nr:group-aria-pressed:inline nr:ms-[6px] nr:text-primary');
        check.setAttribute('aria-hidden','true');name.append(check);
      }
      const info=element('span',null,'nr-provider-host nr:grid nr:min-w-0 nr:leading-normal nr:[&>strong]:text-[13px] nr:[&>small]:text-[12px] nr:[&>small]:font-normal nr:[&>small]:text-base-content/75'); info.append(name,domain);
      const delay=element('span','检测中…','nr-delay nr:ml-auto nr:whitespace-nowrap nr:text-[12px] nr:font-normal nr:tabular-nums nr:text-base-content/75');
      delay.title='路由器 HTTPS 首字节延迟';measure(p).then(text=>{delay.textContent=text;});
      return [...logo(p),info,delay];
    }
    function chip() {
      const btn=root.querySelector('#pk-cdn');
      if(!btn || btn.hidden || !data) return;
      const p=data.providers.find(p=>p.id===data.selected);
      if(p) {
        btn.replaceChildren(...providerLine(p));
        btn.setAttribute('aria-label','选择下载提供商，当前为 '+p.name);
      }
    }
    function settings(value) {data=value;sync();chip();}
    async function refresh() {settings(await request('cdn'));}
    async function save(setting,value) {
      if(setting==='clash') pendingCore=value==='on';
      saving=true;sync();
      try {data=await request('cdn_setting',{setting,value},true);chip();}
      finally {pendingCore=null;saving=false;sync();}
    }
    function store(show) {
      const btn=root.querySelector('#pk-cdn'), dialog=root.querySelector('#pk-providers');
      btn.hidden=!show;
      if(!show) return;
      btn.onclick=async()=>{
        const err=dialog.querySelector('[role=alert]');
        const list=dialog.querySelector('.nr-options'), requestId=++providerRequest;
        const loading=element('p','正在读取下载线路…','nr:text-[13px] nr:text-base-content/75');
        loading.setAttribute('role','status');
        list.replaceChildren(loading);err.textContent='';
        if(!dialog.open) dialog.showModal();
        try {
          const current=await request('cdn');
          if(!dialog.open || requestId!==providerRequest) return;
          settings(current);
          const options=current.providers.map(p=>{
            const option=element('button',null,'nr-provider-option nr:group nr:btn nr:btn-sm nr:aria-pressed:outline-2 nr:aria-pressed:outline-primary');option.type='button';option.dataset.nrProvider=p.id;
            option.append(...providerLine(p,true));
            option.onclick=async()=>{
              try {
                await save('provider',p.id);
                if(requestId===providerRequest && dialog.open) dialog.close();
              } catch(e) {if(requestId===providerRequest && dialog.open) err.textContent=e.message;}
            };
            return option;
          });
          list.replaceChildren(...options);sync();
        } catch(e) {
          if(dialog.open && requestId===providerRequest) {list.replaceChildren();err.textContent=e.message;}
        }
      };
      chip();
    }
    function core(host,start) {
      const group=element('div',null,'nr-core-actions nr:flex nr:items-center nr:flex-wrap nr:gap-x-[16px] nr:gap-y-[5px] nr:max-md:gap-x-[8px]');
      const run=element('button','一键下载 / 更新内核','nr-core-update pk-btn nr:btn nr:btn-sm nr:max-md:px-[8px]!');run.type='button';
      const toggle=element('button',null,'nr-core-toggle nr:group nr:inline-flex nr:items-center nr:gap-[5px] nr:min-h-[36px] nr:border-0 nr:p-0 nr:bg-transparent nr:text-base-content nr:text-[13px] nr:cursor-pointer nr:disabled:opacity-50');toggle.type='button';toggle.setAttribute('role','switch');
      const track=element('span',null,"nr-switch-track nr:relative nr:inline-block nr:shrink-0 nr:w-[38px] nr:h-[22px] nr:rounded-full nr:bg-base-content/60 nr:group-aria-checked:bg-primary nr:after:content-[''] nr:after:absolute nr:after:size-[16px] nr:after:top-[3px] nr:after:left-[3px] nr:after:rounded-full nr:after:bg-base-100 nr:group-aria-checked:after:translate-x-[16px]");track.setAttribute('aria-hidden','true');
      toggle.append(...logo({logo:'edgeone.png'}),'EdgeOne 下载加速',track);
      const error=element('span',null,'nr-core-error nr:text-error nr:wrap-anywhere');error.setAttribute('role','alert');
      toggle.onclick=async()=>{const on=toggle.getAttribute('aria-checked')!=='true';error.textContent='';try {await save('clash',on?'on':'off');}catch(e){error.textContent=e.message;}};
      run.onclick=()=>{if(!run.disabled) start();};
      group.append(run,toggle);host.append(group,error);sync();
    }
    return {request,refresh,settings,store,core,progress,taskNotice,busy(value){locked=value;sync();}};
  }
  window.NrDownloads=controls;
  const root=document.getElementById('nr-clash-tools');
  if(!root) return;
  const client=controls(root), status=root.querySelector('.nr-progress'), log=root.querySelector('pre');
  let timer;
  function error(e){log.hidden=false;log.textContent=e.message;}
  async function poll() {
    clearTimeout(timer);
    try {
      const j=await client.request('job');
      const coreJob=j.op==='core-update'?j:null;
      client.busy(j.active);client.progress(status,coreJob);client.taskNotice(status,coreJob);
      log.hidden=j.op!=='core-update' || j.active || j.code===0;
      if(!log.hidden) log.textContent=j.log;
      if(j.active) timer=setTimeout(poll,1000);
    } catch(e){error(e);timer=setTimeout(poll,2500);}
  }
  client.busy(true);
  client.core(root.querySelector('.nr-core-host'),async()=>{
    client.busy(true);
    try {await client.request('apply',{op:'core-update'},true);await poll();}
    catch(e){error(e);client.busy(false);}
  });
  client.refresh().then(poll).catch(error);
})();
