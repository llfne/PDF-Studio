const el = id => document.getElementById(id);
const tabs = [...document.querySelectorAll('.swatches button')];
const palette = ['#ffffff', '#fffaf0', '#dfbb86', '#e5c6a8', '#e2e8d9', '#e4f2fb'];
let style = 2;

function draw() {
  const margin = +el('margin').value;
  const gap = +el('gap').value;
  const material = el('stock').selectedIndex;
  const pad = document.querySelector('.pad');
  el('width').value = margin + ' mm';
  el('pitch').value = gap + ' mm';
  el('size').value = (210 + margin) + ' × 297 mm';
  document.querySelector('.sheet').style.setProperty('--margin', margin);
  pad.querySelector('.sketch').style.display = el('notes').checked && margin >= 40 ? 'block' : 'none';
  pad.style.background = el('base').value;
  // Draw the rulings in CSS pixels so fine lines stay legible after rotation.
  const ink = el('ink').value;
  const lines = [
    'none',
    'radial-gradient(circle,' + ink + 'd0 .8px,transparent 1px)',
    'linear-gradient(' + ink + '66 .75px,transparent .75px),linear-gradient(90deg,' + ink + '66 .75px,transparent .75px)',
    'linear-gradient(' + ink + '90 .8px,transparent .8px)',
    'url("data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><path stroke="' + ink + '" stroke-width=".85" d="M5 3v4M3 5h4"/></svg>') + '")'
  ];
  pad.style.backgroundImage = lines[style];
  pad.style.backgroundSize = gap * .252 + 'cqw ' + gap * .252 + 'cqw';
  const grid = el('grain'), w = grid.width = margin * 3, h = grid.height = 297 * 3;
  if (!w || !material) return;
  const c = grid.getContext('2d');
  let seed = 416;
  const random = () => (seed = seed * 16807 % 2147483647) / 2147483647;
  c.fillStyle = '#352417';
  for (let i = 0; i < w * h / 9; i++) {
    c.globalAlpha = random() * (material === 2 ? .15 : .06);
    c.fillRect(random() * w, random() * h, material === 4 ? 5 : 2, material === 3 ? 5 : 2);
  }
}
function choose(i) {
  style = i;
  tabs.forEach((t, j) => t.setAttribute('aria-pressed', String(i === j)));
  el('gap').disabled = i === 0;
  draw();
}
tabs.forEach((t, i) => t.onclick = () => choose(i));
for (const id of ['margin', 'gap', 'base', 'ink', 'notes']) el(id).oninput = draw;
el('stock').onchange = () => {el('base').value = palette[el('stock').selectedIndex]; draw()};
el('reset').onclick = () => {
  el('notes').checked = true;
  el('margin').value = 80;
  el('gap').value = 6;
  el('base').value = palette[1];
  el('ink').value = '#7896ba';
  el('stock').selectedIndex = 1;
  choose(2);
};
choose(2);
function setOptions(open){
  el('controls').hidden=!open;
  document.querySelector('.demo').classList.toggle('options-open',open);
  if(open) el('controls').scrollIntoView({block:'nearest'});
  el('options').setAttribute('aria-expanded',String(open));
}
el('options').onclick=()=>setOptions(el('controls').hidden);
el('closeOptions').onclick=()=>{setOptions(false);el('options').focus()};
const menu=document.querySelector('.menu');
function toggleNav(open) {
  el('nav').classList.toggle('open',open);
  menu.setAttribute('aria-expanded',String(open));
}
menu.onclick=()=>toggleNav(!el('nav').classList.contains('open'));
document.addEventListener('click',event=>{
  if (!event.target.closest('.menu')) toggleNav(false);
  if (!event.target.closest('.demo')) setOptions(false);
});
document.addEventListener('keydown',event=>{
  if(event.key!=='Escape') return;
  if(!el('controls').hidden) el('closeOptions').click();
  if(el('nav').classList.contains('open')) {toggleNav(false);menu.focus()}
});

const views=[
  ['workspace','拖动四边，为每个方向单独搭配纸样。可选 13 种纸样、14 种材质。'],
  ['pages','选中多页后拖动排序，也可以旋转、复制、删除或插入空白页。'],
  ['markup','用高亮、文字和手写笔标注讲义。导出时可选择保留批注或扁平化。'],
  ['imposition','把多页课件排在同一张纸上，选择讲义笔记模式，在每页旁预留书写区。'],
  ['workflows','保存常用的操作顺序，对多份扫描件执行转正、纠偏、OCR 和压缩。']
];
function buttons(selector,active) {
  const group=[...document.querySelectorAll(selector+' button')];
  group.forEach((button,index)=>button.onclick=()=>{
    group.forEach(item=>item.setAttribute('aria-pressed',String(item===button)));
    active(index,button);
  });
}
const caption=document.querySelector('figcaption');
buttons('.modes',(index,button)=>{
  const [file,description]=views[index];
  el('screen').src=file+'.png';
  el('screen').alt='PDF Studio '+button.textContent+'界面';
  caption.firstChild.textContent=description;
  caption.querySelector('a').hidden=index!==0;
});
const dialog=el('lightbox');
const zoomed=dialog.querySelector('img');
document.querySelectorAll('[data-zoom]').forEach(button=>{
  button.onclick=()=>{
    const image=button.querySelector('img');
    zoomed.src=image.src;
    zoomed.alt=image.alt;
    dialog.showModal();
  };
});
dialog.onclick=event=>{
  if(event.target!==zoomed) return dialog.close();
  const rect=zoomed.getBoundingClientRect();
  const x=(event.clientX-rect.left)/rect.width;
  const y=(event.clientY-rect.top)/rect.height;
  zoomed.classList.toggle('full-size');
  dialog.scrollLeft=x*zoomed.clientWidth-dialog.clientWidth/2;
  dialog.scrollTop=y*zoomed.clientHeight-dialog.clientHeight/2;
};
dialog.onclose=()=>zoomed.classList.remove('full-size');

const cli=el('code').textContent;
const config={mcpServers:{pdf_studio:{command:'/Applications/PDF Studio.app/Contents/MacOS/PDFStudio',args:['--mcp']}}};
const statusLabel=el('copyButton').querySelector('span');

buttons('.clients',index=>{
  el('code').textContent=index?JSON.stringify(config,null,2):cli;
  el('instruction').textContent=index?'将 pdf_studio 合并到客户端已有的 mcpServers 设置中。移动过应用时，可从「智能体」菜单复制实际路径。':'先把应用移到「应用程序」，再在终端中执行以下命令。';
  statusLabel.textContent='复制';
});
function enableCopy(button, source) {
  let timer;
  const label=button.querySelector('span');
  const initial=label.textContent;
  button.onclick=async()=>{
  try {
    await navigator.clipboard.writeText(source.textContent);
    label.textContent='已复制';
  }catch {
    const range=document.createRange();
    range.selectNodeContents(source);
    const selection=window.getSelection();
    selection.removeAllRanges();selection.addRange(range);
    label.textContent='已选中，请手动复制';
  }
  clearTimeout(timer);
  timer=setTimeout(()=>label.textContent=initial,2600);
  };
}
enableCopy(el('copyButton'),el('code'));
enableCopy(el('copyPrompt'),document.querySelector('blockquote'));
