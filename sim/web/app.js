const $ = id => document.getElementById(id);
const hex = n => n == null ? '····' : n.toString(16).padStart(4,'0').toUpperCase();
const icon = name => `<svg aria-hidden="true"><use href="/icons.svg#${name}"/></svg>`;
const bit = (v, i) => (v >>> i) & 1;
const stages = ['Выборка','Исполнение','Память','Сон','Стоп'];
const fmt = n => n.toLocaleString('ru');
let state, program, queue = Promise.resolve();
for (const el of document.querySelectorAll('i[data-icon]')) el.outerHTML = icon(el.dataset.icon);
for (const n of [1,10,100,1000,10000,50000]) $('speed').add(new Option(fmt(n)+' такт/с', n));
function setup() {
  $('size').textContent = program.length + ' слов';
  $('code').innerHTML = program.map(([word,asm],i) => {
    const [op,...rest] = asm.split(' ');
    return `<button class="line" title="Точка останова 0x${hex(i)}" data-addr="${i}"><span class="mark"></span><span>${hex(i)}</span><span>${hex(word)}</span><span><b>${op}</b> ${rest.join(' ')}</span></button>`;
  }).join('');
  $('cores').innerHTML = [0,1].map(i=>`<section id="c${i}">
    <button class="core" title="Выбрать ядро для шага и остановки">${icon('cpu')}Ядро ${i}<small></small></button>
    <div class="bank"></div><details><summary></summary><div class="cache"></div></details></section>`).join('');
  [0,1].forEach(i=>$('c'+i).querySelector('button').onclick=()=>cmd('core',i));
}
function showCore(c,i,current) {
  const el = $('c'+i), old = state?.cores[i];
  el.classList.toggle('chosen',i===current.core);
  el.querySelector('button').setAttribute('aria-pressed',i===current.core);
  el.querySelector('small').textContent = stages[c.stage] + (c.stage===2?' '+hex(c.address):'')+' · '+fmt(c.retired);
  const reg = (name,v,prev) => `<div title="${v??'Не определено'}" class="${old && prev!==v?'changed':''}">${name}<strong>${hex(v)}</strong></div>`;
  el.querySelector('.bank').innerHTML = reg('PC',c.pc,old?.pc)+reg('IR',c.ir,old?.ir)+
    c.bank.map((r,j)=>reg('R'+j,r.value,old?.bank[j].value)).join('');
  el.querySelector('summary').textContent = `Кэш · ${fmt(c.hits)} попад. / ${fmt(c.misses)} пром.`;
  el.querySelector('.cache').innerHTML = c.bank.map((r,j)=>`<span>${j}: ${bit(c.valid,j)?hex(r.tag*8+j)+' '+hex(r.word):'···· ····'}</span>`).join('');
}
function render(s,action) {
  const c=s.cores[s.core], pc=c.pc-Number([2,3,4].includes(c.stage));
  $('status').textContent=s.note || (s.halted?'Завершено':s.playing?'Выполнение':'Пауза');
  $('play').innerHTML=s.playing?icon('pause')+'Пауза':icon('play')+'Старт';
  $('play').disabled=$('cycle').disabled=s.halted;
  $('step').disabled=c.stage===4;
  $('cycles').textContent=fmt(s.cycles);
  $('time').textContent=(s.cycles/25).toFixed(2)+' мкс';
  $('speed').value=s.speed;
  s.cores.forEach((v,i)=>showCore(v,i,s));
  const row=$('code').children[pc];
  document.querySelectorAll('.active,.break').forEach(e=>e.classList.remove('active','break'));
  row?.classList.add('active');
  $('code').children[s.target]?.classList.add('break');
  if(row && (action!=='state'||s.playing||state?.playing)) {
    const y=row.offsetTop-$('code').scrollTop;
    if(y<0 || y+30>$('code').clientHeight || action==='follow') $('code').scrollTop=row.offsetTop-90;
  }
  $('breakpoint').textContent='Точка останова · '+(s.target<0?'нет':'0x'+hex(s.target))+' · Ядро '+s.core;
  if (document.activeElement!==$('base')) $('base').value=hex(s.base);
  $('prev').disabled=!s.base; $('next').disabled=s.base===2016;
  $('ram').innerHTML=s.ram.map((v,i)=>(i%8===0?'<b>'+hex(s.base+i)+'</b>':'')+
    '<span class="'+(v==null?'empty':'')+'" title="0x'+hex(s.base+i)+'">'+hex(v)+'</span>').join('');
  $('pins').innerHTML=Array.from({length:32},(_,i)=>{
    const used=bit(s.used,i), head=bit(s.heads,i), high=bit(s.pins,i);
    const role=!used?'Свободен':head?'CTRL':bit(s.dir,i)?'Выход':'Вход';
    return '<span title="P'+i+' · '+role+'" class="'+(high?'high ':'')+(head?'head':'')+'">'+i+'<b>'+(used?high:'·')+'</b></span>';
  }).join('');
  $('serial').textContent='P'+s.selected+' · '+(s.busy?'Передача':'Покой')+' · CLK '+s.sclk;
  $('bus').textContent='CTRL: P5, P9, P14   ·   D1: P14…P31   ·   ACK: P15';
  $('timer').innerHTML=['Период '+s.period,'Осталось '+s.left,'Tick 0: '+bit(s.tick,0),'Tick 1: '+bit(s.tick,1),'Замок: '+(s.locked?'ядро '+s.owner:'свободен')].map(t=>'<span>'+t+'</span>').join('');
  $('led').innerHTML=['Команда','Адрес','Шина','Загрузка'].map((name,i)=>'<span class="'+(bit(s.led,i)?'error':'')+'">'+name+'</span>').join('');
  state=s;
}

function cmd(action='state',value=0) {
  queue=queue.then(async()=>{
    const response=await fetch('/api',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify([action,value])});
    if(!response.ok) throw Error(response.statusText);
    const s=await response.json();
    if(!program || action==='reset') {
      program=await (await fetch('/program')).json();
      setup();
    }
    if (state?.frames!==s.frames || action==='reset') {
      const rgb = new Uint8Array(await (await fetch('/screen')).arrayBuffer());
      const ctx = $('screen').getContext('2d'), frame = ctx.createImageData(240,240);
      for (let i=0, j=0; i<rgb.length; i+=3,j+=4) {
        frame.data[j]=rgb[i]; frame.data[j+1]=rgb[i+1]; frame.data[j+2]=rgb[i+2]; frame.data[j+3]=255;
      }
      ctx.putImageData(frame,0,0);
    }
    render(s,action);
  }).catch(e=>{ console.error(e); $('status').textContent='Нет связи'; });
  return queue;
}
$('code').onclick=e=>{
  const row=e.target.closest('button');
  if(row) cmd('target',state.target===+row.dataset.addr?-1:+row.dataset.addr);
};
$('play').onclick=()=>cmd(state.playing?'pause':'run');
for(const key of ['reset','cycle','step']) $(key).onclick=()=>cmd(key);
$('follow').onclick=()=>render(state,'follow');
$('speed').onchange=e=>cmd('speed',+e.target.value);
$('prev').onclick=()=>cmd('base',Math.max(0,state.base-32));
$('next').onclick=()=>cmd('base',Math.min(2016,state.base+32));
$('base').onkeydown=e=>{if(e.key==='Enter') e.target.blur();};
$('base').onchange=e=>{
  const n=Number('0x'+e.target.value);
  if(Number.isInteger(n) && n<2048) cmd('base',n&~31);
  else e.target.value=hex(state.base);
};
async function refresh(){
  if(!state || state.playing) await cmd();
  setTimeout(refresh,70);
}
refresh();
