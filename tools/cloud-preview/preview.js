import markdownIt from 'markdown-it';
import createDOMPurify from 'dompurify';
import { katex } from '@mdit/plugin-katex';
import renderMathInElement from 'katex/contrib/auto-render';
import 'katex/contrib/mhchem';

const purifier = createDOMPurify(window);
const embeddedRaster = (value) => typeof value === 'string' && value.length <= 1_000_000
  && /^data:image\/(?:png|jpeg);base64,[A-Za-z0-9+/]+={0,2}$/.test(value);
purifier.addHook('uponSanitizeAttribute', (_node, data) => {
  if (data.attrName === 'src' && !embeddedRaster(data.attrValue)) data.keepAttr = false;
});
purifier.addHook('afterSanitizeAttributes', (node) => {
  if (node.nodeName === 'IMG' && !embeddedRaster(node.getAttribute('src'))) node.remove();
});
const markdown = markdownIt({ html: true, linkify: false, breaks: true });
markdown.use(katex, { throwOnError: false, trust: false, maxExpand: 1000, maxSize: 20 });

const safeHTML = (value) => purifier.sanitize(value, {
  ALLOWED_TAGS: ['table', 'thead', 'tbody', 'tfoot', 'tr', 'td', 'th', 'caption',
    'p', 'br', 'b', 'strong', 'i', 'em', 'sub', 'sup', 'span', 'div', 'img'],
  ALLOWED_ATTR: ['colspan', 'rowspan', 'src', 'alt'],
});
markdown.renderer.rules.html_block = (tokens, index) => safeHTML(tokens[index].content);
markdown.renderer.rules.html_inline = (tokens, index) => safeHTML(tokens[index].content);
markdown.renderer.rules.link_open = () => '<span>';
markdown.renderer.rules.link_close = () => '</span>';
markdown.renderer.rules.image = (tokens, index) => {
  const token = tokens[index];
  const source = token.attrGet('src');
  return embeddedRaster(source)
    ? `<img src="${source}" alt="${markdown.utils.escapeHtml(token.content)}">`
    : markdown.utils.escapeHtml(token.content);
};

const payload = JSON.parse(document.getElementById('ocr-data').textContent);
const root = document.getElementById('content');
document.title = payload.title;
for (const page of payload.pages) {
  const section = document.createElement('section');
  const heading = document.createElement('h2');
  heading.textContent = `第 ${page.pageNumber} 页`;
  section.append(heading);
  if (page.result.failedBlockCount > 0 || page.result.blocks.some((block) => block.status === 'failed')) {
    const warning = document.createElement('p');
    warning.className = 'warning';
    warning.textContent = '部分区域识别失败，请对照原图。';
    section.append(warning);
  }
  for (const message of page.result.warnings ?? []) {
    const warning = document.createElement('p');
    warning.className = 'warning';
    warning.textContent = message;
    section.append(warning);
  }
  const body = document.createElement('div');
  body.className = 'document-body';
  body.innerHTML = purifier.sanitize(markdown.render(page.result.markdown), {
    USE_PROFILES: { html: true, mathMl: true, svg: true },
    FORBID_TAGS: ['script', 'style', 'iframe', 'form', 'input', 'object', 'embed'],
    FORBID_ATTR: ['href', 'srcset', 'id', 'name', 'target'],
  });
  renderMathInElement(body, {
    delimiters: [
      { left: '$$', right: '$$', display: true },
      { left: '\\[', right: '\\]', display: true },
      { left: '\\(', right: '\\)', display: false },
      { left: '$', right: '$', display: false },
    ],
    ignoredClasses: ['katex', 'katex-display'],
    throwOnError: false, trust: false, maxExpand: 1000, maxSize: 20,
  });
  section.append(body);
  root.append(section);
}
window.pageflowPreviewReady = true;
