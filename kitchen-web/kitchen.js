/* This browser holds only its own revocable kitchen credential. */
(() => {
'use strict';

const config = window.KITCHEN_CONFIG || {};
const $ = id => document.getElementById(id);
const sessionKey = 'wizz.kitchen.session';
const pendingKey = 'wizz.kitchen.pending';
const period = 15000;
const compactBoard = matchMedia('(max-width: 850px)');
const phases = ['مؤكد', 'قيد التحضير', 'جاهز للاستلام'];
const phaseIcons = ['check', 'cook', 'bell'];
const digits = new Intl.NumberFormat('ar-IQ', {useGrouping: false});
const baghdadTime = new Intl.DateTimeFormat('ar-IQ', {
  hour: 'numeric', minute: '2-digit', timeZone: 'Asia/Baghdad',
});
const icons = {
  check: '<path d="m5 12 4 4L19 6"/>',
  cook: '<path d="M6 14a4 4 0 1 1 1-7 5 5 0 0 1 10 0 4 4 0 1 1 1 7v6H6zM6 16h12"/>',
  bell: '<path d="M4 18h16l-2-3V9a6 6 0 0 0-12 0v6zM10 21h4"/>',
  mute: '<path d="M4 9h4l4-4v14l-4-4H4zM16 9l5 6m0-6-5 6"/>',
  sound: '<path d="M4 9h4l4-4v14l-4-4H4zM16 9a5 5 0 0 1 0 6m2-9a8 8 0 0 1 0 12"/>',
  refresh: '<path d="M20 6v6h-6M19.4 12a7.5 7.5 0 1 0-2 5.1"/>',
  fullscreen: '<path d="M9 4H4v5m11-5h5v5M4 15v5h5m6 0h5v-5"/>',
  restore: '<path d="M4 9h5V4m11 5h-5V4M9 20v-5H4m11 5v-5h5"/>',
  close: '<path d="m6 6 12 12M18 6 6 18"/>',
  clock: '<circle cx="12" cy="12" r="8"/><path d="M12 7v5l3 2"/>',
  memo: '<path d="M5 4h14v11l-5 5H5zM9 9h6m-6 4h3m2 7v-5h5"/>',
  shield: '<path d="M12 3 20 6v5c0 5-3.6 8.2-8 10-4.4-1.8-8-5-8-10V6z"/><path d="m9 12 2 2 4-4"/>',
  scan: '<path d="M9 4H4v5m11-5h5v5M4 15v5h5m6 0h5v-5M4 12h16"/>',
  tray: '<path d="M4 5h16l2 10v4H2v-4zM2 15h6l1.5 2h5l1.5-2h6"/>',
  columns: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M9 5v14m6-14v14"/>',
  expand: '<path d="M14 5h5v5m0-5-5 5M10 19H5v-5m0 5 5-5"/>',
};

let credential = read(localStorage, sessionKey);
let linked = Boolean(credential);
let currentPair, socket, reconnect, acknowledge, heartbeat, verifyTimer, retryCount = 0;
let epoch = 0, selectedTab = 0, detailId, detailTrigger;
let focusedPhase = null, pressedAction = null;
const laneScroll = [0, 0, 0];
let transporting = false, online = false, refreshTask, refreshAgain = false, starting = false;
let snapshot, signature;
let soundContext, soundEnabled = false;
const pending = new Set();
const observedOrders = new Set();
let soundBaseline = false;

function read(storage, key) {
  try { return storage.getItem(key); } catch { return null; }
}

function save(storage, key, value) {
  try { if (value === null) storage.removeItem(key); else storage.setItem(key, value); } catch {}
}

function icon(name) {
  const node = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  node.setAttribute('viewBox', '0 0 24 24');
  node.setAttribute('fill', 'none');
  node.setAttribute('stroke', 'currentColor');
  node.setAttribute('stroke-width', '1.8');
  node.setAttribute('stroke-linecap', 'round');
  node.setAttribute('stroke-linejoin', 'round');
  node.setAttribute('aria-hidden', 'true');
  node.innerHTML = icons[name];
  return node;
}

function element(tag, value, className) {
  const node = document.createElement(tag);
  if (value != null) node.textContent = value;
  if (className) node.className = className;
  return node;
}

function message(value) {
  $('message').textContent = value || '';
  $('message').hidden = !value;
}

function updateActionAvailability() {
  for (const button of document.querySelectorAll('button[data-action]')) {
    button.disabled = !online || snapshot?.screen?.mode !== 'interactive' ||
      button.dataset.revision === '' || pending.has(button.dataset.orderId);
  }
}

function connected(value) {
  online = value;
  $('connection').classList.toggle('online', value);
  $('connection-label').textContent = value ? 'متصل' : 'دون اتصال';
  updateActionAvailability();
}

function showScreen(data = {}) {
  const title = data.screen?.name || 'شاشة المطبخ';
  $('screen-name').textContent = $('screen-name').title = title;
  const names = [data.businessName, data.branchName].filter(Boolean);
  $('branch').textContent = $('branch').title = [...new Set(names)].join(' · ');
  $('mode').hidden = !data.screen?.mode;
  $('mode').textContent = data.screen?.mode === 'display' ? 'عرض فقط' : 'مطبخ تفاعلي';
}

function showBoard(visible) {
  document.body.classList.toggle('linked', visible);
  for (const id of ['identity', 'tools', 'board']) $(id).hidden = !visible;
  $('tabs').hidden = !visible || !snapshot;
  $('pairing').hidden = visible;
}

function disconnect() {
  clearTimeout(reconnect);
  clearTimeout(acknowledge);
  clearInterval(heartbeat);
  clearInterval(verifyTimer);
  const previous = socket;
  socket = null;
  transporting = false;
  if (previous) previous.close();
}

function endSession(title, status) {
  epoch++;
  disconnect();
  credential = null;
  currentPair = null;
  linked = false;
  refreshAgain = false;
  snapshot = signature = null;
  selectedTab = 0;
  focusedPhase = pressedAction = null;
  laneScroll.fill(0);
  pending.clear();
  observedOrders.clear();
  soundBaseline = false;
  soundEnabled = false;
  updateSound();
  save(localStorage, sessionKey, null);
  save(sessionStorage, pendingKey, null);
  if ($('detail').open) $('detail').close();
  $('detail-content').replaceChildren();
  $('detail-screen').textContent = '';
  $('board').replaceChildren();
  $('tabs').replaceChildren();
  showScreen();
  connected(false);
  showBoard(false);
  showPairState(title, status, true);
  message('');
}

function showPairState(title, status, canRetry) {
  $('pair-title').textContent = title;
  $('pair-status').textContent = status;
  $('pair-details').hidden = true;
  $('pair-help').hidden = canRetry;
  $('new-code').hidden = !canRetry;
  $('qr').replaceChildren();
  $('code').replaceChildren();
  $('remaining').textContent = '';
  $('pair-icon').replaceChildren(icon(canRetry ? 'shield' : 'scan'));
}

async function request(action, fields = {}, token = credential) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), period);
  try {
    const response = await fetch(action === 'advance' ? config.actions : config.api, {
      method: 'POST', cache: 'no-store', credentials: 'omit', signal: controller.signal,
      headers: {'Content-Type': 'application/json', ...(token ? {Authorization: 'Bearer ' + token} : {})},
      body: JSON.stringify({action, ...fields}),
    });
    const data = await response.json();
    if (!response.ok) throw Object.assign(Error(data.code || 'UNAVAILABLE'), {status: response.status});
    return data;
  } finally { clearTimeout(timer); }
}

function sessionEnded(error) {
  if (error?.status === 401 && error.message === 'KITCHEN_SESSION_REVOKED') {
    endSession(linked ? 'ألغى المالك اعتماد هذه الشاشة' : 'رُفض طلب الربط',
      'يلزم طلب ربط جديد وموافقة المالك لعرض طلبات الفرع.');
    return true;
  }
  if (error?.status === 401 && error.message === 'KITCHEN_SESSION_EXPIRED') {
    endSession(linked ? 'انتهى اعتماد هذه الشاشة' : 'انتهت صلاحية الرمز',
      'أنشئ رمزًا جديدًا لإعادة الربط.');
    return true;
  }
  return false;
}

function qrImage(reference) {
  const qr = window.createKitchenQr(reference);
  const size = qr.getModuleCount();
  const uri = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(uri, 'svg');
  svg.setAttribute('viewBox', `0 0 ${size + 8} ${size + 8}`);
  svg.setAttribute('shape-rendering', 'crispEdges');
  svg.setAttribute('role', 'img');
  svg.setAttribute('aria-label', 'رمز QR لربط شاشة المطبخ');
  const modules = document.createElementNS(uri, 'path');
  let path = '';
  for (let row = 0; row < size; row++) {
    for (let column = 0; column < size; column++) {
      if (qr.isDark(row, column)) path += `M${column + 4} ${row + 4}h1v1h-1z`;
    }
  }
  modules.setAttribute('d', path);
  modules.setAttribute('fill', 'currentColor');
  svg.append(modules);
  const mark = element('img');
  mark.src = 'wizz-blue.png';
  mark.alt = '';
  return [svg, mark];
}

function showPair(pair) {
  const {pairingCode, qrReference} = pair;
  currentPair = pair;
  $('pair-icon').replaceChildren(icon('scan'));
  $('code').replaceChildren(element('b', pairingCode.slice(0, 4)), element('b', pairingCode.slice(4)));
  $('qr').hidden = $('either').hidden = !qrReference;
  try {
    $('qr').replaceChildren(...(qrReference ? qrImage(qrReference) : []));
  } catch {
    $('qr').hidden = true;
    $('either').hidden = true;
  }
  $('pair-details').hidden = false;
  $('pair-help').hidden = false;
  $('pair-status').textContent = 'بانتظار موافقة المالك';
  tick();
}

async function start() {
  if (linked || starting || currentPair) return;
  starting = true;
  const scope = ++epoch;
  showPairState('اربط شاشة المطبخ', 'جارٍ تجهيز رمز آمن…', false);
  try {
    const bytes = crypto.getRandomValues(new Uint8Array(32));
    const secret = btoa(String.fromCharCode(...bytes)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
    const data = await request('start', {clientSecret: secret}, null);
    if (scope !== epoch) return;
    if (!/^\d{8}$/.test(data.pairingCode) || !Number.isFinite(data.expiresAt)) throw Error('INVALID_KITCHEN_PAIR');
    credential = data.pairingCode + ':' + secret;
    save(sessionStorage, pendingKey, JSON.stringify({credential, pair: data}));
    showPair(data);
    void pollPair(scope);
  } catch {
    if (scope === epoch) showPairState('تعذّر تجهيز رمز الربط', 'تحقق من الاتصال وأعد المحاولة.', true);
  } finally { starting = false; }
}

async function pollPair(scope) {
  if (scope !== epoch || !currentPair) return;
  try {
    const result = await request('status');
    if (scope !== epoch) return;
    if (result.status === 'ACTIVE') {
      save(localStorage, sessionKey, credential);
      save(sessionStorage, pendingKey, null);
      currentPair = null;
      showScreen(result);
      activate();
      return;
    }
  } catch (error) {
    if (scope !== epoch || sessionEnded(error)) return;
    if (currentPair.expiresAt <= Date.now() / 1000) {
      $('pair-details').hidden = true;
      $('pair-status').textContent = 'تعذّر التحقق من حالة الربط. أعد توصيل الشاشة بالإنترنت.';
    }
    setTimeout(() => pollPair(scope), 3000);
    return;
  }
  if (currentPair.expiresAt <= Date.now() / 1000) {
    endSession('انتهت صلاحية الرمز', 'أنشئ رمزًا جديدًا لإعادة الربط.');
    return;
  }
  $('pair-details').hidden = false;
  $('pair-status').textContent = 'بانتظار موافقة المالك';
  setTimeout(() => pollPair(scope), 3000);
}

function ticketNumber(order) {
  const value = String(order.orderNumber || order.orderId || '');
  return /^\d{4,16}$/.test(value) ? '#' + value : value;
}

function phase(order) {
  if (order.status === 'confirmed') return 0;
  return ['preparing', 'in_kitchen'].includes(order.status) ? 1 : 2;
}

function elapsed(seconds) {
  const value = Math.max(0, Math.floor(seconds));
  return `${String(Math.floor(value / 60)).padStart(2, '0')}:${String(value % 60).padStart(2, '0')}`;
}

function renderTimer(node, now) {
  const time = Number(node.dataset.since);
  const limit = Number(node.dataset.limit || 0);
  const elapsedSeconds = Math.floor((now - time) / 1000);
  const remaining = limit - elapsedSeconds;
  const format = node.dataset.timer === 'ready' ? 'جاهز منذ ' :
    limit ? (remaining < 0 ? 'تجاوز التقدير ' : 'متبقٍ ') :
      node.dataset.timer === 'confirmed' ? 'مؤكد منذ ' : 'قيد التحضير منذ ';
  node.classList.toggle('late', limit > 0 && remaining < 0);
  node.querySelector('span').textContent = format;
  node.querySelector('bdi').textContent = elapsed(limit ? Math.abs(remaining) : elapsedSeconds);
  const meter = node.closest('.ticket-head').nextElementSibling;
  if (limit && meter?.classList.contains('meter')) {
    meter.classList.toggle('late', remaining < 0);
    meter.firstChild.style.width = Math.max(0, Math.min(100, 100 * elapsedSeconds / limit)) + '%';
  }
}

function tick() {
  const now = Date.now();
  $('clock').textContent = baghdadTime.format(now);
  $('clock').dateTime = new Date(now).toISOString();
  if (currentPair) $('remaining').textContent = elapsed(Math.ceil(currentPair.expiresAt - now / 1000));
  for (const node of document.querySelectorAll('[data-timer]')) renderTimer(node, now);
}

function ticket(order, {inDetail = false, single = false} = {}) {
  const card = element('article', null, 'order');
  if (single) card.classList.add('single-ticket');
  const lane = phase(order);
  card.dataset.step = lane;
  card.dataset.ticket = order.orderId;
  const headline = element('div', null, 'ticket-head');
  const summary = element('div', null, 'ticket-summary');
  const contents = element('div', null, 'ticket-contents');
  const footer = element('div', null, 'ticket-footer');
  const heading = element('h3', null, 'ticket-title');
  const number = element('bdi', ticketNumber(order));
  number.dir = 'ltr';
  if (inDetail || single) {
    heading.append(number);
  } else {
    const enter = element('button', null, 'ticket-open');
    enter.type = 'button';
    enter.dataset.detail = order.orderId;
    enter.setAttribute('aria-label', 'عرض تفاصيل الطلب ' + ticketNumber(order));
    enter.append(number);
    enter.onclick = () => openDetail(order.orderId, enter);
    card.addEventListener('click', event => {
      if (!event.target.closest('button')) openDetail(order.orderId, enter);
    });
    card.classList.add('expandable');
    heading.append(enter);
  }
  if (single) {
    const status = element('span', null, 'phase-stamp');
    status.append(icon(phaseIcons[lane]), element('span', phases[lane]));
    headline.append(status);
  }
  headline.append(heading);
  const stageTime = Date.parse([order.confirmedAt, order.inKitchenAt, order.readyAt][lane]);
  if (Number.isFinite(stageTime)) {
    const timer = element('div', null, 'phase-time');
    timer.dataset.timer = ['confirmed', 'preparing', 'ready'][lane];
    timer.dataset.since = stageTime;
    if (lane === 1 && order.estimatedPreparationTime > 0) timer.dataset.limit = order.estimatedPreparationTime * 60;
    timer.append(icon('clock'), element('span'), element('bdi'));
    headline.append(timer);
  }
  summary.append(headline);
  const timer = headline.querySelector('[data-timer]');
  if (timer?.dataset.limit) {
    const meter = element('div', null, 'meter');
    meter.setAttribute('aria-hidden', 'true');
    meter.append(element('i'));
    summary.append(meter);
  }
  if (timer) renderTimer(timer, Date.now());
  const items = order.items || [];
  const itemCount = items.reduce((count, item) => count + Number(item.quantity ?? 1), 0);
  const itemHeader = element('div', null, 'items-header');
  if (single) {
    itemHeader.append(element('h4', 'أصناف الطلب'));
    const details = element('button', null, 'ticket-open details-link');
    details.append(icon('expand'), element('span', 'التفاصيل'));
    details.type = 'button';
    details.dataset.detail = order.orderId;
    details.setAttribute('aria-label', 'عرض تفاصيل الطلب ' + ticketNumber(order));
    details.onclick = () => openDetail(order.orderId, details);
    itemHeader.append(details);
  }
  itemHeader.append(element('span', digits.format(itemCount) + ' قطعة', 'item-count'));
  contents.append(itemHeader);
  const list = element('ul', null, 'food');
  for (const item of items) {
    const entry = element('li');
    const description = element('div');
    const name = item.name || 'صنف';
    description.append(element('strong', item.benefitKind === 'MERCHANT_GIFT' ? name + ' · هدية' : name));
    for (const option of item.options || []) {
      const count = Number.isSafeInteger(option.quantity) && option.quantity > 0;
      description.append(element('small', count ? option.name + ' × ' + digits.format(option.quantity) : option.name));
    }
    if (item.notes) description.append(element('small', item.notes, 'item-memo'));
    entry.append(element('span', digits.format(item.quantity ?? 1), 'quantity'), description);
    list.append(entry);
  }
  contents.append(list);
  if (order.preparationNotes && !items.some(item => item.notes === order.preparationNotes)) {
    const memo = element('p', null, 'memo');
    memo.append(icon('memo'), element('strong', 'ملاحظة الطلب'), element('span', order.preparationNotes));
    contents.append(memo);
  }
  if (inDetail) {
    const times = element('dl', null, 'detail-times');
    for (const [label, date] of [
      ['أُنشئ الطلب', order.createdAt],
      ['قُبل الطلب', order.confirmedAt],
      ['بدأ التحضير', order.inKitchenAt],
      ['أُعلن جاهزًا', order.readyAt],
    ]) {
      const time = Date.parse(date);
      if (Number.isFinite(time)) times.append(element('dt', label), element('dd', baghdadTime.format(time)));
    }
    if (times.childElementCount) contents.append(times);
  }
  if (order.cancellationRequested) {
    footer.append(element('p', 'طلب إلغاء قيد المراجعة', 'hold'));
  } else if (lane === 2) {
    const ready = element('p', null, 'ready-note');
    ready.append(icon('check'), element('span', 'بانتظار التسليم'));
    footer.append(ready);
  } else if (!inDetail && snapshot.screen?.mode === 'interactive') {
    const button = element('button', null, lane === 0 ? 'action' : 'action ready');
    button.type = 'button';
    button.dataset.orderId = order.orderId;
    button.dataset.action = 'advance';
    button.dataset.target = lane === 0 ? 'preparing' : 'ready_for_pickup';
    button.dataset.revision = Number.isSafeInteger(order.revision) ? order.revision : '';
    button.append(icon(lane === 0 ? 'cook' : 'check'), element('span', lane === 0 ? 'ابدأ التحضير' : 'الطلب جاهز'));
    button.onclick = event => {
      if (event.detail > 0 && (pressedAction !== button || event.detail > 1)) return;
      pressedAction = null;
      void advance(order, button.dataset.target);
    };
    button.disabled = !online || button.dataset.revision === '' || pending.has(order.orderId);
    footer.append(button);
  } else if (single && snapshot.screen?.mode === 'display') {
    footer.append(element('p', 'عرض فقط', 'view-only'));
  }
  card.append(summary, contents);
  if (footer.childElementCount) card.append(footer);
  return card;
}

function choosePhase(index) {
  selectedTab = index;
  if (!compactBoard.matches) focusedPhase = focusedPhase === index ? null : index;
  render();
}

function render() {
  if (!snapshot) return;
  const focus = document.activeElement;
  const board = $('board');
  const previousSingle = board.querySelector('.single-pile');
  const previousId = previousSingle?.firstElementChild?.dataset.ticket;
  const singleScroll = previousSingle?.scrollTop || 0;
  for (const pile of board.querySelectorAll('.lane .pile')) {
    if (pile.clientHeight > 0) laneScroll[Number(pile.parentElement.dataset.step)] = pile.scrollTop;
  }
  const groups = [[], [], []];
  const orders = snapshot.orders || [];
  for (const order of orders) groups[phase(order)].push(order);
  const layout = orders.length === 0 ? 'empty' : orders.length === 1 ? 'single' :
    compactBoard.matches ? 'tabs' : focusedPhase === null ? 'columns' : 'expanded';
  const active = layout === 'single' ? phase(orders[0]) :
    layout === 'tabs' ? selectedTab : layout === 'expanded' ? focusedPhase : null;
  board.dataset.layout = layout;
  $('tabs').dataset.layout = layout;
  const lanes = [], tabs = [];
  groups.forEach((entries, index) => {
    const selectable = orders.length > 1;
    const tab = element(selectable ? 'button' : 'div', null, 'stage');
    tab.dataset.tab = tab.dataset.step = index;
    tab.classList.toggle('selected', active === index);
    tab.classList.toggle('populated', entries.length > 0);
    const label = element('span', null, 'stage-label');
    label.append(icon(phaseIcons[index]), element('span', phases[index]));
    tab.append(label, element('span', digits.format(entries.length), 'count'));
    if (selectable) {
      tab.type = 'button';
      const returnToColumns = layout === 'expanded' && active === index;
      tab.setAttribute('aria-pressed', String(active === index));
      const title = returnToColumns ? 'عرض كل المراحل' :
        layout === 'tabs' ? phases[index] : 'توسيع مرحلة ' + phases[index];
      tab.setAttribute('aria-label', title + '، ' + digits.format(entries.length));
      if (!compactBoard.matches) {
        const expand = element('span', null, 'stage-tool');
        expand.append(icon(returnToColumns ? 'columns' : 'expand'));
        if (returnToColumns) expand.append(element('span', 'كل المراحل'));
        tab.append(expand);
      }
      tab.onclick = () => choosePhase(index);
    }
    tabs.push(tab);
    if (!selectable) return;
    const lane = element('section', null, 'lane');
    lane.dataset.step = index;
    lane.hidden = active !== null && active !== index;
    lane.setAttribute('aria-label', phases[index]);
    const pile = element('div', null, 'pile');
    pile.tabIndex = 0;
    if (entries.length) {
      pile.dataset.density = entries.length < 3 ? String(entries.length) : 'many';
      entries.forEach(order => pile.append(ticket(order)));
    } else {
      const empty = element('div', null, 'empty');
      empty.append(icon('tray'), element('p', 'لا توجد طلبات'));
      pile.append(empty);
    }
    lane.append(pile);
    lanes.push(lane);
  });
  if (layout === 'single') {
    const pile = element('section', null, 'pile single-pile');
    pile.tabIndex = 0;
    pile.setAttribute('aria-label', 'الطلب الوحيد');
    pile.append(ticket(orders[0], {single: true}));
    board.replaceChildren(pile);
    if (orders[0].orderId === previousId) pile.scrollTop = singleScroll;
  } else if (layout === 'empty') {
    const empty = element('div', null, 'empty empty-board');
    empty.append(icon('tray'), element('strong', 'لا توجد طلبات حاليًا'),
      element('p', 'تظهر الطلبات هنا عند قبولها من الكاشير.'));
    board.replaceChildren(empty);
  } else {
    board.replaceChildren(...lanes);
    lanes.forEach((lane, index) => { lane.firstElementChild.scrollTop = laneScroll[index]; });
  }
  $('tabs').replaceChildren(...tabs);
  $('tabs').hidden = false;
  if ($('detail').open) {
    renderDetail();
  } else {
    const replacement = Array.from(document.querySelectorAll('#board button, #tabs button')).find(button =>
      !button.disabled && button.getClientRects().length &&
      ((focus.dataset.detail && button.dataset.detail === focus.dataset.detail) ||
      (focus.dataset.orderId && button.dataset.orderId === focus.dataset.orderId &&
        button.dataset.target === focus.dataset.target && button.dataset.revision === focus.dataset.revision) ||
      (focus.dataset.tab !== undefined && button.dataset.tab === focus.dataset.tab)));
    replacement?.focus({preventScroll: true});
  }
}

function openDetail(orderId, trigger) {
  detailId = orderId;
  detailTrigger = trigger;
  if (renderDetail()) $('detail').showModal();
}

function renderDetail() {
  const order = snapshot?.orders?.find(candidate => candidate.orderId === detailId);
  if (!order) {
    if ($('detail').open) $('detail').close();
    $('detail-content').replaceChildren();
    return false;
  }
  $('detail-screen').textContent = snapshot.screen?.name || '';
  $('detail-title').textContent = phases[phase(order)];
  const scroll = $('detail').scrollTop;
  $('detail-content').replaceChildren(ticket(order, {inDetail: true}));
  $('detail').scrollTop = scroll;
  return true;
}

$('detail').addEventListener('close', () => {
  const trigger = detailTrigger?.isConnected ? detailTrigger :
    Array.from($('board').querySelectorAll('[data-detail]')).find(button =>
      button.dataset.detail === detailId && button.getClientRects().length);
  (trigger || $('tabs').querySelector('button.selected') || $('refresh')).focus({preventScroll: true});
  detailId = detailTrigger = null;
});
$('detail').addEventListener('click', event => {
  if (event.target === $('detail')) {
    const box = $('detail').getBoundingClientRect();
    if (event.clientX < box.left || event.clientX > box.right ||
        event.clientY < box.top || event.clientY > box.bottom) $('detail').close();
  }
});

function trackOrders(orders) {
  const hasNew = soundBaseline && orders.some(order => order.status === 'confirmed' && !observedOrders.has(order.orderId));
  for (const order of orders) observedOrders.add(order.orderId);
  soundBaseline = true;
  if (hasNew && soundEnabled && soundContext?.state === 'running') {
    const start = soundContext.currentTime;
    [698.46, 880].forEach((frequency, index) => {
      const time = start + index * .14;
      const tone = soundContext.createOscillator(), gain = soundContext.createGain();
      tone.frequency.value = frequency;
      gain.gain.setValueAtTime(.0001, time);
      gain.gain.exponentialRampToValueAtTime(.06, time + .02);
      gain.gain.exponentialRampToValueAtTime(.0001, time + .28);
      tone.connect(gain);
      gain.connect(soundContext.destination);
      tone.start(time);
      tone.stop(time + .3);
    });
  }
}

function refresh() {
  if (!linked) return Promise.resolve();
  if (refreshTask?.scope === epoch) {
    refreshAgain = true;
    return refreshTask.promise;
  }
  const scope = epoch;
  const promise = (async () => {
    try {
      const data = await request('snapshot');
      if (scope !== epoch) return;
      showScreen(data);
      trackOrders(data.orders || []);
      connected(transporting && navigator.onLine);
      const nextSignature = JSON.stringify(data);
      if (nextSignature !== signature) {
        snapshot = data;
        signature = nextSignature;
        render();
      }
      message(online ? '' : 'انقطع الاتصال. هذه آخر نسخة متاحة والإجراءات متوقفة.');
    } catch (error) {
      if (scope !== epoch || sessionEnded(error)) return;
      connected(false);
      message(snapshot ? 'تعذّر تحديث الطلبات. هذه آخر نسخة متاحة والإجراءات متوقفة.' :
        'تعذّر جلب الطلبات. أعد المحاولة من زر التحديث.');
    } finally {
      if (refreshTask?.scope === scope) refreshTask = null;
      if (scope === epoch && refreshAgain) {
        refreshAgain = false;
        void refresh();
      }
    }
  })();
  refreshTask = {scope, promise};
  return promise;
}

async function advance(order, target) {
  const actual = snapshot?.orders?.find(candidate => candidate.orderId === order.orderId);
  if (!online || snapshot?.screen?.mode !== 'interactive' || !actual ||
      !Number.isSafeInteger(order.revision) || actual.revision !== order.revision ||
      actual.status !== order.status || actual.cancellationRequested || pending.has(order.orderId)) return;
  const scope = epoch;
  pending.add(order.orderId);
  updateActionAvailability();
  let errorMessage = '';
  try {
    await request('advance', {orderId: order.orderId, target, revision: order.revision});
  } catch (error) {
    if (scope !== epoch || sessionEnded(error)) return;
    errorMessage = error.status === 409 ? 'تغيّرت حالة الطلب من شاشة أخرى. جُلبت أحدث حالة.' :
      'تعذّر تأكيد التغيير. تحقق من حالة الطلب قبل إعادة المحاولة.';
  } finally {
    if (scope === epoch) {
      await refresh();
      if (scope === epoch) {
        pending.delete(order.orderId);
        updateActionAvailability();
        if (errorMessage && online) message(errorMessage);
      }
    }
  }
}

function connect() {
  if (!linked || !credential || socket) return;
  const ws = new WebSocket(config.websocket);
  const scope = epoch;
  socket = ws;
  const current = () => scope === epoch && socket === ws;
  const authenticate = () => {
    ws.send(JSON.stringify({action: 'authenticate', token: credential}));
    clearTimeout(acknowledge);
    acknowledge = setTimeout(() => ws.close(), period);
  };
  ws.onopen = () => { if (current()) authenticate(); };
  ws.onmessage = event => {
    if (!current()) return;
    let data;
    try { data = JSON.parse(event.data); } catch { return; }
    if (data.type === 'READY') {
      retryCount = 0;
      transporting = true;
      clearTimeout(acknowledge);
      void refresh();
      clearInterval(heartbeat);
      heartbeat = setInterval(() => { if (ws.readyState === 1) authenticate(); }, 45000);
    } else if (data.type === 'ALIVE') {
      clearTimeout(acknowledge);
    } else if (data.type === 'ORDERS_CHANGED') {
      void refresh();
    } else if (data.type === 'SESSION_EXPIRED') {
      endSession('انتهى اعتماد هذه الشاشة', 'أنشئ رمزًا جديدًا لإعادة الربط.');
    } else if (data.type === 'SESSION_REVOKED') {
      endSession('ألغى المالك اعتماد هذه الشاشة', 'يلزم طلب ربط جديد وموافقة المالك لعرض طلبات الفرع.');
    }
  };
  ws.onclose = () => {
    if (!current()) return;
    socket = null;
    transporting = false;
    connected(false);
    soundBaseline = false;
    clearInterval(heartbeat);
    clearTimeout(acknowledge);
    message(snapshot ? 'انقطع الاتصال. هذه آخر نسخة متاحة والإجراءات متوقفة.' :
      'انقطع الاتصال قبل تحميل الطلبات. جارٍ إعادة الاتصال…');
    reconnect = setTimeout(connect, Math.min(30000, 1000 * 2 ** Math.min(retryCount++, 5)));
  };
  ws.onerror = () => ws.close();
}

function activate() {
  linked = true;
  $('qr').replaceChildren();
  $('code').replaceChildren();
  showBoard(true);
  connected(false);
  message('جارٍ الاتصال بالمطبخ…');
  connect();
  void refresh();
  verifyTimer = setInterval(() => void refresh(), period);
}

function updateSound() {
  const label = soundEnabled ? 'كتم تنبيه الطلبات' : 'تشغيل تنبيه الطلبات';
  const button = $('sound');
  button.replaceChildren(icon(soundEnabled ? 'sound' : 'mute'));
  button.title = label;
  button.setAttribute('aria-label', label);
  button.setAttribute('aria-pressed', String(soundEnabled));
}

$('sound').onclick = async () => {
  if (soundEnabled) {
    soundEnabled = false;
  } else {
    const scope = epoch;
    try {
      soundContext ??= new (window.AudioContext || window.webkitAudioContext)();
      await soundContext.resume();
      if (scope !== epoch) return;
      soundEnabled = true;
    } catch { message('تعذّر تشغيل تنبيه الصوت في هذا المتصفح.'); }
  }
  updateSound();
};
$('refresh').replaceChildren(icon('refresh'));
$('refresh').onclick = () => { connect(); void refresh(); };
$('fullscreen').replaceChildren(icon('fullscreen'));
$('fullscreen').hidden = !document.fullscreenEnabled;
$('fullscreen').onclick = async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch { message('ملء الشاشة غير متاح في هذا المتصفح.'); }
};
document.addEventListener('fullscreenchange', () => {
  const active = Boolean(document.fullscreenElement);
  const button = $('fullscreen');
  button.replaceChildren(icon(active ? 'restore' : 'fullscreen'));
  button.setAttribute('aria-pressed', String(active));
});
$('close-detail').append(icon('close'));
$('close-detail').onclick = () => $('detail').close();
$('new-code').onclick = start;
compactBoard.addEventListener('change', render);
// A board refresh may replace the button while a finger or mouse is down.
document.addEventListener('pointerdown', event => {
  pressedAction = event.target.closest('button[data-action]:enabled');
}, true);
document.addEventListener('pointercancel', () => { pressedAction = null; }, true);
window.addEventListener('offline', () => {
  if (!linked) return;
  connected(false);
  soundBaseline = false;
  socket?.close();
});
window.addEventListener('online', () => {
  if (!linked) return;
  clearTimeout(reconnect);
  connect();
  void refresh();
});
document.addEventListener('visibilitychange', () => {
  if (linked && !document.hidden) void refresh();
});
window.addEventListener('keydown', event => {
  if (event.repeat && ['Enter', ' '].includes(event.key) && event.target.matches('button[data-action]')) {
    event.preventDefault();
    return;
  }
  const offsets = {ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1]};
  const direction = offsets[event.key];
  if (!direction) return;
  const scope = $('detail').open ? $('detail') : document;
  const buttons = Array.from(scope.querySelectorAll('button:enabled')).filter(button => button.getClientRects().length);
  if (!buttons.length) return;
  event.preventDefault();
  const origin = document.activeElement;
  if (!buttons.includes(origin)) {
    buttons[0].focus();
    return;
  }
  const center = node => {
    const rect = node.getBoundingClientRect();
    return [rect.x + rect.width / 2, rect.y + rect.height / 2];
  };
  const [x, y] = center(origin);
  const [dx, dy] = direction;
  const target = buttons.filter(button => button !== origin).map(button => {
    const [bx, by] = center(button);
    const primary = (bx - x) * dx + (by - y) * dy;
    const cross = Math.abs((by - y) * dx - (bx - x) * dy);
    return {button, primary, score: primary + cross * 2};
  }).filter(option => option.primary > 4).sort((a, b) => a.score - b.score)[0]?.button;
  if (target) {
    target.focus({preventScroll: true});
    target.scrollIntoView({block: 'nearest', inline: 'nearest'});
  }
});

updateSound();
tick();
setInterval(tick, 1000);
if (!config.api || !config.websocket || !config.actions) {
  showPairState('خدمة شاشة المطبخ غير متاحة', 'لم تُجهّز الخدمة بعد. أعد فتح الرابط بعد تجهيزها.', false);
} else if (linked) {
  activate();
} else {
  let restored;
  try { restored = JSON.parse(read(sessionStorage, pendingKey)); } catch {}
  if (restored?.credential && restored?.pair) {
    credential = restored.credential;
    showPair(restored.pair);
    void pollPair(epoch);
  } else {
    void start();
  }
}
})();
