// ==UserScript==
// @name         YT Downloader — превью
// @namespace    https://github.com/muslimusliqq-afk/yt-downloader
// @version      1.1.0
// @description  Зелёные стрелки на миниатюрах YouTube: скачать превью в максимальном качестве. Включается в меню Violentmonkey.
// @homepageURL  https://github.com/muslimusliqq-afk/yt-downloader
// @supportURL   https://github.com/muslimusliqq-afk/yt-downloader
// @updateURL    https://raw.githubusercontent.com/muslimusliqq-afk/yt-downloader/main/scripts/yt-thumbnails.user.js
// @downloadURL  https://raw.githubusercontent.com/muslimusliqq-afk/yt-downloader/main/scripts/yt-thumbnails.user.js
// @match        https://www.youtube.com/*
// @grant        GM_getValue
// @grant        GM_setValue
// @grant        GM_registerMenuCommand
// @grant        GM_unregisterMenuCommand
// @grant        GM_addValueChangeListener
// @run-at       document-idle
// @noframes
// ==/UserScript==

(function () {
  'use strict';

  // ================= НАСТРОЙКИ =================
  const OPACITY = 0.5;        // прозрачность стрелки: 0.1 … 1 (0.5 = 50%)
  const OPACITY_HOVER = 1;    // прозрачность при наведении мыши (поставьте как OPACITY, если не нужно)
  const SIZE = 24;            // размер стрелки, px
  const CORNER = 'right';     // 'right' — отсчёт от правого верхнего угла, 'left' — от левого
  const OFFSET_X = 46;        // отступ от бокового края, px (46 = левее кнопки «Смотреть позже»)
  const OFFSET_Y = 6;         // отступ от верхнего края, px
  // =============================================

  const KEY = 'enabled';
  const LOG = '[VDL-THUMB]';
  const ID_RE = /\/vi(?:_webp)?\/([\w-]{11})\//;   // номер видео в адресе картинки превью

  let enabled = !!GM_getValue(KEY, false);
  let menuId = null;
  let layer = null;
  let timer = null;
  let rafPending = false;
  const btns = new Map();     // картинка превью -> стрелка

  // ---------- Меню Violentmonkey: включить / выключить ----------
  function updateMenu() {
    if (menuId !== null) { try { GM_unregisterMenuCommand(menuId); } catch (e) {} }
    const caption = enabled ? '🟢 Скрыть стрелки на превью' : '⬇ Показать стрелки на превью';
    menuId = GM_registerMenuCommand(caption, () => setEnabled(!enabled));
  }
  function setEnabled(v) {
    GM_setValue(KEY, v);
    apply(v);
  }
  function apply(v) {
    enabled = v;
    updateMenu();
    if (v) start(); else stop();
    console.log(LOG, v ? 'стрелки включены' : 'стрелки выключены');
  }
  // Включили/выключили в другой вкладке — применяем и здесь
  GM_addValueChangeListener(KEY, (name, oldV, newV, remote) => { if (remote) apply(!!newV); });

  // ---------- Внешний вид ----------
  function addStyle() {
    if (document.getElementById('vdl-thumb-style')) return;
    const st = document.createElement('style');
    st.id = 'vdl-thumb-style';
    st.textContent = `
      #vdl-thumb-layer { position: fixed; left: 0; top: 0; width: 0; height: 0; z-index: 2147483000; pointer-events: none; }
      .vdl-thumb-btn { position: fixed; width: ${SIZE}px; height: ${SIZE}px; border-radius: 50%;
        background: #1e9e4a; display: flex; align-items: center; justify-content: center;
        cursor: pointer; pointer-events: auto; opacity: ${OPACITY};
        box-shadow: 0 1px 3px rgba(0,0,0,.45); transition: opacity .15s, transform .15s; }
      .vdl-thumb-btn:hover { opacity: ${OPACITY_HOVER}; transform: scale(1.08); }
      .vdl-thumb-btn.busy { opacity: 1; cursor: progress; animation: vdl-thumb-pulse .5s ease-in-out infinite alternate; }
      @keyframes vdl-thumb-pulse { from { transform: scale(1); } to { transform: scale(.8); } }
      .vdl-thumb-btn svg { width: 64%; height: 64%; display: block; pointer-events: none; }
    `;
    (document.head || document.documentElement).appendChild(st);
  }

  function makeBtn() {
    const b = document.createElement('div');
    b.className = 'vdl-thumb-btn';
    b.title = 'Скачать превью';
    const NS = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(NS, 'svg');
    svg.setAttribute('viewBox', '0 0 24 24');
    const path = document.createElementNS(NS, 'path');
    path.setAttribute('d', 'M11 3v11.17l-4.09-4.08L5.5 11.5 12 18l6.5-6.5-1.41-1.41L13 14.17V3h-2zM5 19h14v2H5z');
    path.setAttribute('fill', '#fff');
    svg.appendChild(path);
    b.appendChild(svg);
    b.addEventListener('click', onClick, true);
    for (const ev of ['mousedown', 'pointerdown', 'dblclick']) {
      b.addEventListener(ev, e => { e.preventDefault(); e.stopPropagation(); }, true);
    }
    return b;
  }

  // ---------- Поиск миниатюр на экране ----------
  // Видна ли точка: сверху не шапка YouTube, не меню и не другое окно
  function isVisibleAt(img, x, y) {
    let root = img;
    for (let i = 0; i < 4 && root.parentElement && root.parentElement !== document.body; i++) root = root.parentElement;
    for (const el of document.elementsFromPoint(x, y)) {
      if (layer && layer.contains(el)) continue;
      if (el === img || root.contains(el)) return true;
      if (el.tagName === 'VIDEO' || el.closest('ytd-video-preview, #video-preview, #inline-preview-player, #inline-player')) return true;
      return false;
    }
    return false;
  }

  function collect() {
    const out = [];
    const vw = window.innerWidth, vh = window.innerHeight;
    for (const img of document.querySelectorAll('img')) {
      const src = img.currentSrc || img.src || '';
      if (src.indexOf('ytimg.com') < 0) continue;
      const m = src.match(ID_RE);
      if (!m) continue;

      const r = img.getBoundingClientRect();
      if (r.width < 90 || r.height < 50) continue;
      // Обрезаем по рамке контейнера (картинка бывает чуть больше видимой области)
      let L = r.left, T = r.top, R = r.right, B = r.bottom;
      const par = img.parentElement;
      if (par) {
        const pr = par.getBoundingClientRect();
        if (pr.width > 10 && pr.height > 10) {
          const l2 = Math.max(L, pr.left), t2 = Math.max(T, pr.top), r2 = Math.min(R, pr.right), b2 = Math.min(B, pr.bottom);
          if (r2 - l2 >= 90 && b2 - t2 >= 50) { L = l2; T = t2; R = r2; B = b2; }
        }
      }

      const x = CORNER === 'left' ? L + OFFSET_X : R - OFFSET_X - SIZE;
      const y = T + OFFSET_Y;
      if (x < L || x + SIZE > R) continue;                 // миниатюра слишком узкая для такого отступа
      if (x < 0 || y < 0 || x + SIZE > vw || y + SIZE > vh) continue;
      if (out.some(o => Math.abs(o.x - x) < 6 && Math.abs(o.y - y) < 6)) continue;
      if (!isVisibleAt(img, x + SIZE / 2, y + SIZE / 2)) continue;

      const isShort = !!img.closest('a[href*="/shorts/"]') || src.indexOf('/oar') >= 0;
      out.push({ img, x, y, id: m[1], isShort, src });
    }
    return out;
  }

  function render() {
    rafPending = false;
    if (!enabled || !layer) return;
    const list = document.fullscreenElement ? [] : collect();
    const seen = new Set();
    for (const it of list) {
      let b = btns.get(it.img);
      if (!b) { b = makeBtn(); layer.appendChild(b); btns.set(it.img, b); }
      b._item = it;
      b.style.left = it.x + 'px';
      b.style.top = it.y + 'px';
      b.style.display = '';
      seen.add(it.img);
    }
    for (const [img, b] of btns) {
      if (seen.has(img)) continue;
      if (b.classList.contains('busy')) { b.style.display = 'none'; continue; }
      b.remove();
      btns.delete(img);
    }
  }

  function schedule() {
    if (rafPending) return;
    rafPending = true;
    requestAnimationFrame(render);
  }

  function start() {
    addStyle();
    if (!layer) { layer = document.createElement('div'); layer.id = 'vdl-thumb-layer'; }
    if (!layer.isConnected) document.documentElement.appendChild(layer);
    window.addEventListener('scroll', schedule, { capture: true, passive: true });
    window.addEventListener('resize', schedule, { passive: true });
    document.addEventListener('fullscreenchange', schedule);
    if (!timer) timer = setInterval(schedule, 400);
    schedule();
  }

  function stop() {
    window.removeEventListener('scroll', schedule, true);
    window.removeEventListener('resize', schedule);
    document.removeEventListener('fullscreenchange', schedule);
    if (timer) { clearInterval(timer); timer = null; }
    for (const b of btns.values()) b.remove();
    btns.clear();
    if (layer) layer.remove();
  }

  // ---------- Выбор лучшего превью ----------
  // Загружаем картинку и смотрим реальный размер (если превью нет, YouTube отдаёт заглушку 120×90)
  function probe(url) {
    return new Promise(resolve => {
      const im = new Image();
      let done = false;
      const fin = v => { if (!done) { done = true; resolve(v); } };
      im.onload = () => fin(im.naturalWidth > 120 ? { url, w: im.naturalWidth, h: im.naturalHeight } : null);
      im.onerror = () => fin(null);
      setTimeout(() => fin(null), 2500);
      im.src = url;
    });
  }

  async function pickBest(it) {
    const base = 'https://i.ytimg.com/vi/' + it.id + '/';
    const flat = ['maxresdefault.jpg', 'hq720.jpg', 'sddefault.jpg', 'hqdefault.jpg', 'mqdefault.jpg'].map(f => base + f);
    const tall = [];
    if (it.isShort) {
      tall.push(base + 'oardefault.jpg', base + 'oar2.jpg');
      if (it.src.indexOf('/oar') >= 0 && tall.indexOf(it.src) < 0) tall.push(it.src);
    }
    const res = (await Promise.all(tall.concat(flat).map(probe))).filter(Boolean);
    // Для Shorts — сначала вертикальное без полос, если его нет — любое
    const vertical = res.filter(r => r.h > r.w);
    const pool = it.isShort && vertical.length ? vertical : res;
    let best = null;
    for (const r of pool) if (!best || r.w * r.h > best.w * best.h) best = r;
    return best;
  }

  // ---------- Название и канал ----------
  function titleFromPage(img) {
    let el = img;
    for (let i = 0; i < 8; i++) {
      el = el.parentElement;
      if (!el) break;
      const t = el.querySelector('#video-title, h3 [title], h3, a[title]');
      if (t) {
        const s = (t.getAttribute('title') || t.textContent || '').trim();
        if (s) return s;
      }
    }
    return '';
  }

  async function getMeta(it) {
    const meta = { title: '', author: '' };
    try {
      const ctl = new AbortController();
      const t = setTimeout(() => ctl.abort(), 2500);
      const url = 'https://www.youtube.com/oembed?format=json&url=' +
        encodeURIComponent('https://www.youtube.com/watch?v=' + it.id);
      const r = await fetch(url, { signal: ctl.signal });
      clearTimeout(t);
      if (r.ok) {
        const j = await r.json();
        meta.title = j.title || '';
        meta.author = j.author_name || '';
      }
    } catch (e) {}
    if (!meta.title) meta.title = titleFromPage(it.img);
    return meta;
  }

  function cleanPart(s) {
    return String(s || '')
      .replace(/[|\/\\]/g, '-')
      .replace(/:/g, ' -')
      .replace(/"/g, "'")
      .replace(/[*?<>\x00-\x1f]/g, '')
      .replace(/\s+/g, ' ')
      .trim();
  }

  function makeName(meta, id) {
    const title = cleanPart(meta.title);
    const author = cleanPart(meta.author);
    let stem = author && title ? author + ' - ' + title : (title || 'youtube_' + id);
    const chars = Array.from(stem);                // не разрезаем эмодзи пополам
    if (chars.length > 110) stem = chars.slice(0, 110).join('');
    stem = stem.replace(/[.\s]+$/, '');
    return stem || 'youtube_' + id;
  }

  // ---------- Клик по стрелке ----------
  async function onClick(e) {
    e.preventDefault();
    e.stopPropagation();
    const b = e.currentTarget;
    const it = b._item;
    if (!it || b.classList.contains('busy')) return;
    b.classList.add('busy');
    try {
      const [best, meta] = await Promise.all([pickBest(it), getMeta(it)]);
      if (!best) { alert('Не удалось найти превью для этого видео.'); return; }
      const stem = makeName(meta, it.id);
      const link = 'vdlf:name=' + encodeURIComponent(stem) +
        '&u0=' + encodeURIComponent(best.url) +
        '&n0=' + encodeURIComponent(stem + '.jpg');
      console.log(LOG, 'скачать превью', it.id, best.w + '×' + best.h, best.url, '→', stem + '.jpg');
      location.href = link;
    } catch (err) {
      console.error(LOG, err);
    } finally {
      setTimeout(() => b.classList.remove('busy'), 600);
    }
  }

  // ---------- Запуск ----------
  updateMenu();
  if (enabled) start();
})();
