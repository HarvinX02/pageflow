import assert from 'node:assert/strict';
import test from 'node:test';
import { chromium } from '@playwright/test';
import { mkdir, readFile } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const directory = path.dirname(fileURLToPath(import.meta.url));
const assets = path.resolve(directory, '../../PageFlow/CloudOCRWeb');

test('portable document renders formulas and tables without executing document markup', async () => {
  const script = (await readFile(path.join(assets, 'preview.js'), 'utf8')).replaceAll('</script', '<\\/script');
  const css = await readFile(path.join(assets, 'katex.css'), 'utf8');
  const markdown = '# 增强识别样本\n\n中文、数字与符号：123.45，+ − = %。\n\n'
    + '<table><tr><th>项目</th><th>金额</th></tr><tr><td>扫描样本 $a_1$</td><td>123.45</td></tr></table>\n\n'
    + '$$\\frac{1}{2} + x^2 = \\sum_{i=1}^{n} i$$\n\n'
    + '$$\\ce{2H2 + O2 -> 2H2O}$$\n\n'
    + '![](data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAIAAAABICAYAAAA+hf0SAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAGxSURBVHhe7dLhUcQwDAVhiqAOKqAPiqJFern7z2zOSSTbAu038xqQ9u2h1gygOQNozgCaM4DmDKA5A2jOAJobBvDx/fWnpmsMoDkDaM4AmjOA5gygOQNozgCS/bx/Xt5OBpCAnnp3qxlAED0xupUM4CZ6XPZWMIAb6FmzNpsBXEAPWrVZDOAkesrqzWAAJ9FDVm8GAziBnrFr2QxggJ6we5kMYIAesHuZDOAFOn6VZTGAA3T0astgAAfo4NWWwQAO0MGrLYMBADp21UUZAKBDV12UAQA6dNVFGQCgQ1ddlAEAOnTVRRkAoENXXZQB/EJHrrwoAwB06KqLMgBAh666KAMAdOiqizIAQIeuuigDAHToqosyAECHrrooAzhAx662DAZwgA5ebRkM4AAdvNoyGMALdPQqy2IAA3T83ctkAAP0gN3LZAAn0BN2LZsBnETPWL0ZDOAkesjqzWAAF9BTVm0WA7iBHjRrsxnATfSs7K1gAEH0uOhWMoAE9MS7W80AktFTR9vJAJozgOYMoDkDaM4AmjOA5oYB6H8zgOYMoDkDaM4AmjOA5gygOQNo7fF4ApHbPg2HjXtUAAAAAElFTkSuQmCC)\n\n'
    + '<img src="data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=">\n\n'
    + '<script>window.injected=true</script><img src="https://invalid.example/leak" onerror="window.injected=true">'
    + '<div style="position:fixed;inset:0" onclick="window.injected=true">普通内容</div>';
  const payload = JSON.stringify({ title: 'Preview', pages: [{ pageNumber: 1, result: { markdown, blocks: [], warnings: ['Service notice'] } }] })
    .replaceAll('<', '\\u003c').replaceAll('>', '\\u003e').replaceAll('&', '\\u0026');
  const html = `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none';script-src 'unsafe-inline';style-src 'unsafe-inline';font-src data:;img-src data:;connect-src 'none';base-uri 'none';form-action 'none'">
    <style>${css}*{box-sizing:border-box}body{margin:0;padding:18px;font:16px/1.65 sans-serif;background:white;color:#202428}h2{font-size:16px}.document-body{overflow-x:auto}table{border-collapse:collapse;max-width:100%}td,th{border:1px solid #bbc;padding:6px 10px}.katex-display{overflow-x:auto;overflow-y:hidden;padding:6px 0}</style>
    <main id="content"></main><script type="application/json" id="ocr-data">${payload}</script><script>${script}</script>`;
  const edge = 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe';
  const browser = await chromium.launch({ headless: true, ...(existsSync(edge) ? { executablePath: edge } : {}) });
  await mkdir(path.join(directory, 'test-results'), { recursive: true });
  try {
    for (const viewport of [{ width: 390, height: 844 }, { width: 844, height: 390 }]) {
      const page = await browser.newPage({ viewport, deviceScaleFactor: 1 });
      const externalRequests = [];
      page.on('request', (request) => { if (/^https?:/.test(request.url())) externalRequests.push(request.url()); });
      await page.setContent(html, { waitUntil: 'load' });
      await page.waitForFunction(() => window.pageflowPreviewReady === true);
      await page.evaluate(() => document.fonts.ready);
      assert.equal(await page.locator('table').count(), 1);
      assert.equal(await page.locator('td').count(), 2);
      assert.equal(await page.locator('.katex').count(), 3);
      assert.equal(await page.locator('.katex-error').count(), 0);
      assert.equal(await page.locator('#content img').count(), 1);
      assert.equal(await page.locator('#content img').evaluate((image) => image.complete && image.naturalWidth === 128 && image.naturalHeight === 72), true);
      assert.equal(await page.locator('.warning').innerText(), 'Service notice');
      assert.equal(await page.evaluate(() => window.injected === true), false);
      assert.equal(await page.locator('#content [onclick], #content script').count(), 0);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), true);
      assert.deepEqual(externalRequests, []);
      await page.screenshot({ path: path.join(directory, 'test-results', `preview-${viewport.width}.png`), fullPage: true });
      await page.close();
    }
  } finally { await browser.close(); }
});
