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
const releaseURL = 'https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/tag/v1.3.0';
class MockAnchor extends MockHTMLElement {
  constructor(href, download=false) { super('anchor',main); this.href=href; this.download=download; }
  matches(selector) { return selector.includes('a[href]'); }
  hasAttribute(name) { return name==='download' && this.download; }
}
class MockImage extends MockHTMLElement {
  constructor(src, parent=main) {
    super('image',parent); this.src=src; this.currentSrc=src;
    this.complete=true; this.naturalWidth=512; this.naturalHeight=512;
    this.isConnected=true; this.fallbackClicks=0;
  }
  matches(selector) { return selector==='img'; }
  getBoundingClientRect() { return {width:256,height:256}; }
  click() { this.fallbackClicks++; }
}
const png64='iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aS1sAAAAASUVORK5CYII=';
let imageFetchFails=false;
let fetchCalls=0;
class MockFileReader {
  readAsDataURL() { this.result='data:image/png;base64,'+png64; this.onload(); }
}
const sandbox = {
  URL, Promise, Proxy, Reflect, HTMLElement: MockHTMLElement, AbortController,
  FileReader:MockFileReader,
  fetch:async(url,options)=>{
    fetchCalls++;
    assert.equal(options.credentials,'same-origin');
    if(imageFetchFails) throw new Error('blocked by CORS');
    return {ok:true,headers:{get:()=>null},blob:async()=>({type:'image/png',size:68})};
  },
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
  for(const url of ['https://github.com/example/repo/blob/main/report.pdf','https://github.com/example/repo/releases/latest','https://example.com/',releaseURL]) {
    assert.equal(open(url),null);
    assert.equal(messages.at(-1).type,'openURL');
    assert.equal(messages.at(-1).url,url);
  }
  assert.equal(open(new URL(releaseURL)),null);
  assert.equal(messages.at(-1).url,releaseURL);
  assert.equal(open('https://chatgpt.com/c/example'),'original');
  assert.equal(open('javascript:alert(1)'),'original');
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
  const click = (target,extra={}) => {
    const event={type:'click',target,isTrusted:true,button:0,defaultPrevented:false,stopped:false,
      preventDefault(){this.defaultPrevented=true;},stopImmediatePropagation(){this.stopped=true;},...extra};
    for(const handler of listeners.click){handler(event); if(event.stopped) break;}
    return event;
  };
  let event=click(new MockAnchor(releaseURL));
  assert.equal(event.defaultPrevented,true);
  assert.equal(messages.at(-1).type,'openURL');
  assert.equal(messages.at(-1).url,releaseURL);
  event=click(new MockAnchor(asset));
  assert.equal(event.defaultPrevented,true);
  assert.equal(messages.at(-1).type,'download');
  assert.equal(click(new MockAnchor(asset,true)).defaultPrevented,false,'download attribute preserved');
  assert.equal(click(new MockAnchor(releaseURL),{isTrusted:false}).defaultPrevented,false);
  assert.equal(click(new MockAnchor('https://chatgpt.com/c/example')).defaultPrevented,false);
  assert.equal(click(new MockAnchor(releaseURL),{ctrlKey:true}).defaultPrevented,false);
  const image=new MockImage('https://chatgpt.com/backend-api/estuary/content?id=example');
  assert.equal(click(image).defaultPrevented,true);
  assert.equal(messages.at(-1).type,'imageLoading');
  await new Promise(resolve=>setTimeout(resolve,0));
  assert.equal(messages.at(-1).type,'imagePreview');
  assert.equal(messages.at(-1).base64,png64);
  assert.equal(image.fallbackClicks,0);
  imageFetchFails=true;
  const blocked=new MockImage('https://example.com/image.png');
  assert.equal(click(blocked).defaultPrevented,true);
  await new Promise(resolve=>setTimeout(resolve,0));
  assert.equal(messages.at(-1).type,'imageFailed');
  assert.equal(blocked.fallbackClicks,1);
  const small=new MockImage('https://example.com/avatar.png');
  small.naturalWidth=32;
  assert.equal(click(small).defaultPrevented,false);
  const linked=new MockImage('https://example.com/thumbnail.png',new MockAnchor(releaseURL));
  assert.equal(click(linked).defaultPrevented,true);
  assert.equal(messages.at(-1).type,'openURL');
  assert.equal(fetchCalls,2);
  console.log('Download, external link, native image bridge, fallback, copy/share, composer focus and haptic regression checks: PASS');
})().catch(error => {console.error(error); process.exitCode = 1;});
