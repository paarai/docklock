(() => {
  'use strict';

  const root = document.documentElement;
  const storageKey = 'docklock-theme';
  const media = typeof window.matchMedia === 'function'
    ? window.matchMedia('(prefers-color-scheme: dark)')
    : null;
  const validTheme = value => value === 'light' || value === 'dark';
  let preference = null;
  try {
    const stored = window.localStorage.getItem(storageKey);
    preference = validTheme(stored) ? stored : null;
  } catch (_) {
    // Storage may be unavailable; system preference and the control still work.
  }

  const systemTheme = () => media && media.matches ? 'dark' : 'light';
  const isEnglish = () => root.lang.toLowerCase().startsWith('en');

  function updateControl() {
    const button = document.getElementById('theme-toggle');
    if (!button) return;
    const dark = root.dataset.theme === 'dark';
    button.setAttribute('aria-label', isEnglish() ? 'Dark mode' : '深色模式');
    button.setAttribute('aria-pressed', String(dark));
    button.title = isEnglish()
      ? (dark ? 'Switch to light theme' : 'Switch to dark theme')
      : (dark ? '切换至浅色模式' : '切换至深色模式');
    const label = button.querySelector('[data-theme-label]');
    const icon = button.querySelector('[data-theme-icon]');
    if (label) label.textContent = isEnglish() ? (dark ? 'Dark' : 'Light') : (dark ? '深色' : '浅色');
    if (icon) icon.textContent = dark ? '☾' : '☀';
    button.hidden = false;
  }

  function apply(theme) {
    root.dataset.theme = theme;
    root.style.colorScheme = theme;
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.content = theme === 'dark' ? '#0b1812' : '#f5f8f2';
    updateControl();
  }

  // This script is loaded synchronously before the stylesheet on both pages.
  // Resolve a saved choice or system preference before any page content paints.
  apply(preference || systemTheme());

  function initialize() {
    updateControl();
    const button = document.getElementById('theme-toggle');
    if (!button) return;
    button.addEventListener('click', () => {
      preference = root.dataset.theme === 'dark' ? 'light' : 'dark';
      try { window.localStorage.setItem(storageKey, preference); } catch (_) {}
      apply(preference);
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', initialize, { once: true });
  } else {
    initialize();
  }

  function systemChanged() {
    if (!preference) apply(systemTheme());
  }
  if (media) {
    if (typeof media.addEventListener === 'function') media.addEventListener('change', systemChanged);
    else if (typeof media.addListener === 'function') media.addListener(systemChanged);
  }
  window.addEventListener('storage', event => {
    if (event.key !== storageKey && event.key !== null) return;
    preference = validTheme(event.newValue) ? event.newValue : null;
    apply(preference || systemTheme());
  });
})();
