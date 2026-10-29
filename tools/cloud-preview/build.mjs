import { build } from 'esbuild';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const directory = path.dirname(fileURLToPath(import.meta.url));
const destination = path.resolve(directory, '../../PageFlow/CloudOCRWeb');
await mkdir(destination, { recursive: true });
await build({
  entryPoints: [path.join(directory, 'preview.js')],
  outfile: path.join(destination, 'preview.js'),
  bundle: true, minify: true, format: 'iife', target: 'safari17', legalComments: 'eof',
});

const katexDirectory = path.join(directory, 'node_modules/katex/dist');
const css = await readFile(path.join(katexDirectory, 'katex.min.css'), 'utf8');
const fonts = new Map();
for (const match of css.matchAll(/url\(([^)]+)\)/g)) {
  const relative = match[1].replaceAll('"', '').replaceAll("'", '');
  if (!relative.startsWith('fonts/')) throw new Error('Unexpected font reference');
  const font = await readFile(path.join(katexDirectory, relative));
  const extension = path.extname(relative).slice(1);
  fonts.set(match[0], `url(data:font/${extension};base64,${font.toString('base64')})`);
}
let portableCSS = css;
for (const [source, data] of fonts) portableCSS = portableCSS.replaceAll(source, data);
await writeFile(path.join(destination, 'katex.css'), portableCSS);

const lock = JSON.parse(await readFile(path.join(directory, 'package-lock.json'), 'utf8'));
const notices = [];
for (const [relative, metadata] of Object.entries(lock.packages)) {
  if (!relative || metadata.dev) continue;
  const packageDirectory = path.join(directory, relative);
  const manifest = JSON.parse(await readFile(path.join(packageDirectory, 'package.json'), 'utf8'));
  let license;
  for (const file of ['LICENSE', 'LICENSE.md', 'LICENSE.txt', 'LICENSE-MIT', 'LICENSE-MIT.txt', 'license', 'license.md']) {
    try { license = await readFile(path.join(packageDirectory, file), 'utf8'); break; } catch {}
  }
  if (!license) throw new Error(`Missing license for ${manifest.name}`);
  notices.push(`${manifest.name} ${manifest.version}\n${license}`);
}
await writeFile(path.join(destination, 'THIRD_PARTY_NOTICES.txt'), notices.join('\n\n----------------\n\n'));
