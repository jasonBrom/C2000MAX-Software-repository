// Run with Playwright available to Node: node stock-dialogs.cjs <stock /www/luci-static/nradio>
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

async function main() {
  if (!process.argv[2]) throw Error('Provide the extracted stock /www/luci-static/nradio directory.');
  const theme = path.resolve(process.argv[2]);
  const files = path.resolve(__dirname, '../../files');
  const template = fs.readFileSync(path.join(files, 'view.htm'), 'utf8')
    .replace(/<%[\s\S]*?%>/g, '').replace(/<script\b[^>]*>[\s\S]*?<\/script>/g, '')
    .replace(/<link\b[^>]*>/g, '');
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM_PATH || undefined });
  try {
    for (const [width, height] of [[320, 580], [844, 390], [1067, 706]]) {
      const page = await browser.newPage({ viewport: { width, height }, reducedMotion: 'reduce' });
      await page.setContent('<main class="main">' + template + '</main>');
      for (const sheet of ['cascade', 'main', 'nradio']) {
        await page.addStyleTag({ path: path.join(theme, 'css', sheet + '.min.css') });
      }
      await page.addStyleTag({ path: path.join(files, 'daisyui.css') });
      for (const script of ['jquery', 'main']) {
        await page.addScriptTag({ path: path.join(theme, 'js', script + '.min.js') });
      }
      const measurements = await page.evaluate(() => {
        document.querySelector('#pk-action').textContent = '安装';
        document.querySelector('#pk-action-package').textContent = 'luci-app-openclash';
        document.querySelector('#pk-failure-title').textContent = '安装预览失败';
        document.querySelector('#pk-failure-pkg').textContent = 'luci-app-openclash';
        document.querySelector('#pk-risk-source').textContent = '原厂软件源';
        document.querySelector('#pk-log').textContent = '任务完成';
        window.nradio_style_onload();
        const textBounds = element => {
          const range = document.createRange();
          range.selectNodeContents(element);
          return range.getBoundingClientRect();
        };
        return Array.from(document.querySelectorAll('#nrpackages dialog'), dialog => {
          dialog.showModal();
          const title = document.getElementById(dialog.getAttribute('aria-labelledby'));
          const box = title.parentElement.getBoundingClientRect();
          const gap = textBounds(title.nextElementSibling).top - textBounds(title).bottom;
          const wrapped = title.firstElementChild?.tagName === 'SPAN';
          dialog.close();
          return { id: dialog.id, gap, wrapped, fits: box.left >= 0 && box.right <= innerWidth + 1 };
        });
      });
      assert.equal(measurements.length, 6);
      for (const result of measurements) {
        assert.ok(result.wrapped && result.gap >= 1 && result.fits, JSON.stringify({ width, ...result }));
      }
      console.log('Stock dialog headings passed at ' + width + ' × ' + height);
      await page.close();
    }
  } finally {
    await browser.close();
  }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
