const { test } = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const vm = require('node:vm');

const script = readFileSync(join(__dirname, '..', 'html', 'script.js'), 'utf8');

// Exercise the real NUI event handlers without a browser or a running game.
class Element {
  constructor(tag) {
    this.tag = tag;
    this.childNodes = [];
    this.attributes = {};
    this.style = {};
    this.classList = { add: name => { this.className = name; } };
  }
  append(...nodes) { this.childNodes.push(...nodes); }
  prepend(...nodes) { this.childNodes.unshift(...nodes); }
  replaceChildren(...nodes) { this.childNodes = nodes; }
  setAttribute(key, value) { this.attributes[key] = value; }
  addEventListener(event, fn) { this[event] = fn; }
  get firstChild() { return this.childNodes[0]; }
  get lastChild() { return this.childNodes.at(-1); }
  get children() { return this.childNodes.filter(n => n instanceof Element); }
  get tree() { return [this, ...this.children.flatMap(el => el.tree)]; }
  set innerHTML(_) { assert.fail('Squad content must be built from text nodes'); }
  set textContent(value) { this.replaceChildren(value); }
  get textContent() { return this.childNodes.map(n => n instanceof Element ? n.textContent : String(n)).join(''); }
  showModal() { this.open = true; }
  close() { this.open = false; }
}

function mount() {
  const app = new Element('main');
  const content = new Element('div');
  const nav = new Element('nav');
  const notice = new Element('div');
  const dialog = new Element('dialog');
  const tools = new Element('div');
  app.append(nav, tools, content, notice, dialog);
  app.hidden = notice.hidden = true;
  const selectors = { '#app': app, '#content': content, '#tools': tools, '#notice': notice, nav, dialog };
  const document = new Element('document');
  document.querySelector = key => selectors[key] ?? app.tree.find(el => '.' + el.className === key);
  document.createElement = tag => new Element(tag);
  document.createElementNS = (_, tag) => new Element(tag);
  const window = new Element('window');
  const calls = [];
  const timers = new Set();
  const ui = {
    app, content, nav, notice, dialog, calls, timers,
    reply: () => ({ ok: true, json: () => ({ ok: true }) }),
    send: msg => window.message({ data: msg }),
    view: (data, id = 7, extra = {}) => ui.send({ action: 'view', data, id, esc: true, ...extra }),
    esc: extra => document.keydown({ key: 'Escape', ...extra }),
    button: name => (dialog.open ? dialog : app).tree.find(el => el.tag === 'button' && el.title === name),
    click(name) {
      const button = ui.button(name);
      assert.ok(button && !button.disabled, 'Missing or disabled control: ' + name);
      return button.onclick();
    },
    confirm() {
      assert.ok(dialog.open);
      const form = dialog.firstChild;
      assert.ok(form.tree.some(el => el.type === 'submit'));
      form.onsubmit({ preventDefault() {} });
    },
    submissions: () => calls.filter(c => c.route === 'submit').map(c => c.body)
  };
  vm.runInNewContext(script, {
    document, window, AbortController,
    setTimeout(fn) { timers.add(fn); return fn; },
    clearTimeout(fn) { timers.delete(fn); },
    GetParentResourceName: () => 'custom_squad',
    fetch(url, options) {
      assert.match(url, /^https:\/\/custom_squad\/[a-z]+$/);
      assert.equal(options.method, 'POST');
      const route = url.split('/').pop();
      calls.push({ route, body: JSON.parse(options.body) });
      return ui.reply(route, options.signal);
    }
  });
  return ui;
}

function squad(leader = true) {
  return {
    me: { id: 5, name: 'Nova', points: 90, leader, checked: false },
    squad: { id: 12, name: 'Blue', emblem: 'falcon', activity: 650, level: 2, needed: 600 },
    members: [
      { id: 5, name: 'Nova', grade: leader ? 'leader' : 'member', points: 90 },
      { id: 18, name: 'Iris', grade: 'member', points: 33 }
    ],
    task: { count: 1, goal: 3, bonus: 50, reward: 10 },
    players: [{ id: 23, name: 'Rio' }],
    shop: { refreshes: 0, maxRefreshes: 3, cost: 10, quote: 'first', items: [
      { id: 100, name: 'Pack', desc: 'Extra slots', price: 20, limit: 5, bought: 0,
        quote: { offer: 'pack', bought: 0 } },
      { id: 101, name: 'Bike', price: 20, limit: 2, bought: 2 },
      { id: 102, name: 'Kit', price: 100, limit: 1, bought: 0 }
    ] },
    ranking: [{ id: 12, name: 'Blue', level: 2, leaderName: 'Nova', count: 2, activity: 650 }]
  };
}

test('acknowledges a valid view once per session and ignores incomplete messages', () => {
  const ui = mount();
  ui.view({}, 7);
  ui.view(squad(), '7');
  assert.equal(ui.app.hidden, true);
  assert.deepEqual(ui.calls, [{ route: 'ready', body: {} }]);
  ui.view(squad());
  ui.view(squad());
  assert.equal(ui.app.hidden, false);
  assert.deepEqual(ui.calls.slice(1), [{ route: 'rendered', body: { id: 7 } }]);
});

test('member names and announcements stay plain text and remote crests never load', () => {
  const ui = mount();
  const data = squad(false);
  const name = '<img src=x onerror="oops">';
  data.members[1].name = name;
  data.squad.announcement = '<b>Tonight</b>';
  data.squad.emblem = 'https://invalid.example/logo';
  ui.view(data);
  assert.ok(ui.content.textContent.includes(name));
  assert.ok(ui.content.textContent.includes(data.squad.announcement));
  assert.deepEqual(ui.content.tree.filter(e => e.tag === 'img').map(e => e.src), ['falcon.png']);
  for (const title of ['邀請', '編輯公告', '編輯小隊', '升級小隊', '管理 ' + name]) {
    assert.equal(ui.button(title), undefined);
  }
});

test('check-in stays locked until a snapshot arrives, even after transport acknowledgment', async () => {
  const ui = mount();
  const data = squad();
  ui.view(data);
  await ui.click('每日簽到  +10');
  ui.click('每日簽到  +10');
  ui.click('重新整理');
  assert.equal(ui.content.inert, true);
  assert.deepEqual(ui.submissions(), [{ id: 7, action: 'checkin', payload: {} }]);
  data.me.checked = true;
  ui.view(data, 7, { ok: true, message: '完成' });
  assert.equal(ui.content.inert, false);
  assert.equal(ui.button('今日已簽到').disabled, true);
  assert.equal(ui.notice.textContent, '完成');
});

test('purchase shows stock and budget constraints and sends the confirmed offer', () => {
  const ui = mount();
  ui.view(squad());
  ui.click('兌換商店');
  assert.ok(ui.button('今日已額滿').disabled);
  assert.ok(ui.button('點數不足').disabled);
  ui.click('兌換');
  assert.ok(ui.dialog.textContent.includes('Pack'));
  ui.click('取消');
  assert.deepEqual(ui.submissions(), []);
  ui.click('兌換');
  ui.confirm();
  assert.deepEqual(ui.submissions(), [{ id: 7, action: 'buy', payload: {
    id: 100, quote: { offer: 'pack', bought: 0 }
  } }]);
});

test('a shop refresh needs confirmation and the latest snapshot determines availability', () => {
  const ui = mount();
  const data = squad();
  ui.view(data);
  ui.click('兌換商店');
  ui.click('刷新商品 · 10 點');
  assert.equal(ui.submissions().length, 0);
  ui.confirm();
  assert.deepEqual(ui.submissions(), [{ id: 7, action: 'refresh', payload: {quote:'first'} }]);
  data.shop.cost = false;
  ui.view(data);
  assert.ok(ui.button('無法刷新').disabled);
});

test('a lost purchase reply offers only a read until a current shop arrives', async () => {
  const ui = mount();
  ui.view(squad());
  ui.click('兌換商店');
  ui.click('兌換');
  ui.confirm();
  ui.view(squad(), 7, { ok:false, verifyShop:true });
  assert.equal(ui.button('兌換'), undefined);
  assert.equal(ui.button('刷新商品 · 10 點'), undefined);
  await ui.click('核對商店資料');
  assert.deepEqual(ui.submissions().map(x => x.action), ['buy', 'open']);
  ui.view(squad(), 7, { ok:false });
  assert.ok(ui.button('核對商店資料'));
  await ui.click('核對商店資料');
  const updated = squad();
  updated.shop.items[0].bought = updated.shop.items[0].quote.bought = 1;
  ui.view(updated);
  assert.match(ui.content.textContent, /今日剩餘 4 \/ 5/);
  ui.click('兌換');
  ui.confirm();
  assert.equal(ui.submissions().at(-1).payload.quote.bought, 1);
});

test('a stalled purchase callback times out into read-only verification', async () => {
  const ui = mount();
  ui.view(squad());
  ui.click('兌換商店');
  const normal = ui.reply;
  ui.reply = (_, signal) => new Promise((_, reject) => signal.addEventListener('abort', reject));
  ui.click('兌換');
  ui.confirm();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(ui.timers.size, 1);
  for (const fn of ui.timers) fn();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(ui.content.inert, false);
  assert.equal(ui.button('兌換'), undefined);
  ui.reply = normal;
  await ui.click('核對商店資料');
  assert.deepEqual(ui.submissions().map(x => x.action), ['buy', 'open']);
});

test('a lost bridge response never retries refresh or unlocks a newer request', async () => {
  const ui = mount();
  ui.view(squad());
  ui.click('兌換商店');
  const normal = ui.reply;
  ui.reply = () => Promise.reject(new Error('lost'));
  ui.click('刷新商品 · 10 點');
  ui.confirm();
  await new Promise(resolve => setImmediate(resolve));
  assert.ok(ui.button('核對商店資料'));
  assert.deepEqual(ui.submissions().map(x => x.action), ['refresh']);
  let fail;
  ui.reply = () => new Promise((_, reject) => { fail = reject; });
  const pending = ui.click('核對商店資料');
  ui.view(squad());
  ui.reply = normal;
  await ui.click('重新整理');
  fail(new Error('late'));
  await pending;
  assert.equal(ui.content.inert, true);
  assert.equal(ui.notice.hidden, true);
});

test('leaders can edit other members, and removing a member requires separate confirmation', () => {
  const ui = mount();
  ui.view(squad());
  assert.equal(ui.button('管理 Nova'), undefined);
  ui.click('管理 Iris');
  ui.confirm();
  assert.deepEqual(ui.submissions()[0], { id: 7, action: 'grade', payload: { id: 18, grade: 'officer' } });
  ui.view(squad());
  ui.click('管理 Iris');
  ui.click('移出小隊');
  assert.equal(ui.submissions().length, 1);
  ui.confirm();
  assert.deepEqual(ui.submissions()[1], { id: 7, action: 'kick', payload: { id: 18 } });
});

test('editing the squad uses the selected local emblem and trimmed name', () => {
  const ui = mount();
  ui.view(squad());
  ui.click('編輯小隊');
  ui.dialog.tree.find(e => e.tag === 'input').value = '  Alpha  ';
  ui.click('野狼');
  ui.confirm();
  assert.deepEqual(ui.submissions(), [{ id: 7, action: 'identity', payload: { name: 'Alpha', emblem: 'wolf' } }]);
});

test('invitation acceptance uses the invitation ID and transitions to the member view', () => {
  const ui = mount();
  ui.view({ me: {}, invites: [{ id: 512, name: 'Blue', leaderName: 'Nova' }] });
  assert.equal(ui.button('兌換商店'), undefined);
  ui.click('加入');
  ui.confirm();
  assert.deepEqual(ui.submissions(), [{ id: 7, action: 'accept', payload: { id: 512 } }]);
  ui.view(squad(false));
  assert.equal(ui.button('小隊總覽').attributes['aria-current'], 'page');
  ui.click('排行榜');
  assert.ok(ui.content.tree.some(el => el.className === 'rank current'));
});

test('Escape respects configuration, text composition and modal scope, and hide clears the view', () => {
  const ui = mount();
  ui.view(squad(), 9, { esc: false });
  ui.esc();
  ui.view(squad(), 9);
  ui.esc({ isComposing: true });
  ui.esc({ repeat: true });
  ui.click('編輯公告');
  ui.esc();
  assert.ok(ui.dialog.open);
  ui.dialog.cancel({ preventDefault() {} });
  assert.equal(ui.calls.length, 2);
  ui.esc();
  assert.deepEqual(ui.calls.at(-1), { route: 'close', body: { id: 9 } });
  ui.send({ action: 'hide' });
  ui.esc();
  assert.equal(ui.calls.length, 3);
  assert.equal(ui.app.hidden, true);
  assert.equal(ui.content.childNodes.length, 0);
});

test('a rejected NUI submission unlocks the current view without a hidden retry', async () => {
  const ui = mount();
  ui.view(squad());
  ui.reply = () => ({ ok: true, json: () => ({ ok: false }) });
  await ui.click('重新整理');
  assert.equal(ui.content.inert, false);
  assert.equal(ui.notice.hidden, false);
  assert.equal(ui.submissions().length, 1);
});

test('a late failure cannot unlock a pending action from a new session', async () => {
  const ui = mount();
  ui.view(squad());
  let fail;
  const normalReply = ui.reply;
  ui.reply = () => new Promise((resolve, reject) => { fail = reject; });
  const old = ui.click('重新整理');
  ui.send({ action: 'hide' });
  ui.reply = normalReply;
  ui.view(squad(), 8);
  await ui.click('重新整理');
  fail(new Error('offline'));
  await old;
  assert.equal(ui.content.inert, true);
  assert.equal(ui.notice.hidden, true);
});
