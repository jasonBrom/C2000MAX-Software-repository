// Compile with the store's pinned frontend toolchain. The LuCI document owns its global resets.
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const tooling = path.resolve(process.argv[2] || path.join(__dirname, '../official-apk-manager/ui'));
const modules = path.join(tooling, 'node_modules');
const { transform } = require(path.join(modules, 'lightningcss'));
const scratch = fs.mkdtempSync(path.join(tooling, 'uu-css-'));
try {
  fs.mkdirSync(path.join(scratch, 'files'));
  fs.copyFileSync(path.join(__dirname, 'files/settings.html'), path.join(scratch, 'files/settings.html'));
  fs.copyFileSync(path.join(__dirname, 'ui.css'), path.join(scratch, 'ui.css'));
  execFileSync(process.execPath, [
    path.join(modules, '@tailwindcss/cli/dist/index.mjs'), '-i', 'ui.css', '-o', 'compiled.css'
  ], { cwd: scratch, stdio: 'inherit' });
  const { code } = transform({
    filename: 'compiled.css', code: fs.readFileSync(path.join(scratch, 'compiled.css')), minify: true,
    visitor: { Rule: { 'layer-block'(rule) {
      const first = rule.value.rules[0]?.value?.selectors?.[0]?.[0];
      if (rule.value.name?.join('.') === 'base' && first?.type === 'universal') return [];
    } } }
  });
  fs.writeFileSync(path.join(__dirname, 'files/settings.css'), code);
} finally {
  fs.rmSync(scratch, { recursive: true, force: true });
}
