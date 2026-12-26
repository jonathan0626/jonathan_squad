'use strict';

const $ = s => document.querySelector(s);
const root = $('#app');
const panel = $('#content');
const dialog = $('dialog');
const icons = {
  home: 'M3 4h7v8H3z M14 4h7v5h-7z M3 16h7v4H3z M14 13h7v7h-7z',
  bag: 'M5 8h14l2 13H3L5 8Zm4 1V6a3 3 0 0 1 6 0v3',
  trophy: 'M7 3h10v6a5 5 0 0 1-10 0V3Zm0 2H3a6 6 0 0 0 5 7m9-7h4a6 6 0 0 1-5 7m-4 2v6m-5 1h10',
  sync: 'M20 11a8 8 0 0 0-14-5L3 9m0-6v6h6m-6 4a8 8 0 0 0 14 5l4-4m0 6v-6h-6',
  x: 'M5 5l14 14M5 19 19 5',
  people: 'M2 21v-2a5 5 0 0 1 5-5h4a5 5 0 0 1 5 5v2M5 7a4 4 0 1 0 8 0 4 4 0 1 0-8 0m11-3a3.5 3.5 0 0 1 0 7m2 4q4 1 4 6',
  add: 'M12 4v16M4 12h16',
  edit: 'm4 16 13-13 4 4-13 13-5 1Zm10-10 4 4',
  crown: 'm2 6 6 5 4-8 4 8 6-5-3 11H5L2 6Zm4 15h12',
  check: 'm4 12 5 5 11-11',
  calendar: 'M4 5h16v16H4zM8 3v4m8-4v4M4 10h16M9 15l2 2 4-4',
  notice: 'M3 9h5l11-5v15L8 14H3Zm5 5 2 6H6l-2-6m18-5v5',
  goal: 'M21 12a9 9 0 1 1-9-9m5 9a5 5 0 1 1-5-5m0 5L22 2m-1 5h-4V3',
  medal: 'm12 2 9 5v10l-9 5-9-5V7z M9 12l3-3 3 3m-6 4 3-3 3 3',
  arrow: 'M5 12h14m-6-6 6 6-6 6',
  bike: 'M8 16a3.5 3.5 0 1 1-7 0 3.5 3.5 0 1 1 7 0Zm15 0a3.5 3.5 0 1 1-7 0 3.5 3.5 0 1 1 7 0ZM4 16l5-7h7l-5 7H4M14 5h2l4 11M5 8h4',
  pack: 'M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2M4 20V11a6 6 0 0 1 6-6h4a6 6 0 0 1 6 6v9a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2ZM8 21v-7h8v7m-8-4h8M10 9h4',
  box: 'm12 2 10 5v10l-10 5-10-5V7Zm0 10L2 7m10 5 10-5M12 12v10M7 4.5l10 5',
  wolf: 'M2 3l6 5 4-2 4 2 6-5-2 13-8 6-8-6z M7 12l3 2m4 0 3-2m-7 5h4l-2 2z',
  peak: 'm2 20 8-16 5 10 3-5 5 11ZM7 10l3 2 3-2',
  bolt: 'M14 2 4 14h7l-1 8 10-13h-7Z',
  more: 'M5 12h.5m6.25 0h.5m6.25 0h.5',
  mail: 'M2 5h20v14H2zM2 5l10 8L22 5'
};
const grades = {leader:'隊長',officer:'副隊長',member:'隊員'};
const emblems = {falcon:'獵鷹',wolf:'野狼',peak:'山峰',bolt:'閃電'};
const state = { id:null, page:'home', pending:false, data:null, esc:true, verifyShop:false };
let noticeTimer;
const fmt = n => Number(n || 0).toLocaleString('en-US');
const rows = data => Array.isArray(data) ? data : [];

function node(tag, cls, ...children) {
  const el = document.createElement(tag);
  if (cls) el.className = cls;
  for (const item of children) if (item != null && item !== false) el.append(item);
  return el;
}

function icon(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns,'svg');
  const path = document.createElementNS(ns,'path');
  svg.setAttribute('viewBox','0 0 24 24');
  svg.setAttribute('aria-hidden','true');
  svg.classList.add('icon');
  path.setAttribute('d',icons[name] || icons.box);
  svg.append(path);
  return svg;
}

function crest(key) {
  if (!Object.hasOwn(emblems,key) || key === 'falcon') {
    const image = node('img','crest');
    image.src = 'falcon.png';
    image.alt = '';
    return image;
  }
  return node('span','crest shield ' + key,icon(key));
}

function button(title, glyph, fn, cls = 'quiet', disabled = false) {
  const b = node('button',cls, glyph && icon(glyph), (!cls.includes('square') && title));
  b.type = 'button';
  b.title = title;
  b.setAttribute('aria-label',title);
  b.disabled = disabled;
  b.onclick = fn;
  return b;
}

function notify(text, ok = false) {
  clearTimeout(noticeTimer);
  const n = $('#notice');
  n.hidden = !text;
  n.className = ok ? 'success' : '';
  n.textContent = text || '';
  if (text) noticeTimer = setTimeout(() => { n.hidden = true; },3800);
}

async function post(route, data) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 4000);
  try {
    const result = await fetch('https://' + GetParentResourceName() + '/' + route, {
      signal: controller.signal,
      method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(data)
    });
    if (!result.ok || !(await result.json()).ok) throw new Error(route);
  } finally {
    clearTimeout(timer);
  }
}

function busy(ticket) {
  state.pending = ticket;
  const active = Boolean(ticket);
  panel.inert = active;
  root.setAttribute('aria-busy',String(active));
}

async function submit(action, payload = {}) {
  if (state.pending || state.id == null) return;
  const id = state.id;
  const ticket = {};
  if (dialog.open) dialog.close();
  busy(ticket);
  notify('');
  try { await post('submit',{id,action,payload}); }
  catch {
    if (state.id !== id || state.pending !== ticket) return;
    busy(false);
    if (action === 'buy' || action === 'refresh') {
      state.verifyShop = true;
      draw();
      return;
    }
    notify('未取得操作結果，請重新整理確認。');
  }
}

function exit() {
  if (dialog.open) return dialog.close();
  const id = state.id;
  post('close',{id}).catch(() => {
    if (state.id === id) notify('關閉失敗，請再試一次。');
  });
}

function modal(title, content, action, onSave, danger = false) {
  const form = node('form','',node('div','row',node('h2','',title),button('關閉','x',exit,'square')),
    content,node('div','actions',button('取消',null,exit)));
  if (onSave) {
    const b = node('button',danger ? 'danger' : 'primary',action);
    b.type = 'submit';
    form.lastChild.append(b);
  }
  form.onsubmit = e => {
    e.preventDefault();
    if (onSave) onSave();
  };
  dialog.replaceChildren(form);
  if (!dialog.open) dialog.showModal();
}

function textField(label, value, max, multi = false) {
  const input = node(multi ? 'textarea' : 'input');
  input.value = value || '';
  input.maxLength = max;
  input.required = !multi;
  input.autocomplete = 'off';
  if (!multi) input.pattern = '.*\\S.*';
  return {input, field:node('label','field',label,input)};
}

function editIdentity() {
  const sq = state.data.squad;
  const {field,input} = textField('小隊名稱',sq.name,50);
  const options = node('div','choices');
  let selected = Object.hasOwn(emblems,sq.emblem) ? sq.emblem : 'falcon';
  for (const [k,name] of Object.entries(emblems)) {
    const choice = button(name,null,() => {
      selected = k;
      for (const el of options.children) el.setAttribute('aria-pressed', String(choice === el));
    },'choice');
    choice.prepend(crest(k));
    choice.setAttribute('aria-pressed',String(k === selected));
    options.append(choice);
  }
  modal('編輯小隊',node('div','formbody',field,node('div','field','隊徽',options)), '儲存',
    () => submit('identity',{name:input.value.trim(),emblem:selected}));
}

function editAnnouncement() {
  const {field,input} = textField('公告內容',state.data.squad.announcement,280,true);
  modal('編輯公告',field,'發布',() => submit('announcement',{text:input.value.trim()}));
}

function invite() {
  const players = rows(state.data.players);
  if (!players.length) return modal('邀請玩家',node('p','','目前沒有可以邀請的線上玩家。'));
  const select = node('select');
  for (const p of players) {
    const option = node('option','',p.name + '  ·  #' + p.id);
    option.value = String(p.id);
    select.append(option);
  }
  modal('邀請玩家',node('label','field','線上玩家',select),'發送邀請',() => submit('invite',{id:Number(select.value)}));
}

function confirmAction(title, note, action, payload = {}, danger = false) {
  modal(title,node('p','confirm',note),'確認',() => submit(action,payload),danger);
}

function editMember(m) {
  const grade = m.grade === 'officer' ? 'member' : 'officer';
  const remove = button('移出小隊',null,() => confirmAction('移出小隊',
    '確定讓「' + m.name + '」離隊？這會刪除該成員的小隊紀錄與點數。','kick',{id:m.id},true),'danger-outline');
  modal(m.name,node('div','formbody',node('p','','目前職位 · ' + grades[m.grade]),remove),
    '改為' + grades[grade],() => submit('grade',{id:m.id,grade}));
}

function heading(title,glyph,...tail) {
  return node('div','row',node('h2','',icon(glyph),title),...tail);
}

function overview() {
  const {squad:s,me,task} = state.data;
  const next = Number(s.needed) || 0;
  const pct = next ? Math.max(0, Math.min(100,s.activity / next * 100)) : 100;
  const progress = node('div','progress',node('div'));
  progress.firstChild.style.width = pct + '%';
  const goal = next ? fmt(s.activity) + ' / ' + fmt(next) : fmt(s.activity) + ' · 滿級';
  const who = node('div','identity',
    node('div','title',node('strong','level','LV. ' + s.level),node('h2','',s.name),
      me.leader && me.canEdit !== false && button('編輯小隊','edit',editIdentity,'square tiny')),
    node('div','row stats','小隊活躍度',node('strong','',goal)),progress);
  if (me.leader && next && s.activity >= next) who.append(button('升級小隊','medal',
    () => confirmAction('升級小隊','小隊將提升至等級 ' + (Number(s.level)+1) + '，保留全部活躍度。','upgrade'),'upgrade'));
  const daily = node('div','daily',node('div','points',icon('medal'),'我的點數',node('strong','',fmt(me.points))),
    button(me.checked ? '今日已簽到' : '每日簽到  +' + task.reward,me.checked ? 'check' : 'calendar',
      () => submit('checkin'),'primary',me.checked));
  const hero = node('section','hero',crest(s.emblem),who,daily);
  const news = node('article','news',heading('小隊公告','notice',me.leader && me.canAnnounce !== false &&
    button('編輯公告','edit',editAnnouncement,'square tiny')),node('p','',s.announcement || '目前沒有公告。'));
  const taskBar = node('div','progress',node('div'));
  taskBar.firstChild.style.width = Math.min(100,100 * task.count / Math.max(1,task.goal)) + '%';
  const mission = node('article','mission',heading('今日任務','goal',
    node('span',task.claimed ? 'done' : 'bonus',task.claimed ? '已達成' : '+' + task.bonus + ' 活躍度')),
    node('div','row stats','隊員簽到',node('strong','',task.count + ' / ' + task.goal + ' 人')), taskBar);
  const members = rows(state.data.members);
  const list = node('div','list');
  for (const m of members) {
    const role = Object.hasOwn(grades,m.grade) ? m.grade : 'member';
    const status = m.online ? '在線' : '離線';
    const name = node('span','member-name',node('i',m.online ? 'online' : 'offline'),
      node('span','cut',m.name),m.id === me.id && node('small','','你'));
    name.title = m.name + ' · ' + status;
    const rank = node('span','role ' + role,role === 'leader' && icon('crown'),grades[role]);
    const tools = me.leader && role !== 'leader' && m.id !== me.id
      ? button('管理 ' + m.name,'more',() => editMember(m),'square tiny') : null;
    list.append(node('div','person',name,rank,node('span','score',fmt(m.points)),
      node('span',m.checked ? 'signed' : 'soft',m.checked ? '已簽到' : '未簽到'),node('span','',tools)));
  }
  const roster = node('article','roster',heading('小隊成員','people',
    node('small','',fmt(members.length) + ' 人'),me.leader && button('邀請','add',invite,'invite')),
    node('div','person labels',...['成員','職位','個人點數','今日簽到',''].map(t=>node('span','',t))),list);
  return [hero,node('div','dashboard',roster,node('aside','',news,mission))];
}

function shopView() {
  const {shop,me} = state.data;
  if (state.verifyShop) {
    const review = node('article','shop-review',icon('sync'),
      node('h2','','尚未確認交易結果'),
      node('p','soft','請先核對最新點數與購買額度。核對不扣點，也不會重新兌換或刷新商品。'),
      button('核對商店資料',null,() => submit('open'),'primary'));
    review.setAttribute('role','status');
    return [review];
  }
  const available = typeof shop.cost === 'number';
  const refresh = button(available ? '刷新商品 · ' + shop.cost + ' 點' : '無法刷新','sync',
    () => confirmAction('刷新商品','消耗 ' + shop.cost + ' 點重新抽取今日商品。已購數量不會歸零。',
      'refresh',{quote:shop.quote}),
    'quiet',!available || me.points < shop.cost);
  const title = node('div','row shop-heading',
    node('div','points',icon('medal'),'我的點數',node('strong','',fmt(me.points))),
    node('small','','今日刷新 ' + shop.refreshes + ' / ' + shop.maxRefreshes),refresh);
  const items = node('div','items');
  for (const item of rows(shop.items)) {
    const left = Math.max(0,item.limit - item.bought);
    const label = !left ? '今日已額滿' : item.price > me.points ? '點數不足' : '兌換';
    const glyph = item.icon === 'bike' ? 'bike' : item.icon === 'bag' ? 'pack' : 'box';
    items.append(node('article','item',node('div','product ' + glyph,icon(glyph)),
      node('h2','',item.name),node('p','soft',item.desc),node('small','','今日剩餘 ' + left + ' / ' + item.limit),
      node('div','row',node('strong','price',icon('medal'),fmt(item.price)),button(label,null,
        () => confirmAction('兌換商品','使用 ' + fmt(item.price) + ' 點兌換「' + item.name + '」？',
          'buy',{id:item.id,quote:item.quote}),
        'primary',label !== '兌換'))));
  }
  if (!items.childNodes.length) items.append(node('p','soft','今日尚無商品。'));
  return [title,items];
}

function ranking() {
  const ranks = node('article','ranks',heading('活躍度排行','trophy',node('small','','前 10 名')));
  for (const [i,s] of rows(state.data.ranking).entries()) {
    const own = s.id === state.data.squad?.id;
    ranks.append(node('div',own ? 'rank current' : 'rank',
      node('strong','position',String(i+1).padStart(2,'0')),crest(s.emblem),
      node('div','summary',node('strong','cut',s.name),node('small','cut','隊長 · ' + s.leaderName)),
      node('span','role','LV. ' + s.level),node('small','size',s.count + ' 人'),node('b','',fmt(s.activity))));
  }
  if (!rows(state.data.ranking).length) ranks.append(node('p','soft','目前沒有排名。'));
  return [ranks];
}

function inbox() {
  const invitations = node('article','inbox',heading('小隊邀請','mail'));
  for (const inv of rows(state.data.invites)) {
    invitations.append(node('div','invitation',crest(inv.emblem),
      node('div','summary',node('strong','cut',inv.name),node('small','cut','隊長 · ' + inv.leaderName)),
      button('婉拒',null,() => submit('decline',{id:inv.id})),
      button('加入',null,() => confirmAction('加入小隊','加入「' + inv.name + '」並婉拒其他邀請？','accept',{id:inv.id}),'primary')));
  }
  if (!rows(state.data.invites).length) invitations.append(node('div','empty',icon('mail'),
    node('h2','','尚未收到邀請'),node('p','soft','收到邀請後，重新整理即可在這裡加入小隊。')));
  return [invitations];
}

const pages = {
  home:['小隊總覽','home',overview],
  inbox:['邀請','mail',inbox],
  shop:['兌換商店','bag',shopView],
  ranking:['排行榜','trophy',ranking]
};

function draw(keepScroll = false) {
  const allowed = state.data.squad ? ['home','shop','ranking'] : ['inbox','ranking'];
  if (!allowed.includes(state.page)) state.page = allowed[0];
  const previous = keepScroll ? [panel.scrollTop,$('.list')?.scrollTop] : [0,0];
  $('nav').replaceChildren(...allowed.map(page => {
    const tab = button(pages[page][0],pages[page][1],() => {
      if (state.page !== page && !state.pending) { state.page = page; draw(); }
    },'tab');
    tab.setAttribute('aria-current',page === state.page ? 'page' : 'false');
    return tab;
  }));
  panel.replaceChildren(...pages[state.page][2]());
  panel.scrollTop = previous[0];
  if ($('.list')) $('.list').scrollTop = previous[1] || 0;
}

$('#tools').append(button('重新整理','sync',() => submit('open'),'square refresh'),button('關閉小隊中心','x',exit,'square'));
window.addEventListener('message',({data:m}) => {
  if (m?.action === 'hide') {
    if (dialog.open) dialog.close();
    state.id = state.data = null;
    root.hidden = true;
    busy(false);
    notify('');
    panel.replaceChildren();
    return;
  }
  if (m?.action !== 'view' || !Number.isSafeInteger(m.id) || !m.data?.me) return;
  const fresh = state.id !== m.id;
  if (fresh) state.page = 'home';
  state.verifyShop = m.verifyShop === true || (!fresh && m.ok === false && !m.updated && state.verifyShop);
  state.id = m.id;
  state.data = m.data;
  state.esc = m.esc;
  busy(false);
  draw(!fresh);
  root.hidden = false;
  if (fresh) post('rendered',{id:m.id}).catch(() => {
    if (state.data === m.data && !state.pending) notify('無法連線，請重新開啟。');
  });
  notify(m.message,m.ok);
});
dialog.addEventListener('cancel',e => { e.preventDefault(); dialog.close(); });
document.addEventListener('keydown', e => {
  if (root.hidden || dialog.open || e.isComposing || e.repeat) return;
  if (e.key === 'Escape' && state.esc) exit();
});

async function ready(retries = 3) {
  try { await post('ready',{}); }
  catch { if (retries) setTimeout(() => { if (root.hidden) ready(retries - 1); },500); }
}
if (typeof GetParentResourceName === 'function') ready();
