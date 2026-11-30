const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const swift = fs.readFileSync('Sources/App.swift', 'utf8');
const match = swift.match(/private static let pageScript = """\r?\n([\s\S]*?)\r?\n\s*"""/);
assert.ok(match, 'injected script must exist');
const source = match[1].replace(/\\\\/g, '\\');
const messages = [], forwarded = [], listeners = {};
let clock = 10000;
class MockHTMLElement {
  constructor(kind, parent=null) { this.kind=kind; this.parentElement=parent; this.focusCount=0; }
  matches(selector) {
    if (this.kind==='prompt') return selector.includes('#prompt-textarea') || selector.includes('[contenteditable="true"]');
    if (this.kind==='button') return selector.includes('button');
    return this.kind==='main' && selector.includes('main');
  }
  closest(selector) { return this.matches(selector) ? this : this.parentElement?.closest(selector) || null; }
  querySelector(selector) { return this.kind==='composer' && selector.includes('#prompt-textarea') ? editor : null; }
  contains(node) { return node===this; }
  focus() { this.focusCount++; }
  blur() {}
}
const main = new MockHTMLElement('main');
const composer = new MockHTMLElement('composer',main);
const editor = new MockHTMLElement('prompt',composer);
const button = new MockHTMLElement('button',composer);
const outsideButton = new MockHTMLElement('button',main);
const sandbox = {
  URL, Promise, Proxy, Reflect, HTMLElement: MockHTMLElement,
  location: {hostname:'chatgpt.com', pathname:'/', href:'https://chatgpt.com/'},
  navigator: {userActivation:{isActive:false}},
  performance:{now:()=>clock},
  window: {
    open(...args) { forwarded.push(args); return 'original'; },
    webkit:{messageHandlers:{chatWrapper:{postMessage:m=>messages.push(m)}}},
    getSelection:()=>'', scrollY:0
  },
  document: {readyState:'loading', activeElement:null, querySelector:()=>editor, addEventListener(){}, execCommand(){return false}},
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
  const emit = (type, target, extra={}) => (listeners[type] || []).forEach(fn=>fn({type,target,isTrusted:true,...extra}));
  let prevented = false;
  emit('pointerdown',button);
  emit('mousedown',button,{cancelable:true,preventDefault:()=>{prevented=true;}});
  assert.equal(prevented,true,'composer action should prevent default mouse focus');
  editor.focus();
  assert.equal(editor.focusCount,0,'composer action must block programmatic focus');
  emit('click',button);
  assert.equal(messages.at(-1).type,'haptic');
  emit('pointerdown',editor);
  editor.focus();
  assert.equal(editor.focusCount,1,'intentional editor touch must allow focus');
  emit('pointerdown',outsideButton);
  editor.focus();
  assert.equal(editor.focusCount,2,'unrelated button must not block focus');
  emit('pointerdown',button);
  clock+=1100;
  editor.focus();
  assert.equal(editor.focusCount,3,'focus guard must expire');
  sandbox.document.activeElement=editor;
  emit('pointerdown',button);
  editor.focus();
  assert.equal(editor.focusCount,4,'existing editing session should remain intact');
  const count=messages.length;
  emit('click',button,{isTrusted:false});
  assert.equal(messages.length,count,'synthetic taps should not create haptics');
  console.log('Download routing, copy/share, composer focus and haptic regression checks: PASS');
})().catch(error => {console.error(error); process.exitCode = 1;});
