import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, statSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { build, bundle, PAGES } from '../build.mjs';

const site = (path) => new URL('../' + path, import.meta.url);
const read = (path) => readFileSync(site(path), 'utf8');
const index = read('index.html');
const csp = () => /<meta http-equiv="Content-Security-Policy" content="([^"]*)">/.exec(index)[1];
const inline = (tag) => {
  const matches = [...index.matchAll(new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`, 'g'))];
  assert.equal(matches.length, 1, `one inline ${tag}`);
  return matches[0][1];
};
const hash = (text) => "'sha256-" + createHash('sha256').update(text).digest('base64') + "'";

test('index.html and the pages are what the sources build', () => {
  const built = build();
  assert.deepEqual(Object.keys(built).sort(), ['contribute.html', 'index.html']);
  for (const [name, html] of Object.entries(built)) assert.equal(read(name), html, `${name} is stale: run node site/build.mjs`);
});

test('the CSP is exactly as specified and its hashes match the inline content', () => {
  const policy = csp();
  const script = inline('script');
  const style = inline('style');
  assert.equal(policy, `default-src 'none'; script-src ${hash(script)}; style-src ${hash(style)}; img-src data:; font-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'`);
  assert.match(policy, /^default-src 'none'; script-src 'sha256-[A-Za-z0-9+/]{43}='; style-src 'sha256-[A-Za-z0-9+/]{43}='; img-src data:; font-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'$/);
  assert.ok(index.indexOf('<meta http-equiv="Content-Security-Policy"') < index.indexOf('<meta name="viewport"'), 'CSP comes first');
  assert.ok(!/<script\s/.test(index), 'no script tag with attributes');
  const links = [...index.matchAll(/<link\b[^>]*>/g)].map((m) => m[0]);
  assert.equal(links.length, 1, 'one link element, the icon');
  assert.match(links[0], /^<link rel="icon" href="data:image\/svg\+xml;base64,[A-Za-z0-9+/]+=*">$/, 'the icon is inline data');
  for (const [name] of PAGES) {
    const page = read(name + '.html');
    const pageStyle = /<style>([\s\S]*?)<\/style>/.exec(page)[1];
    assert.match(page, new RegExp(`content="default-src 'none'; style-src ${hash(pageStyle).replace(/[+/]/g, '\\$&')}; font-src data:; form-action 'none'; base-uri 'none'"`));
    assert.ok(!/<script/.test(page), name + ' has no script');
    assert.equal(pageStyle, style, name + ' shares the stylesheet');
  }
});

test('nothing external except the GitHub and App Store links', () => {
  const hosts = new Set([...index.matchAll(/https?:\/\/([A-Za-z0-9.-]+)/g)].map((m) => m[1]));
  const allowed = new Set(['hatband.link', 'github.com', 'www.linkedin.com', 'signal.me', 'calendly.com', 'apps.apple.com']);
  for (const host of hosts) assert.ok(allowed.has(host), host);
  const markup = index.replace(/<script>[\s\S]*<\/script>/, '').replace(/<style>[\s\S]*<\/style>/, '');
  const hrefs = [...markup.matchAll(/href="([^"]*)"/g)].map((m) => m[1]);
  for (const href of hrefs) {
    assert.ok(href.startsWith('/') || href.startsWith('https://github.com/davidemerson/hatband')
              || href.startsWith('data:image/svg+xml;base64,'), href);
  }
  const script = inline('script');
  for (const forbidden of ['innerHTML', 'outerHTML', 'insertAdjacentHTML', 'document.write', 'eval(', 'new Function', 'fetch(', 'XMLHttpRequest', 'WebSocket', 'sendBeacon', 'import(', 'importScripts', 'url(', '@import', 'localStorage', 'indexedDB', 'document.cookie']) {
    assert.ok(!script.includes(forbidden), forbidden);
  }
  assert.ok(!/\son[a-z]+=/.test(markup), 'no inline event handlers');
  assert.ok(!/\sstyle=/.test(markup), 'no style attributes');
  const style = inline('style');
  assert.ok(!/@import/.test(style), 'stylesheet loads nothing');
  // The typeface is carried as data rather than fetched, so every url() in
  // the stylesheet has to be one, and there must be no other kind.
  const urls = [...style.matchAll(/url\(([^)]*)\)/g)].map((m) => m[1]);
  for (const url of urls) assert.ok(url.startsWith('data:font/woff2;base64,'), url);
  assert.equal(urls.length, 2, 'the two Jost faces, latin and latin-ext');
  assert.ok(!/^\s*(import|export)\b/m.test(script), 'bundled script is a classic script');
  assert.ok(script.includes("'use strict'"));
});

test('the committed bundle runs: it renders a card from location.hash and leaves no globals', async () => {
  const { runInThisContext } = await import('node:vm');
  const { makeWindow, elements } = await import('./dom.mjs');
  const { vectors } = await import('./helpers.mjs');
  const typical = vectors.find((v) => v.name === 'typical-signed');
  const before = new Set(Object.keys(globalThis));
  globalThis.window = makeWindow({ hash: typical.url.slice(typical.url.indexOf('#')), href: typical.url });
  try {
    assert.equal(runInThisContext(inline('script'), { filename: 'index.html#script' }), undefined);
    await new Promise((resolve) => setTimeout(resolve, 50));
    const root = globalThis.window.document.getElementById('app');
    assert.equal(elements(root).find((e) => e.tagName === 'H1').textContent, 'Leopold Bloom');
    assert.equal(elements(root).find((e) => e.classList.contains('badge')).textContent, 'signature verified');
    assert.equal(globalThis.window.document.title, 'Hatband');
    assert.deepEqual(Object.keys(globalThis).filter((k) => !before.has(k)), ['window'], 'nothing leaks into the global scope');
  } finally {
    delete globalThis.window;
  }
});

test('index.html stays under 200 KB', () => {
  assert.ok(statSync(site('index.html')).size < 200 * 1024);
});

test('bundling strips module syntax and refuses leftovers', () => {
  const out = bundle('export function a() {}\nexport const b = 1;\nexport class C {}\nexport async function d() {}\n', "import { a } from './hb1.js';\nexport function e() { return a(); }\n");
  assert.ok(!/\b(import|export)\b/.test(out));
  assert.ok(out.startsWith("(() => {\n'use strict';\n"));
  assert.throws(() => bundle('export default 1;\n', ''), /module syntax/);
});

test('.well-known files', () => {
  const aasa = JSON.parse(read('.well-known/apple-app-site-association'));
  assert.deepEqual(aasa, { applinks: { details: [{ appIDs: ['TEAMID.link.hatband.ios'], components: [{ '/': '/', '#': '1*' }] }] } });
  const security = read('.well-known/security.txt');
  const field = (name) => new RegExp(`^${name}: (.*)$`, 'm').exec(security)[1];
  assert.equal(field('Contact'), 'mailto:d@nnix.com');
  // RFC 9116 §2.5.5: a security.txt past its Expires is to be ignored. Pinning
  // the string only proved someone had typed it; this fails a quarter ahead.
  const expires = field('Expires');
  assert.match(expires, /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z$/);
  const daysLeft = (Date.parse(expires) - Date.now()) / 86_400_000;
  assert.ok(daysLeft >= 90, `security.txt expires in ${Math.floor(daysLeft)} days; move Expires on`);
  assert.equal(field('Canonical'), 'https://hatband.link/.well-known/security.txt');
  assert.equal(field('Policy'), 'https://github.com/davidemerson/hatband#security');
  assert.ok(security.endsWith('\n'));
});

/* WCAG 2 relative luminance over the tokens style.css declares. --mute on
   --panel was 3.61:1, and every field label, the host beside each link and the
   unsigned badge are drawn in it. */
test('every text token clears AA on the surfaces it is drawn on', () => {
  const css = readFileSync(new URL('../src/style.css', import.meta.url), 'utf8');
  const token = (name, dark) => {
    const scope = dark ? css.slice(css.indexOf('prefers-color-scheme: dark')) : css;
    const m = new RegExp('--' + name + ':\\s*(#[0-9a-f]{6})', 'i').exec(scope);
    assert.ok(m, name + (dark ? ' (dark)' : ' (light)'));
    return m[1];
  };
  const channel = (v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
  const luminance = (hex) => {
    const n = parseInt(hex.slice(1), 16);
    const [r, g, b] = [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((c) => channel(c / 255));
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  };
  const ratio = (a, b) => {
    const [la, lb] = [luminance(a), luminance(b)];
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
  };
  for (const dark of [false, true]) {
    const where = dark ? 'dark' : 'light';
    for (const surface of ['ground', 'panel']) {
      for (const text of ['ink', 'mute']) {
        const r = ratio(token(text, dark), token(surface, dark));
        assert.ok(r >= 4.5, `${text} on ${surface} (${where}) is ${r.toFixed(2)}:1, below 4.5`);
      }
    }
  }
});
