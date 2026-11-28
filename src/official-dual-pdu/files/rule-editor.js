/* The form represents OR groups of AND conditions. Expressions with a different
 * grouping stay in the text editor, with their original bytes preserved. */
window.createNradioRuleEditor=function(el,node,button) {
  'use strict';
  const fields={
    domain:{label:'目的域名',ops:{suffix:'是此域名或其子域名',eq:'完全等于',ne:'不等于',contains:'包含',notcontains:'不包含',glob:'匹配通配符'},hint:'例如 my.ip.cn'},
    ip:{label:'目的 IP',ops:{in:'属于地址或网段',eq:'等于',ne:'不属于'},hint:'例如 203.0.113.0/24'},
    port:{label:'目的端口',ops:{in:'属于',eq:'等于',ne:'不属于'},hint:'例如 443 或 8000-8100'},
    proto:{label:'协议',ops:{eq:'是',ne:'不是'},choices:{tcp:'TCP',udp:'UDP',icmp:'ICMP'}},
    country:{label:'目的 IP 地区',ops:{eq:'是',ne:'不是'},choices:{CN:'中国大陆',HK:'中国香港',TW:'中国台湾',JP:'日本'}},
    asn:{label:'目的 ASN',ops:{eq:'是',ne:'不是'},choices:{AS13335:'Cloudflare · AS13335'}}
  };
  const blank=()=>({field:'domain',op:'suffix',value:''});
  let groups=[[blank()]],advanced=false;
  function exprOf(r){
    if(!r)return '';
    if(r.kind==='expr')return r.value;
    const key={cidr:'ip in ',domain:'domain suffix ',group:r.value.startsWith('AS')?'asn eq ':'country eq '};
    const parts=[key[r.kind]?key[r.kind]+r.value:'proto eq '+r.kind+' AND port eq '+r.value];
    if(r.filter){const [proto,ports]=r.filter.split(':');parts.push('proto eq '+proto,'port in '+ports);}
    return parts.join(' AND ');
  }
  function parse(s){
    const tokens=s.match(/[()]|[^\s()]+/g)||[];let i=0;
    if(tokens.length>96)throw Error();
    function eat(t){if(tokens[i]?.toLowerCase()===t){i++;return true;}return false;}
    function unary(){
      if(eat('not'))return {join:'not',a:unary()};
      if(eat('(')){const n=or();if(!eat(')'))throw Error();return n;}
      const field=tokens[i++]?.toLowerCase(),op=tokens[i++]?.toLowerCase(),value=tokens[i++];
      if(!fields[field]?.ops[op]||!value||/[()]/.test(value))throw Error();
      return {field,op,value};
    }
    function and(){let n=unary();while(eat('and'))n={join:'and',a:n,b:unary()};return n;}
    function or(){let n=and();while(eat('or'))n={join:'or',a:n,b:and()};return n;}
    const n=or();if(i!==tokens.length)throw Error();return n;
  }
  function split(n,join){return n.join===join?[...split(n.a,join),...split(n.b,join)]:[n];}
  function visual(s){
    if(!s.trim())return [[blank()]];
    try{
      return split(parse(s),'or').map(group=>split(group,'and').map(n=>{
        if(n.join)throw Error();
        if(fields[n.field].choices){
          let v=n.field==='proto'?n.value.toLowerCase():n.value.toUpperCase();
          if(n.field==='asn'&&v==='13335')v='AS13335';
          if(!Object.hasOwn(fields[n.field].choices,v))throw Error();
          return {...n,value:v};
        }
        return n;
      }));
    }catch(e){return null;}
  }
  function describe(n){
    if(n.field){
      const f=fields[n.field];const label=f.choices?.[n.value]||n.value;
      return f.label+' '+f.ops[n.op]+' '+label;
    }
    if(n.join==='not')return '排除（'+describe(n.a)+'）';
    const child=x=>x.join==='or'&&n.join==='and'?'（'+describe(x)+'）':describe(x);
    return child(n.a)+(n.join==='and'?' 且 ':' 或 ')+child(n.b);
  }
  function summary(r){const s=exprOf(r);try{return describe(parse(s));}catch(e){return s;}}
  function optionList(select,items,value){
    select.replaceChildren(...Object.entries(items).map(([v,t])=>new Option(t,v)));select.value=value;
  }
  function inputLabel(text,input){
    const label=node('label',null,'nr-condition-cell');label.append(node('span',text),input);return label;
  }
  function display(){
    el('builder').hidden=advanced;el('advanced').hidden=!advanced;
    el('mode').textContent=advanced?'使用条件编辑器':'编辑表达式';
    if(advanced)return;
    const body=el('conditions');body.replaceChildren();
    groups.forEach((group,g)=>{
      if(g)body.append(node('div','或者','nr-join'));
      const block=node('div',null,'nr-group');body.append(block);
      group.forEach((c,j)=>{
        if(j)block.append(node('div','并且','nr-and'));
        const row=node('div',null,'nr-condition'),field=node('select'),op=node('select'),f=fields[c.field];
        optionList(field,Object.fromEntries(Object.entries(fields).map(([k,v])=>[k,v.label])),c.field);
        optionList(op,f.ops,c.op);
        const input=node(f.choices?'select':'input');
        if(f.choices)optionList(input,f.choices,c.value);
        else {input.type='text';input.placeholder=c.field==='domain'&&c.op==='glob'?'例如 *.example.com':f.hint;input.value=c.value;input.maxLength=253;input.autocomplete='off';input.spellcheck=false;}
        input.oninput=input.onchange=()=>{c.value=input.value;el('error').textContent='';};
        field.onchange=()=>{
          const spec=fields[field.value];Object.assign(c,{field:field.value,op:Object.keys(spec.ops)[0],value:spec.choices?Object.keys(spec.choices)[0]:''});display();
          el('conditions').querySelectorAll('.nr-group')[g].querySelectorAll('.nr-condition')[j].querySelector('label:last-of-type :is(input,select)').focus();
        };
        op.onchange=()=>{c.op=op.value;if(c.field==='domain')input.placeholder=c.op==='glob'?'例如 *.example.com':fields.domain.hint;};
        row.append(inputLabel('字段',field),inputLabel('条件',op),inputLabel('值',input));
        if(groups.length>1||group.length>1){
          const remove=button('×',()=>{group.splice(j,1);if(!group.length)groups.splice(g,1);display();},'移除这个条件');
          remove.className='nr-remove';row.append(remove);
        }
        block.append(row);
      });
      const add=button('＋ 并且',()=>{group.push(blank());display();});add.className='nr-link';block.append(add);
    });
  }
  function fromRows(complete){
    return groups.map(group=>group.map(c=>{
      let v=c.value.trim();
      if(complete){
        if(!v)throw Error('请填写“'+fields[c.field].label+'”的值。');
        if(c.field==='domain'&&v.includes('://')){
          let u;try{u=new URL(v);}catch(e){throw Error('请填写有效的域名，例如 my.ip.cn。');}
          if(!['https:','http:'].includes(u.protocol)||u.pathname!=='/'||u.search||u.hash||u.port||u.username||u.password)throw Error('域名规则只匹配主机名，请去掉路径、端口和参数。');
          v=u.hostname;
        }
        if(c.field==='port')v=v.replace(/\s*([,-])\s*/g,'$1');
        if(/[\s()]/.test(v))throw Error('每个条件只填一个值。多个域名请点“或者”。');
      }
      return [c.field,c.op,v].join(' ').trimEnd();
    }).join(' AND ')).join(' OR ');
  }
  function set(r){
    const s=exprOf(r);groups=visual(s);advanced=groups===null;el('expr').value=s;el('error').textContent='';display();
  }
  el('add-or').onclick=()=>{groups.push([blank()]);display();};
  el('mode').onclick=()=>{
    el('error').textContent='';
    if(advanced){
      const rows=visual(el('expr').value);
      if(!rows){el('error').textContent='这条表达式含有嵌套条件或未完成的条件，可继续在表达式编辑器里修改。';return;}
      groups=rows;
    }else{el('expr').value=(groups.length===1&&groups[0].length===1&&!groups[0][0].value)?'':fromRows(false);}
    advanced=!advanced;display();
  };
  return {set,summary,exprOf,focus(){(advanced?el('expr'):el('conditions').querySelector('.nr-condition label:last-of-type :is(input,select)')).focus();},
    value(){const s=advanced?el('expr').value.trim().replace(/\s+/g,' '):fromRows(true);if(!s||s.length>1024)throw Error('请填写 1–1024 个字符的规则。');return s;}};
};
