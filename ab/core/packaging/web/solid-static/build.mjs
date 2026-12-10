import { createHash } from 'node:crypto';
import { mkdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

// Preserve the early fetch while allowing the browser to follow fragments as
// soon as the HTML is parsed. Even a cached entry runs after the complete root.
function scheduleClientEntry(template, assetsDir) {
  const headEnd = template.indexOf('</head>');
  const tail = template.slice(headEnd);
  if (!tail.includes('</body>')) throw new Error('Expected an HTML document body');
  const head = template.slice(0, headEnd);
  const scripts = /<script\b((?:[^'"><]|"[^"]*"|'[^']*')*)>([\s\S]*?)<\/script\s*>/gi;
  const entries = [];
  for (const match of head.matchAll(scripts)) {
    const [tag, attributes, contents] = match;
    const attrs = new Map();
    for (const [raw, name, double, single, bare] of attributes.matchAll(/\s+([^\s"'<>\/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>=]+)))?/g)) {
      attrs.set(name.toLowerCase(), { raw, value: double ?? single ?? bare ?? '' });
    }
    const src = attrs.get('src')?.value;
    const prefix = assetsDir + '/';
    if (attrs.get('type')?.value.toLowerCase() !== 'module' || !src?.startsWith(prefix)) continue;
    if (!/^index(?:-[\w.-]+)?\.m?js(?:[?#].*)?$/.test(src.slice(prefix.length))) continue;
    if (contents.trim()) throw new Error('Expected an external Vite client entry');
    const href = attrs.get('src').raw.replace(/^(\s*)src/i, '$1href');
    const fetchAttrs = ['crossorigin', 'integrity', 'nonce', 'referrerpolicy', 'fetchpriority']
      .map(name => attrs.get(name)?.raw ?? '').join('');
    entries.push({
      tag, index: match.index,
      preload: `<link rel="modulepreload"${href}${fetchAttrs}>`,
      entry: attrs.has('async') ? tag : tag.replace(/^<script\b/i, '<script async'),
    });
  }
  if (entries.length !== 1) throw new Error(`Expected one Vite index module in ${assetsDir}, found ${entries.length}`);
  const [{ tag, index, preload, entry }] = entries;
  return head.slice(0, index) + preload + head.slice(index + tag.length) + tail.replace('</body>', () => entry + '</body>');
}

/** Install Solid's event capture once per build for the site's prerendered pages. */
export async function withHydration(template, { outDir, assetsDir, script }) {
  const body = /^<script>([\s\S]+?)<\/script>/.exec(script)?.[1];
  if (!body) throw new Error('Expected a Solid hydration bootstrap script');
  if (!template.includes('</head>')) throw new Error('Expected an HTML document head');
  const segments = assetsDir.split('/');
  if (segments.shift() !== '' || segments.some(part => !/^[\w.~-]+$/.test(part) || part === '.' || part === '..')) {
    throw new Error('Expected a root-relative asset directory');
  }
  const html = scheduleClientEntry(template, assetsDir);
  const digest = createHash('sha256').update(body).digest('hex').slice(0, 16);
  const asset = `${assetsDir}/hydrate-${digest}.js`;
  await mkdir(join(outDir, assetsDir), { recursive: true });
  await writeFile(join(outDir, asset), body);
  return html.replace('</head>', `<script src="${asset}"></script></head>`);
}

/** Insert the route's trusted SSR output literally, including dollar signs in code examples. */
export function withPrerenderedApp(template, html) {
  const root = '<div id="root"></div>';
  if (!template.includes(root)) throw new Error('Expected an empty application root');
  return template.replace(root, () => `<div id="root">${html}</div>`);
}
