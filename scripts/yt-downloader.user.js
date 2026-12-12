// ==UserScript==
// @name         YT Downloader — скачать видео с YouTube
// @namespace    https://github.com/muslimusliqq-afk/yt-downloader
// @version      1.1.0
// @description  Зелёная кнопка на YouTube: видео и Shorts до 4K без потерь, музыка MP3, субтитры SRT и текст TXT. Нужна программа YT Downloader для Windows.
// @homepageURL  https://github.com/muslimusliqq-afk/yt-downloader
// @supportURL   https://github.com/muslimusliqq-afk/yt-downloader
// @updateURL    https://raw.githubusercontent.com/muslimusliqq-afk/yt-downloader/main/scripts/yt-downloader.user.js
// @downloadURL  https://raw.githubusercontent.com/muslimusliqq-afk/yt-downloader/main/scripts/yt-downloader.user.js
// @match        https://www.youtube.com/*
// @grant        GM_getValue
// @grant        GM_setValue
// @grant        GM_registerMenuCommand
// @grant        GM_addValueChangeListener
// @run-at       document-idle
// @noframes
// ==/UserScript==

(() => {
  'use strict';

  const Z = '2147483647';
  const GREEN = '#2e9e44';
  const LANGS = { orig: 'язык оригинала', ru: 'русский', uk: 'украинский', en: 'английский' };
  const QUALITIES = [['2160', '4K (2160p)'], ['1440', '2K (1440p)'], ['1080', '1080p'], ['720', '720p'], ['480', '480p'], ['360', '360p']];
  const QSHORT = { 2160: '4K', 1440: '2K', 1080: '1080p', 720: '720p', 480: '480p', 360: '360p' };
  const DEFAULTS = {
    quality: '2160', codec: 'orig', subLang: 'orig', saveMode: 'ask', folder: '',
    hideOnWatch: false, hideInFullscreen: true, pos: { right: 20, bottom: 100 },
  };
  const cfg = Object.assign({}, DEFAULTS, GM_getValue('cfg', {}));
  cfg.pos = Object.assign({}, DEFAULTS.pos, cfg.pos);
  const saveCfg = () => GM_setValue('cfg', JSON.parse(JSON.stringify(cfg)));
  let busy = false;
  let peek = false, peekTimer = 0;

  // Мини-конструктор элементов (без innerHTML — YouTube его запрещает)
  function h(tag, style, props, ...kids) {
    const el = document.createElement(tag);
    if (style) Object.assign(el.style, style);
    if (props) for (const [k, v] of Object.entries(props)) {
      if (k.startsWith('on')) el.addEventListener(k.slice(2), v); else el[k] = v;
    }
    for (const kid of kids) el.append(kid);
    return el;
  }
  const host = () => (!cfg.hideInFullscreen && document.fullscreenElement) || document.body;
  const isWatch = () => location.pathname === '/watch';

  function toast(text) {
    const t = h('div', {
      position: 'fixed', right: '20px', top: '80px', zIndex: Z, background: 'rgba(0,0,0,.88)', color: '#fff',
      padding: '10px 14px', borderRadius: '8px', font: '14px/1.35 Roboto, Arial, sans-serif', maxWidth: '320px',
      boxShadow: '0 2px 10px rgba(0,0,0,.4)',
    }, { textContent: text });
    host().appendChild(t);
    setTimeout(() => t.remove(), 5000);
  }

  // ---------- Какое видео скачивать ----------
  function ytTarget() {
    const m = location.pathname.match(/^\/shorts\/([\w-]{6,})/);
    if (m) return { url: 'https://www.youtube.com/shorts/' + m[1], id: m[1] };
    if (location.pathname === '/watch') {
      const v = new URLSearchParams(location.search).get('v');
      if (v) return { url: 'https://www.youtube.com/watch?v=' + v, id: v };
    }
    return null;
  }
  const ytTitle = fb => document.title.replace(/^\(\d+\)\s*/, '').replace(/\s*-\s*YouTube\s*$/, '').trim() || fb;

  function getTarget() {
    const t = ytTarget();
    if (!t) throw new Error('Откройте видео или Shorts');
    return { url: t.url, name: ytTitle(t.id) };
  }

  // ---------- Передача команды программе на компьютере ----------
  function launch(mode, t, q, fmt) {
    const qs = new URLSearchParams({
      mode, url: t.url, name: t.name, q: q || cfg.quality, codec: cfg.codec, lang: cfg.subLang,
      dir: cfg.saveMode === 'folder' ? cfg.folder : '',
    });
    if (fmt) qs.set('fmt', fmt);
    const a = h('a', { display: 'none' }, { href: 'vdl:' + qs.toString(), onclick: e => e.stopPropagation() });
    document.body.appendChild(a);
    a.click();
    a.remove();
  }
  function run(mode, q, fmt) {
    closeMenu();
    if (busy) return;
    setBusy(true);
    try { launch(mode, getTarget(), q, fmt); }
    catch (e) { toast(e.message); }
    finally {
      setBusy(false);
      if (peek) schedulePeekClose(1500);
    }
  }

  // ---------- Кнопка ----------
  const btnBase = {
    border: '0', color: '#fff', cursor: 'pointer', height: '44px', padding: '0', margin: '0',
    font: 'bold 20px/1 sans-serif', display: 'flex', alignItems: 'center', justifyContent: 'center',
  };
  const mainBtn = h('button', { ...btnBase, width: '48px', background: GREEN },
    { type: 'button', title: 'Скачать видео', textContent: '⬇' });
  const moreBtn = h('button', { ...btnBase, width: '26px', background: '#23843a', fontSize: '14px', borderLeft: '1px solid rgba(255,255,255,.35)' },
    { type: 'button', title: 'Ещё варианты и настройки', textContent: '▾' });
  const wrap = h('div', {
    position: 'fixed', zIndex: Z, display: 'flex', borderRadius: '24px', overflow: 'hidden',
    border: '2px solid #fff', boxShadow: '0 2px 10px rgba(0,0,0,.5)', opacity: '.92', userSelect: 'none',
  }, null, mainBtn, moreBtn);

  // Язычок у края экрана (когда кнопка скрыта)
  const tab = h('div', {
    position: 'fixed', zIndex: Z, width: '10px', height: '44px', background: GREEN, cursor: 'pointer',
    boxShadow: '0 0 6px rgba(0,0,0,.5)', opacity: '.75', transition: 'width .15s, opacity .15s', display: 'none',
  }, {
    title: 'Показать кнопку скачивания',
    onclick: e => { e.preventDefault(); e.stopPropagation(); openPeek(); },
    onmouseenter: () => { tab.style.width = '16px'; tab.style.opacity = '1'; },
    onmouseleave: () => { tab.style.width = '10px'; tab.style.opacity = '.75'; },
  });

  function setBusy(v) { busy = v; mainBtn.textContent = v ? '…' : '⬇'; }
  function applyPos() {
    cfg.pos.right = Math.max(0, Math.min(cfg.pos.right, innerWidth - 80));
    cfg.pos.bottom = Math.max(0, Math.min(cfg.pos.bottom, innerHeight - 50));
    wrap.style.right = cfg.pos.right + 'px';
    wrap.style.bottom = cfg.pos.bottom + 'px';
  }
  function placeTab() {
    const onRight = innerWidth - cfg.pos.right - 38 > innerWidth / 2;
    const top = Math.max(0, Math.min(innerHeight - cfg.pos.bottom - 48, innerHeight - 48));
    Object.assign(tab.style, {
      top: top + 'px', left: onRight ? '' : '0', right: onRight ? '0' : '',
      borderRadius: onRight ? '8px 0 0 8px' : '0 8px 8px 0',
    });
  }
  function resetPos() { cfg.pos = { ...DEFAULTS.pos }; saveCfg(); applyPos(); render(); }

  // Выезд из язычка и автоматический возврат
  function openPeek() { peek = true; render(); schedulePeekClose(3000); }
  function schedulePeekClose(delay) {
    clearTimeout(peekTimer);
    peekTimer = setTimeout(() => {
      if (menu || panel || busy || drag || wrap.matches(':hover')) return schedulePeekClose(1500);
      peek = false;
      render();
    }, delay);
  }
  wrap.addEventListener('mouseenter', () => clearTimeout(peekTimer));
  wrap.addEventListener('mouseleave', () => { if (peek) schedulePeekClose(2000); });

  // Главная функция показа: решает, что видно — кнопка, язычок или ничего
  function render() {
    const hst = host();
    if (!hst) return;
    for (const el of [wrap, tab, menu, panel]) if (el && el.parentNode !== hst) hst.appendChild(el);
    const relevant = !!ytTarget();
    const fsHidden = !!document.fullscreenElement && cfg.hideInFullscreen;
    if (!isWatch()) peek = false;
    const collapsed = isWatch() && cfg.hideOnWatch && !peek;
    const showBtn = relevant && !fsHidden && !collapsed;
    const showTab = relevant && !fsHidden && collapsed;
    wrap.style.display = showBtn ? 'flex' : 'none';
    tab.style.display = showTab ? 'block' : 'none';
    if (showTab) placeTab();
    if (!showBtn) closeMenu();
  }

  function setHideOnWatch(v) {
    cfg.hideOnWatch = v;
    peek = false;
    saveCfg();
    closeMenu();
    render();
  }

  // Перетаскивание мышкой
  let drag = null, dragged = false;
  wrap.addEventListener('mousedown', e => {
    if (e.button !== 0) return;
    e.preventDefault();
    drag = { x: e.clientX, y: e.clientY, r: cfg.pos.right, b: cfg.pos.bottom, moved: false };
  });
  addEventListener('mousemove', e => {
    if (!drag) return;
    const dx = e.clientX - drag.x, dy = e.clientY - drag.y;
    if (!drag.moved && Math.hypot(dx, dy) < 5) return;
    drag.moved = true;
    closeMenu();
    cfg.pos = { right: drag.r - dx, bottom: drag.b - dy };
    applyPos();
  });
  addEventListener('mouseup', () => {
    if (!drag) return;
    if (drag.moved) { dragged = true; saveCfg(); setTimeout(() => (dragged = false), 0); }
    drag = null;
  });

  mainBtn.addEventListener('click', e => { e.preventDefault(); e.stopPropagation(); if (!dragged) run('video'); });
  moreBtn.addEventListener('click', e => { e.preventDefault(); e.stopPropagation(); if (!dragged) openMenu(); });

  // ---------- Меню ----------
  let menu = null;
  function closeMenu() {
    if (!menu) return;
    menu.remove();
    menu = null;
    if (peek) schedulePeekClose(2000);
  }
  function item(label, hint, fn) {
    return h('div', { padding: '9px 14px', cursor: 'pointer', display: 'flex', justifyContent: 'space-between', gap: '18px' }, {
      onclick: e => { e.stopPropagation(); fn(); },
      onmouseenter: e => (e.currentTarget.style.background = 'rgba(255,255,255,.12)'),
      onmouseleave: e => (e.currentTarget.style.background = ''),
    }, h('span', null, { textContent: label }), h('span', { opacity: '.6' }, { textContent: hint }));
  }
  const chipStyle = active => ({
    background: active ? GREEN : '#3a3a3a', color: '#fff', border: '0', borderRadius: '6px',
    padding: '6px 10px', cursor: 'pointer', font: '13px/1 Roboto, Arial, sans-serif',
  });
  function openMenu() {
    if (menu) return closeMenu();
    clearTimeout(peekTimer);
    const items = [];
    const vHint = 'до ' + QSHORT[cfg.quality] + ', ' + (cfg.codec === 'h264' ? 'H.264' : 'оригинал');
    items.push(item('🎬 Видео', vHint, () => run('video')));
    items.push(h('div', { display: 'flex', gap: '6px', padding: '2px 14px 10px' }, null,
      ...[['2160', '4K'], ['1440', '2K'], ['1080', '1080p'], ['720', '720p']].map(([v, t]) =>
        h('button', chipStyle(v === cfg.quality), {
          type: 'button', textContent: t, title: 'Скачать видео в ' + t + ' (или ближайшее ниже)',
          onclick: e => { e.stopPropagation(); run('video', v); },
        }))));
    items.push(item('🎵 Музыка', 'MP3 с обложкой', () => run('audio')));
    items.push(item('💬 Субтитры', 'SRT, ' + LANGS[cfg.subLang], () => run('subs')));
    items.push(item('📄 Текст', 'TXT, ' + LANGS[cfg.subLang], () => run('subs', null, 'txt')));
    items.push(h('div', { borderTop: '1px solid rgba(255,255,255,.15)', margin: '4px 0' }));
    if (isWatch()) {
      if (cfg.hideOnWatch) {
        items.push(item('📌 Не скрывать на длинных видео', '', () => { setHideOnWatch(false); toast('Кнопка снова всегда видна на длинных видео'); }));
      } else {
        items.push(item('🙈 Скрыть на длинных видео', '', () => {
          setHideOnWatch(true);
          toast('Кнопка спрятана в язычок у края экрана. Показать: нажать на язычок или через значок Violentmonkey.');
        }));
      }
    }
    items.push(item('⚙ Настройки', '', () => { closeMenu(); openSettings(); }));
    menu = h('div', {
      position: 'fixed', zIndex: Z, background: '#212121', color: '#fff', font: '14px/1.3 Roboto, Arial, sans-serif',
      borderRadius: '10px', padding: '6px 0', minWidth: '260px', boxShadow: '0 4px 16px rgba(0,0,0,.5)',
    }, null, ...items);
    host().appendChild(menu);
    const r = wrap.getBoundingClientRect(), mr = menu.getBoundingClientRect();
    let top = r.top - mr.height - 8; if (top < 8) top = r.bottom + 8;
    let left = r.right - mr.width; if (left < 8) left = 8;
    menu.style.top = top + 'px';
    menu.style.left = left + 'px';
  }
  document.addEventListener('pointerdown', e => {
    if (menu && !menu.contains(e.target) && !wrap.contains(e.target)) closeMenu();
  }, true);

  // ---------- Настройки ----------
  let panel = null;
  function closeSettings() {
    if (!panel) return;
    panel.remove();
    panel = null;
    if (peek) schedulePeekClose(2000);
  }
  const ctlStyle = { background: '#333', color: '#fff', border: '1px solid #555', borderRadius: '6px', padding: '5px 8px', font: 'inherit' };
  const btnStyle = bg => ({ background: bg, color: '#fff', border: '0', borderRadius: '6px', padding: '8px 12px', cursor: 'pointer', font: 'inherit' });
  function select(value, options) {
    const s = h('select', ctlStyle);
    for (const [v, t] of options) s.append(h('option', null, { value: v, textContent: t }));
    s.value = value;
    return s;
  }
  // Ползунок вкл/выкл
  function toggle(on) {
    const knob = h('span', {
      position: 'absolute', top: '2px', left: on ? '20px' : '2px', width: '18px', height: '18px',
      borderRadius: '50%', background: '#fff', transition: 'left .15s',
    });
    const sw = h('span', {
      position: 'relative', display: 'inline-block', flex: 'none', width: '40px', height: '22px', borderRadius: '11px',
      background: on ? GREEN : '#555', cursor: 'pointer', transition: 'background .15s',
    }, null, knob);
    sw.checked = on;
    sw.addEventListener('click', e => {
      e.preventDefault();
      sw.checked = !sw.checked;
      knob.style.left = sw.checked ? '20px' : '2px';
      sw.style.background = sw.checked ? GREEN : '#555';
    });
    return sw;
  }
  const row = (label, control) => h('label', { display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: '12px', margin: '10px 0' },
    null, h('span', null, { textContent: label }), control);
  const section = text => h('div', { fontSize: '12px', textTransform: 'uppercase', letterSpacing: '.05em', opacity: '.55', marginTop: '16px' }, { textContent: text });

  function openSettings() {
    closeSettings();
    clearTimeout(peekTimer);
    const q = select(cfg.quality, QUALITIES);
    const codec = select(cfg.codec, [['orig', 'Оригинал (без потерь)'], ['h264', 'Совместимый H.264 (до 1080p)']]);
    const lang = select(cfg.subLang, Object.entries(LANGS));
    const mode = select(cfg.saveMode, [['ask', 'Спрашивать каждый раз'], ['folder', 'Всегда в одну папку']]);
    const folder = h('input', { ...ctlStyle, width: '200px' }, { type: 'text', value: cfg.folder, placeholder: 'C:\\Users\\Имя\\Videos' });
    const folderRow = row('Папка', folder);
    const sync = () => (folderRow.style.display = mode.value === 'folder' ? 'flex' : 'none');
    mode.addEventListener('change', sync);
    sync();
    const swHide = toggle(cfg.hideOnWatch);
    const swFs = toggle(cfg.hideInFullscreen);

    const bSave = h('button', btnStyle(GREEN), { type: 'button', textContent: 'Сохранить', onclick: () => {
      const path = folder.value.trim();
      if (mode.value === 'folder' && !/^[a-zA-Z]:\\/.test(path)) return toast('Укажите полный путь к папке, например C:\\Users\\Имя\\Videos');
      Object.assign(cfg, {
        quality: q.value, codec: codec.value, subLang: lang.value, saveMode: mode.value, folder: path,
        hideOnWatch: swHide.checked, hideInFullscreen: swFs.checked,
      });
      peek = false;
      saveCfg();
      closeSettings();
      render();
      toast('Настройки сохранены');
    } });
    const bReset = h('button', btnStyle('#555'), { type: 'button', textContent: 'Вернуть кнопку на место', onclick: resetPos });
    const bClose = h('button', btnStyle('#555'), { type: 'button', textContent: 'Закрыть', onclick: closeSettings });

    panel = h('div', {
      position: 'fixed', inset: '0', zIndex: Z, background: 'rgba(0,0,0,.5)',
      display: 'flex', alignItems: 'center', justifyContent: 'center',
    }, { onclick: e => { if (e.target === panel) closeSettings(); } },
      h('div', {
        background: '#212121', color: '#fff', font: '14px/1.4 Roboto, Arial, sans-serif', borderRadius: '12px',
        padding: '18px 20px', width: '430px', maxHeight: '90vh', overflowY: 'auto', boxShadow: '0 8px 30px rgba(0,0,0,.6)',
      }, null,
        h('div', { fontSize: '17px', fontWeight: 'bold' }, { textContent: 'Настройки скачивания' }),
        section('Скачивание'),
        row('Качество видео (кнопка ⬇)', q),
        row('Кодек видео', codec),
        row('Язык субтитров и текста', lang),
        row('Куда сохранять', mode),
        folderRow,
        section('Кнопка'),
        row('Скрывать на длинных видео', swHide),
        row('Прятать в полноэкранном режиме', swFs),
        h('div', { display: 'flex', gap: '8px', justifyContent: 'flex-end', marginTop: '16px', flexWrap: 'wrap' }, null, bReset, bClose, bSave)));
    for (const ev of ['keydown', 'keyup', 'keypress']) panel.addEventListener(ev, e => e.stopPropagation());
    host().appendChild(panel);
  }

  // ---------- Меню Violentmonkey (запасной способ) ----------
  GM_registerMenuCommand('👁 Показать кнопку на длинных видео', () => {
    setHideOnWatch(false);
    toast('Кнопка снова всегда видна на длинных видео');
  });
  GM_registerMenuCommand('⚙ Настройки кнопки', openSettings);
  GM_registerMenuCommand('↺ Вернуть кнопку на место', resetPos);

  // Изменения настроек сразу применяются во всех открытых вкладках
  if (typeof GM_addValueChangeListener === 'function') {
    GM_addValueChangeListener('cfg', (name, oldV, newV, remote) => {
      if (!remote || !newV) return;
      Object.assign(cfg, newV);
      cfg.pos = Object.assign({}, DEFAULTS.pos, newV.pos);
      applyPos();
      render();
    });
  }

  document.addEventListener('keydown', e => { if (e.key === 'Escape') { closeMenu(); closeSettings(); } });
  document.addEventListener('fullscreenchange', render);
  addEventListener('resize', () => { applyPos(); render(); });

  // Каждые полсекунды проверяем, что всё на месте (YouTube листается без перезагрузки)
  setInterval(render, 500);
  applyPos();
  render();
})();
