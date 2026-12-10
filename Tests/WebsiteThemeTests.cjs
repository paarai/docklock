'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const source = fs.readFileSync(path.join(__dirname, '../site/app.js'), 'utf8');

function boot({ lang = 'en', stored = {}, systemDark = false, blockedStorage = false, loading = false, legacyMedia = false, noMedia = false } = {}) {
  const events = {};
  const docEvents = {};
  const buttonEvents = {};
  const label = { textContent: '' };
  const icon = { textContent: '' };
  const button = {
    hidden: true, attrs: {}, title: '',
    setAttribute(name, value) { this.attrs[name] = value; },
    querySelector(selector) { return selector === '[data-theme-label]' ? label : selector === '[data-theme-icon]' ? icon : null; },
    addEventListener(name, fn) { buttonEvents[name] = fn; },
  };
  const root = { lang, dataset: {}, style: {} };
  const meta = { content: '' };
  let domReady = !loading;
  let mediaHandler;
  const media = { matches: systemDark };
  if (legacyMedia) media.addListener = fn => { mediaHandler = fn; };
  else media.addEventListener = (name, fn) => { if (name === 'change') mediaHandler = fn; };
  const document = {
    documentElement: root, readyState: loading ? 'loading' : 'complete',
    getElementById(id) { return domReady && id === 'theme-toggle' ? button : null; },
    querySelector(selector) { return selector === 'meta[name="theme-color"]' ? meta : null; },
    addEventListener(name, fn) { docEvents[name] = fn; },
  };
  const window = {
    localStorage: {
      getItem(key) { if (blockedStorage) throw new Error('blocked'); return stored[key] ?? null; },
      setItem(key, value) { if (blockedStorage) throw new Error('blocked'); stored[key] = value; },
    },
    addEventListener(name, fn) { events[name] = fn; },
  };
  if (!noMedia) window.matchMedia = () => media;
  vm.runInNewContext(source, { window, document, console });
  return {
    root, button, label, icon, meta, stored,
    click() { assert.equal(typeof buttonEvents.click, 'function'); buttonEvents.click(); },
    domReady() { domReady = true; document.readyState = 'complete'; const fn = docEvents.DOMContentLoaded; delete docEvents.DOMContentLoaded; if (fn) fn(); },
    system(dark) { media.matches = dark; if (mediaHandler) mediaHandler(); },
    storage(key, newValue) { events.storage({ key, newValue }); },
  };
}

const en = boot({ systemDark: true });
assert.equal(en.root.dataset.theme, 'dark');
assert.equal(en.root.style.colorScheme, 'dark');
assert.equal(en.button.attrs['aria-pressed'], 'true');
assert.equal(en.button.hidden, false);
assert.equal(en.label.textContent, 'Dark');
en.click();
assert.equal(en.root.dataset.theme, 'light');
assert.equal(en.button.attrs['aria-pressed'], 'false');
assert.equal(en.label.textContent, 'Light');
assert.equal(en.stored['docklock-theme'], 'light');
assert.equal(en.meta.content, '#f5f8f2');

const zh = boot({ lang: 'zh-CN', stored: en.stored, systemDark: true });
assert.equal(zh.root.dataset.theme, 'light');
assert.equal(zh.label.textContent, '浅色');
zh.click();
assert.equal(zh.root.dataset.theme, 'dark');
assert.equal(zh.label.textContent, '深色');
assert.equal(boot({ stored: zh.stored }).root.dataset.theme, 'dark');

const auto = boot();
assert.equal(auto.root.dataset.theme, 'light');
auto.system(true);
assert.equal(auto.root.dataset.theme, 'dark');
auto.click();
auto.system(true);
assert.equal(auto.root.dataset.theme, 'light', 'Explicit user preference must not be overwritten by system changes');
auto.storage('unrelated-key', 'dark');
assert.equal(auto.root.dataset.theme, 'light');
auto.storage('docklock-theme', 'dark');
assert.equal(auto.root.dataset.theme, 'dark');
auto.system(false);
auto.storage(null, null);
assert.equal(auto.root.dataset.theme, 'light');

const blocked = boot({ blockedStorage: true });
blocked.click();
assert.equal(blocked.root.dataset.theme, 'dark');
assert.equal(blocked.button.attrs['aria-pressed'], 'true');
assert.equal(boot({ stored: { 'docklock-theme': 'invalid' }, systemDark: true }).root.dataset.theme, 'dark');
assert.equal(boot({ noMedia: true }).root.dataset.theme, 'light');
const legacy = boot({ legacyMedia: true });
legacy.system(true);
assert.equal(legacy.root.dataset.theme, 'dark');

const early = boot({ loading: true, stored: { 'docklock-theme': 'dark' } });
assert.equal(early.root.dataset.theme, 'dark', 'Saved theme must apply before DOM content / stylesheet paint');
assert.equal(early.button.hidden, true);
early.domReady();
assert.equal(early.button.hidden, false);
early.click();
assert.equal(early.root.dataset.theme, 'light');
console.log('PASS: light/dark toggle, both languages, persistence, pre-paint initialization, system preference, cross-tab updates, blocked storage and legacy fallback');
