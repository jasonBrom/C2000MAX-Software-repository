(() => {
  'use strict';
  const script=document.currentScript, api=script.dataset.api, root=script.dataset.root.replace(/\/$/,'');
  let apps=[], last='', pending=false;
  function render() {
    for (const container of document.querySelectorAll('.app_all,.app_installed')) {
      container.querySelectorAll('[data-nr-apk]').forEach(card=>card.remove());
      for (const app of apps) {
        const div=(cls,text)=>{const e=document.createElement('div');e.className=cls;if(text)e.textContent=text;return e;};
        const card=div('app_box');card.dataset.nrApk=app.name;
        const icon=div('app_icon'), img=document.createElement('img');
        img.className='app_icon_img';img.alt='';
        img.src=app.logo ? app.logo+'?v='+encodeURIComponent(script.dataset.version) : '/luci-static/nradio/images/icon/app_default.png';
        icon.append(img);
        const info=div('app_info'), title=div('app_title');
        title.append(div('app_name',app.title||app.name),div('app_version',app.version));
        const description=div('app_des');
        const credit=app.author?'作者 '+app.author:app.publisher?'发布者 '+app.publisher:app.maintainer?'维护者 '+app.maintainer:'';
        if(credit) description.append(div('nr-app-credit',credit));
        description.append(document.createTextNode(app.description||app.name));
        info.append(title,description);
        const actions=div('app_action'), menu=document.createElement('ul');menu.className='action_list';
        function link(label,href) {
          const li=document.createElement('li'), a=document.createElement('a');
          a.className='action_list_li';a.textContent=label;a.href=href;
          li.append(a);menu.append(li);
          return a;
        }
        const manage=api+'?scope='+(app.inStore?'store':'installed')+'&q='+encodeURIComponent(app.name)+'&nr_nav=full';
        link('管理',manage).target='_top';
        if(app.route){
          link('打开',root+'/'+app.route+'?nr_nav=full').target='_top';
        }
        actions.append(menu);card.append(icon,info,actions);container.append(card);
      }
    }
  }
  async function refresh() {
    if(pending||document.hidden)return;
    pending=true;
    try {
      const r=await fetch(api+'/apps',{cache:'no-store'});if(!r.ok)return;
      const data=await r.json();if(data.error)return;
      const next=Array.isArray(data.installed)?data.installed:[];
      const snapshot=JSON.stringify(next);
      if(snapshot!==last){last=snapshot;apps=next;render();}
    } finally {pending=false;}
  }
  const original=window.show_app_data;
  if(typeof original==='function') window.show_app_data=function(data){const result=original.apply(this,arguments);render();return result;};
  // Imported LuCI apps may already have a native card or a pinned tab.
  const direct=route=>typeof route==='string' && /^\/?admin(?:\/[\w+-]+)+$/.test(route);
  const manager=route=>/^\/?nradioadv\/system\/nrpackages$/.test(route);
  const navigate=route=>window.top.location.assign(root+'/'+route.replace(/^\//,'')+'?nr_nav=full');
  const callback=window.callback, action=window.app_action;
  if(typeof callback==='function') window.callback=function(id,route){
    if(direct(route)||manager(route)) return navigate(route);
    return callback.apply(this,arguments);
  };
  if(typeof action==='function') window.app_action=function(name,op,id,route){
    if(op==='open' && direct(route)) return navigate(route);
    return action.apply(this,arguments);
  };
  const update=()=>refresh().catch(()=>{});
  const initial=JSON.parse(document.getElementById('nr-installed-apps').textContent);
  apps=Array.isArray(initial)?initial:[];last=JSON.stringify(apps);render();
  window.addEventListener('focus',update);document.addEventListener('visibilitychange',update);
  const timer=setInterval(update,12000);window.addEventListener('pagehide',()=>clearInterval(timer),{once:true});
})();
