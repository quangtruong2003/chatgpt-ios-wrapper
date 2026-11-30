const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const swift = fs.readFileSync('Sources/App.swift', 'utf8');
const match = swift.match(/private static let pageScript = """\r?\n([\s\S]*?)\r?\n\s*"""/);
assert.ok(match, 'injected script must exist');
const source = match[1].replace(/\\\\/g, '\\');
const messages = [], forwarded = [], listeners = {};
let clock = 10000;
const sandbox = {
  URL, Promise, Proxy, Reflect,
  location: {hostname:'chatgpt.com', pathname:'/', href:'https://chatgpt.com/'},
  navigator: {userActivation:{isActive:false}},
  performance:{now:()=>clock},
  window: {
    open(...args) { forwarded.push(args); return 'original'; },
    webkit:{messageHandlers:{chatWrapper:{postMessage:m=>messages.push(m)}}},
    getSelection:()=>'', scrollY:0
  },
  document: {readyState:'loading', addEventListener(){}, execCommand(){return false}},
  addEventListener(name, fn) {(listeners[name] ||= []).push(fn);},
  setTimeout, clearTimeout
};
vm.runInNewContext(source, sandbox);
const open = url => sandbox.window.open(url, '_blank');
const tap = () => listeners.click.forEach(fn => fn({isTrusted:true}));
(async () => {
  const asset = 'https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/latest/download/ChatGPTWeb-unsigned.ipa';
  assert.equal(open(asset),'original', 'unrequested popup must use original behavior');
  tap();
  assert.equal(open(asset),null);
  assert.equal(messages.at(-1).type,'download');
  assert.equal(messages.at(-1).url,asset);
  assert.equal(open('https://example.com/report.pdf?x=1'),null);
  assert.equal(open('https://chatgpt.com/backend-api/estuary/content?id=example'),null);
  assert.equal(open('https://github.com/example/repo/blob/main/report.pdf'),'original');
  assert.equal(open('https://github.com/example/repo/releases/latest'),'original');
  assert.equal(open('https://example.com/'),'original');
  assert.equal(open('blob:https://chatgpt.com/example'),'original');
  clock += 2000;
  assert.equal(open(asset),'original');
  await sandbox.navigator.clipboard.writeText('copy test');
  assert.equal(messages.at(-1).text,'copy test');
  await sandbox.navigator.share({url:'https://example.com/'});
  assert.equal(messages.at(-1).type,'share');
  console.log('Download routing, copy/share regression checks: PASS');
})().catch(error => {console.error(error); process.exitCode = 1;});
