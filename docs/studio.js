const el = id => document.getElementById(id);
// The GitHub package stays available independently of any future store listing.
const storeListing = '';
const landing = el('download');
const platforms = [...landing.querySelectorAll('[data-platform]')];
const releases = [...landing.querySelectorAll('[data-package]')];
const screens = [...landing.querySelectorAll('[data-screen]')];
if (/^https:\/\/apps\.apple\.com\/(?:[a-z]{2}\/)?app\/(?:[^/]+\/)?id\d+$/.test(storeListing)) {
  for (const item of releases.filter(node => node.dataset.package !== 'mac')) {
    const link = document.createElement('a');
    link.href = storeListing;
    link.textContent = '在 App Store 查看';
    link.className = 'textlink';
    item.append(link);
  }
}
function chooseDevice(device) {
  platforms.forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.platform===device)));
  releases.forEach(item=>item.hidden=item.dataset.package!==device);
  screens.forEach(item=>item.hidden=item.dataset.screen!==device);
  landing.dataset.device=device;
}
const requested = new URLSearchParams(location.search).get('device');
const tablet = /iPad/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints>1);
const initialDevice = /iPhone|iPod/.test(navigator.userAgent) ? 'iphone' : tablet ? 'ipad' : 'mac';
platforms.forEach(b=>b.onclick=()=>chooseDevice(b.dataset.platform));
chooseDevice(platforms.some(b=>b.dataset.platform===requested) ? requested : initialDevice);
landing.classList.add('enhanced');

const tabs = [...document.querySelectorAll('.swatches button')];
// Preview the same stocks and patterns as Mobile/Studio/PaperRendering.swift.
const palette = ['#ffffff', '#fff9e9', '#dfbb86', '#e5c6a8', '#e2e8d9', '#e4f2fb', '#f8f6ee',
  '#fff7e2', '#ded8ce', '#fbfaf3', '#f7f7f1', '#f5d7a6', '#e7e9ee', '#e7ca92'];

const grains = new Map();
function grainTile(stock) {
  if (grains.has(stock)) return grains.get(stock);
  const tile = document.createElement('canvas');
  tile.width = tile.height = 180;
  const c = tile.getContext('2d');
  let seed = 416;
  const random = () => (seed = seed * 16807 % 2147483647) / 2147483647;
  const [grain, dx, dy] = [[0], [.06,2,2], [.15,2,2], [.12,2,5], [.09,5,2],
    [.04,2,2], [.05,1,2], [.05,4,1], [.15,2,3], [.06,1,6], [.05,5,4],
    [.04,6,6], [.13,1,1], [.06,8,6]][stock];
  c.fillStyle = '#352417';
  for (let i = 0; i < tile.width * tile.height / 9; i++) {
    c.globalAlpha = random() * grain;
    c.fillRect(random() * tile.width, random() * tile.height, dx, dy);
  }
  grains.set(stock, tile);
  return tile;
}

// The page and margins are measured in millimetres, with a slightly heavier
// stroke than in print so the patterns remain legible at thumbnail scale.
function rulings(c, pattern, gap, width, height) {
  const line = (x, y, x2, y2) => {c.moveTo(x, y); c.lineTo(x2, y2)};
  function grid(first, step) {
    for (let x = first; x < width; x += step) line(x, 0, x, height);
    for (let y = first; y < height; y += step) line(0, y, width, y);
  }
  function stroke(alpha=.62, size=.42) {
    c.globalAlpha = alpha;
    c.lineWidth = size;
    c.stroke();
    c.beginPath();
  }
  c.strokeStyle = c.fillStyle = el('ink').value;
  c.globalAlpha = .85;
  const half = gap / 2;
  switch (pattern) {
    case '空白': return;
    case '点阵':
    case '十字':
      for (let x = half; x < width; x += gap) {
        for (let y = half; y < height; y += gap) {
          if (pattern === '点阵') {
            c.moveTo(x + .55, y);
            c.arc(x, y, .55, 0, Math.PI * 2);
          } else {
            line(x - 1, y, x + 1, y);
            line(x, y - 1, x, y + 1);
          }
        }
      }
      if (pattern === '点阵') c.fill();
      else stroke(.85);
      return;
    case '方格': grid(half, gap); break;
    case '横线':
      for (let y = half; y < height; y += gap) line(0, y, width, y);
      break;
    case '康奈尔': {
      const left = width * .28, bottom = height * .8;
      line(left, 0, left, bottom);
      line(0, bottom, width, bottom);
      stroke(.9, .7);
      for (let y = gap; y < bottom; y += gap) line(left, y, width, y);
      break;
    }
    case '田字格':
    case '米字格':
      grid(0, gap);
      stroke();
      c.setLineDash([.6, .6]);
      grid(half, gap);
      if (pattern === '米字格') {
        for (let x = 0; x < width; x += gap) {
          for (let y = 0; y < height; y += gap) {
            line(x, y, x + gap, y + gap);
            line(x + gap, y, x, y + gap);
          }
        }
      }
      return stroke(.42, .32);
    case '英语四线':
    case '五线谱': {
      const n = pattern === '五线谱' ? 5 : 4;
      for (let top = half; top < height; top += gap * (n + 2)) {
        for (let i = 0; i < n; i++) line(0, top + i * gap, width, top + i * gap);
      }
      break;
    }
    case '等距三角': {
      const offset = height / Math.sqrt(3);
      for (let y = 0; y < height; y += gap * Math.sqrt(3) / 2) line(0, y, width, y);
      for (let x = -Math.ceil(offset / gap) * gap; x < width + offset; x += gap) {
        line(x, 0, x - offset, height);
        line(x, 0, x + offset, height);
      }
      break;
    }
    case '工程方格':
    case '大小方格':
      grid(half, gap);
      stroke(.44, .35);
      grid(half, gap * (pattern === '工程方格' ? 5 : 2));
      return stroke(.83, .6);
  }
  stroke();
}

function draw() {
  const margin = +el('margin').value;
  const gap = +el('gap').value;
  const pad = document.querySelector('.pad');
  el('width').value = margin + ' mm';
  el('pitch').value = gap + ' mm';
  el('size').value = (210 + margin) + ' × 297 mm';
  document.querySelector('.sheet').style.setProperty('--margin', margin);
  pad.querySelector('.sketch').style.display = el('notes').checked && margin >= 40 ? 'block' : 'none';
  pad.style.background = el('base').value;
  const grid = el('grain');
  grid.width = margin * 3;
  grid.height = 297 * 3;
  if (!margin) return;
  const c = grid.getContext('2d');
  const stock = el('stock').selectedIndex;
  if (stock) {
    c.fillStyle = c.createPattern(grainTile(stock), 'repeat');
    c.fillRect(0, 0, grid.width, grid.height);
  }
  c.scale(3, 3);
  rulings(c, el('pattern').value, gap, margin, 297);
}

function choose(i) {
  el('pattern').selectedIndex = i;
  tabs.forEach((t, j) => t.setAttribute('aria-pressed', String(i === j)));
  el('gap').disabled = i === 0;
  el('ink').disabled = i === 0;
  draw();
}
el('pattern').onchange = event => choose(event.target.selectedIndex);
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
  if (!event.target.closest('.paper-area')) setOptions(false);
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
  el('screen').alt='页边屿 '+button.textContent+'界面';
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
const config={mcpServers:{pdf_studio:{command:'/Applications/页边屿.app/Contents/MacOS/PDFStudio',args:['--mcp']}}};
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
