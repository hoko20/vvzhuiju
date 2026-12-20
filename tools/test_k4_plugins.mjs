// 本地冒烟：用 Node 模拟 idj1 的同步 crypto/codec + 异步 http，加载生成的 .idjplugin。
// 不是 App 运行时，只验证兼容层/脚本语法与解析链路。
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import crypto from 'node:crypto';
import { pathToFileURL } from 'node:url';

const root = path.resolve(process.argv[2] || '4k-sources');

function codecConvert(s, from, to) {
  s = String(s);
  let buf;
  if (from === 'hex') buf = Buffer.from(s.replace(/[^0-9a-fA-F]/g, ''), 'hex');
  else if (from === 'base64') buf = Buffer.from(s, 'base64');
  else buf = Buffer.from(s, 'utf8');
  if (to === 'hex') return buf.toString('hex');
  if (to === 'base64') return buf.toString('base64');
  return buf.toString('utf8');
}

function aes({ op, mode, key, keyEncoding, iv, ivEncoding, data, in: inEnc, out, padding }) {
  const k = Buffer.from(codecConvert(key, keyEncoding || 'utf8', 'hex'), 'hex');
  const ivBuf = iv ? Buffer.from(codecConvert(iv, ivEncoding || 'utf8', 'hex'), 'hex') : null;
  const input = Buffer.from(codecConvert(data, inEnc || (op === 'encrypt' ? 'utf8' : 'base64'), 'hex'), 'hex');
  const alg = `aes-${k.length * 8}-${mode || 'cbc'}`;
  const cipher = op === 'encrypt'
    ? crypto.createCipheriv(alg, k, mode === 'ecb' ? null : ivBuf)
    : crypto.createDecipheriv(alg, k, mode === 'ecb' ? null : ivBuf);
  cipher.setAutoPadding((padding || 'pkcs7') !== 'none');
  const outBuf = Buffer.concat([cipher.update(input), cipher.final()]);
  const to = out || (op === 'encrypt' ? 'base64' : 'utf8');
  return codecConvert(outBuf.toString('hex'), 'hex', to);
}

function makeHost(responses) {
  let cookie = {};
  return {
    version: '1.6.50',
    has: () => true,
    http: {
      request: async (o) => {
        const url = String(o.url || '');
        for (const [needle, body] of responses) {
          if (url.includes(needle)) {
            const payload = typeof body === 'function' ? body(o) : body;
            return { status: 200, url, headers: {}, body: o.responseType === 'base64' ? payload : payload };
          }
        }
        throw Object.assign(new Error('no mock for ' + url), { code: 'E_NETWORK' });
      },
      get: async (u, o) => makeHost(responses).http.request(Object.assign({}, o, { url: u })),
      post: async (u, b, o) => makeHost(responses).http.request(Object.assign({}, o, { url: u, method: 'POST', body: b })),
      allowed: () => true,
    },
    cookie: { get: () => '', set: (u, k, v) => { cookie[k] = v; } },
    html: { parse: () => ({ select: () => [], selectFirst: () => null, text: () => '', attr: () => '', html: () => '' }) },
    url: { resolve: (b, r) => new URL(r, b).toString(), encodeForm: () => '' },
    crypto: {
      md5: (s) => crypto.createHash('md5').update(String(s)).digest('hex'),
      sha1: (s) => crypto.createHash('sha1').update(String(s)).digest('hex'),
      sha256: (s) => crypto.createHash('sha256').update(String(s)).digest('hex'),
      sha512: (s) => crypto.createHash('sha512').update(String(s)).digest('hex'),
      hmac: (alg, key, data) => crypto.createHmac(String(alg), String(key)).update(String(data)).digest('hex'),
      aes,
      rsa: ({ publicKeyPem, data, in: inEnc, out }) => {
        const input = Buffer.from(codecConvert(String(data), inEnc || 'utf8', 'hex'), 'hex');
        const encrypted = crypto.publicEncrypt({ key: publicKeyPem, padding: crypto.constants.RSA_PKCS1_PADDING }, input);
        return codecConvert(encrypted.toString('hex'), 'hex', out || 'base64');
      },
      randomHex: (n) => crypto.randomBytes(Math.max(1, Number(n) || 8)).toString('hex'),
    },
    codec: {
      convert: codecConvert,
      base64Encode: (s, o) => codecConvert(s, (o && o.from) || 'utf8', 'base64'),
      base64Decode: (s, o) => codecConvert(s, 'base64', (o && o.to) || 'utf8'),
      hexEncode: (s, o) => codecConvert(s, (o && o.from) || 'utf8', 'hex'),
      gunzip: () => '',
      unpackPacker: () => '',
    },
    m3u8: { parse: () => ({}) },
    storage: { get: () => null, set: () => {}, remove: () => {} },
    settings: {},
    error: (code, msg) => Object.assign(new Error(msg || code), { code }),
    log: (...a) => {},
  };
}

async function load(file, responses) {
  globalThis.host = makeHost(responses);
  const bundle = JSON.parse(fs.readFileSync(file, 'utf8'));
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'k4plug-'));
  const jsFile = path.join(dir, 'main.mjs');
  fs.writeFileSync(jsFile, bundle.files['main.js']);
  const mod = await import(pathToFileURL(jsFile).href + '?t=' + Date.now());
  return { mod, manifest: bundle.manifest, bundle };
}

const guangsuList = JSON.stringify({
  code: 1,
  list: [{ vod_id: 7, vod_name: '测试剧', vod_pic: 'https://img.example.com/a.jpg', vod_remarks: '更新至2集' }],
});
const guangsuDetail = JSON.stringify({
  code: 1,
  list: [{
    vod_id: 7, vod_name: '测试剧', vod_pic: 'https://img.example.com/a.jpg',
    vod_content: '简介', vod_play_from: 'gsm3u8',
    vod_play_url: '第1集$https://cdn.example.com/1.m3u8#第2集$https://cdn.example.com/2.m3u8',
  }],
});
const yzzyXml = '<rss><list page="1"><video><id>9</id><name>XML剧</name><pic>https://img.example.com/x.jpg</pic><dl><dd flag="bfzym3u8">第1集$https://cdn.example.com/x1.m3u8</dd></dl></video></list></rss>';

let pass = 0, fail = 0;
function ok(cond, msg) {
  if (cond) { pass++; console.log('  OK', msg); }
  else { fail++; console.log('  FAIL', msg); }
}

async function testGuangsu() {
  console.log('== guangsu');
  const file = path.join(root, 'guangsu.idjplugin');
  const { mod } = await load(file, [
    ['ac=detail', guangsuDetail],
    ['ac=list', guangsuList],
  ]);
  const home = await mod.default.home({});
  ok(home.categories.length > 0, 'home categories');
  const cat = await mod.default.category({ id: home.categories[0].id, page: 1 });
  ok(cat.items.length === 1 && cat.items[0].title === '测试剧', 'category items');
  const detail = await mod.default.detail({ id: '7' });
  ok(detail.lines.length === 1 && detail.lines[0].episodes.length === 2, 'detail lines');
  const play = await mod.default.play({ id: '7', line: detail.lines[0].name, episodeId: detail.lines[0].episodes[0].id });
  ok(play.streams[0].url.includes('1.m3u8'), 'play url');
}

async function testXml() {
  console.log('== yzzyapi');
  const file = path.join(root, 'yzzyapi.idjplugin');
  const { mod } = await load(file, [
    ['ac=detail', yzzyXml],
    ['ac=list', yzzyXml],
    ['ac=videolist', yzzyXml],
  ]);
  const cat = await mod.default.category({ id: '__home', page: 1 });
  console.log('  cat=', JSON.stringify(cat).slice(0, 500));
  ok(cat.items.length === 1 && cat.items[0].title === 'XML剧', 'xml category');
  const detail = await mod.default.detail({ id: '9' });
  ok(detail.lines.length === 1 && detail.lines[0].episodes.length === 1, 'xml detail');
}


async function testZhuiju() {
  console.log('== zhuiju');
  const fx = 'C:/Users/Administrator/Downloads/4K-Zhuiju-main/code/flutter_app/test/fixtures/';
  const list = fs.readFileSync(fx + 'zhuiju_list.b64', 'utf8').trim();
  const detail = fs.readFileSync(fx + 'zhuiju_detail.b64', 'utf8').trim();
  const play = fs.readFileSync(fx + 'zhuiju_play.b64', 'utf8').trim();
  const file = path.join(root, 'zhuiju.idjplugin');
  const { mod } = await load(file, [
    ['getDetail', detail],
    ['videoUsableUrl', play],
    ['', list],
  ]);
  const home = await mod.default.home({});
  ok(home.categories.length > 0, 'zhuiju home categories');
  const cat = await mod.default.category({ id: home.categories[0].id, page: 1 });
  console.log('  zhuiju items=', cat.items.length, JSON.stringify(cat.items.slice(0, 1)).slice(0, 200));
  ok(cat.items.length > 0, 'zhuiju list parses');
  try {
    const det = await mod.default.detail({ id: cat.items[0].id });
    console.log('  zhuiju detail lines=', det.lines.length, det.lines[0] && det.lines[0].episodes.length);
    ok(det.lines.length > 0, 'zhuiju detail parses');
    if (det.lines.length && det.lines[0].episodes.length) {
      const pl = await mod.default.play({ id: cat.items[0].id, line: det.lines[0].name, episodeId: det.lines[0].episodes[0].id });
      console.log('  zhuiju play=', JSON.stringify(pl).slice(0, 200));
      ok(pl.streams.length > 0, 'zhuiju play parses');
    }
  } catch (e) { console.log('  zhuiju detail/play error:', e.message); }
}
async function main() {
  const files = fs.readdirSync(root).filter((f) => f.endsWith('.idjplugin'));
  console.log('plugins', files.length);
  for (const f of files) {
    const b = JSON.parse(fs.readFileSync(path.join(root, f), 'utf8'));
    ok(b.manifest && b.files && b.files['main.js'], f + ' bundle');
    const m = b.manifest;
    ok(/^[a-z0-9]+(\.[a-z0-9-]+){2,}$/.test(m.id), f + ' id');
    ok(m.permissions.http.length > 0, f + ' permissions');
    ok(m.integrity && m.integrity.files['main.js'].startsWith('sha256-'), f + ' integrity');
  }
  await testGuangsu();
  await testXml();
  await testZhuiju();
  console.log(`\npass ${pass}, fail ${fail}`);
  if (fail) process.exit(1);
}

main().catch((e) => { console.error(e); process.exit(1); });