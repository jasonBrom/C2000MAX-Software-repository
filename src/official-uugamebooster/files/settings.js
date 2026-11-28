(() => {
  'use strict';
  const root = document.getElementById('uu-settings');
  for (let el = root.parentElement; el; el = el.parentElement) {
    const rgb = getComputedStyle(el).backgroundColor.match(/[\d.]+/g);
    if (!rgb || Number(rgb[3]) === 0) continue;
    root.dataset.theme = .21 * rgb[0] + .72 * rgb[1] + .07 * rgb[2] < 120 ? 'uu-dark' : 'uu-light';
    break;
  }
  const platforms = root.querySelector('#uu-platforms');
  function selectGuide(name) {
    for (const button of platforms.querySelectorAll('button')) {
      const active = button.dataset.guide === name;
      button.setAttribute('aria-pressed', String(active));
      root.querySelector('#' + button.getAttribute('aria-controls')).hidden = !active;
    }
  }
  platforms.hidden = false;
  platforms.addEventListener('click', event => {
    const button = event.target.closest('[data-guide]');
    if (button) selectGuide(button.dataset.guide);
  });
  selectGuide(/Android/i.test(navigator.userAgent) ? 'android' : 'ios');
  const form = root.querySelector('form');
  const enabled = root.querySelector('#uu-enabled');
  const core = root.querySelector('#uu-core');
  const initialCore = core.value;
  const coreNote = root.querySelector('#uu-core-note');
  core.addEventListener('change', () => { coreNote.hidden = core.value !== 'h3c-nx30pro'; });

  const dialog = root.querySelector('#uu-preview');
  const image = root.querySelector('#uu-full-image');
  const zoom = root.querySelector('#uu-zoom');
  const canvas = root.querySelector('#uu-canvas');
  let opener;
  function setZoom(actual) {
    image.toggleAttribute('data-zoomed', actual);
    zoom.setAttribute('aria-pressed', String(actual));
    zoom.textContent = actual ? '适应屏幕' : '原始大小';
    canvas.scrollTop = canvas.scrollLeft = 0;
  }
  for (const link of root.querySelectorAll('[data-preview]')) {
    link.addEventListener('click', event => {
      if (typeof dialog.showModal !== 'function' || event.ctrlKey || event.metaKey || event.shiftKey) return;
      event.preventDefault();
      opener = link;
      image.alt = link.querySelector('img').alt;
      image.src = link.href;
      root.querySelector('#uu-preview-title').textContent = link.dataset.preview;
      setZoom(false);
      dialog.showModal();
    });
  }
  zoom.addEventListener('click', () => setZoom(!image.hasAttribute('data-zoomed')));
  root.querySelector('#uu-dismiss').addEventListener('click', () => dialog.close());
  dialog.addEventListener('click', event => { if (event.target === dialog) dialog.close(); });
  dialog.addEventListener('close', () => { if (opener) opener.focus({preventScroll:true}); });
  form.addEventListener('change', () => {
    root.querySelector('#uu-feedback').textContent =
      enabled.checked !== enabled.defaultChecked || core.value !== initialCore ? '有未应用的更改' : '';
  });
  async function refresh() {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 8000);
    try {
      const response = await fetch(root.dataset.status, { cache: 'no-store', signal: controller.signal });
      if (!response.ok) throw new Error();
      const state = await response.json();
      for (const [id, value] of [['phase', state.phase], ['version', state.core], ['detail', state.detail]]) {
        const el = root.querySelector('#uu-' + id);
        if (el.textContent !== (value || '')) el.textContent = value || '';
      }
    } catch {
      root.querySelector('#uu-phase').textContent = '状态读取失败，正在重试';
      root.querySelector('#uu-version').textContent = '';
      root.querySelector('#uu-detail').textContent = '';
    } finally {
      clearTimeout(timer);
    }
    if (root.isConnected) setTimeout(refresh, 5000);
  }
  refresh();
})();
