const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const swift = fs.readFileSync('Sources/WebScripts.swift', 'utf8');
const extractScript = name => {
  const m = swift.match(new RegExp(`static let ${name} = #"""\\r?\\n([\\s\\S]*?)\\r?\\n\\s*"""#`));
  assert.ok(m, `injected script ${name} must exist`);
  new vm.Script(m[1], { filename: `${name}.js` });
  return m[1];
};
const source = extractScript('page');
const dockGeometrySource = extractScript('dockGeometry');
const composerVisibilitySource = extractScript('composerVisibility');
assert.ok(composerVisibilitySource.includes('__nativeComposerVisibility'));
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
  URL, URLSearchParams, Promise, Proxy, Reflect, HTMLElement: MockHTMLElement, AbortController,
  FileReader:MockFileReader,
  fetch:async(url,options)=>{
    fetchCalls++;
    assert.equal(options.credentials,'same-origin');
    if(imageFetchFails) throw new Error('blocked by CORS');
    return {ok:true,headers:{get:()=>null},blob:async()=>({type:'image/png',size:68})};
  },
  location: {hostname:'chatgpt.com', pathname:'/', search:'', href:'https://chatgpt.com/'},
  history: {
    pushState(_state, _title, url) {
      if (url != null) {
        const next = new URL(String(url), sandbox.location.href);
        sandbox.location.pathname = next.pathname;
        sandbox.location.search = next.search;
        sandbox.location.href = next.href;
      }
    },
    replaceState(_state, _title, url) {
      if (url != null) {
        const next = new URL(String(url), sandbox.location.href);
        sandbox.location.pathname = next.pathname;
        sandbox.location.search = next.search;
        sandbox.location.href = next.href;
      }
    }
  },
  navigator: {userActivation:{isActive:false}},
  performance:{timeOrigin:1700000000000, now:()=>clock},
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
// Deterministic viewport timing test against the production dock bridge.
function checkComposerViewportCoalescing() {
  const code = dockGeometrySource;
  let now=0, id=0, scans=0, measureCount=0, mutationCallback, resizeCallback;
  const timers=new Map(), frames=new Map(), events={}, viewportEvents={}, reports=[];
  const viewport={width:390,height:680,scale:1,offsetTop:0,offsetLeft:0,
    addEventListener:(name,fn)=>{viewportEvents[name]=fn;},
    removeEventListener:name=>{delete viewportEvents[name];}};
  const editor={
    isConnected:true,parentElement:null,nodeType:1,contains:n=>n===editor,
    closest:()=>null,getClientRects:()=>[{}],
    getBoundingClientRect:()=>{measureCount++;return {left:20,right:370,width:350,height:60,bottom:viewport.height-20};}
  };
  const c={
    location:{hostname:'chatgpt.com'},innerWidth:390,innerHeight:680,
    performance:{now:()=>now},
    document:{querySelectorAll:()=>{scans++;return [editor];}},
    window:{visualViewport:viewport,webkit:{messageHandlers:{chatWrapper:{postMessage:p=>reports.push(p)}}}},
    MutationObserver:class{constructor(fn){mutationCallback=fn;}observe(){}disconnect(){}},
    ResizeObserver:class{constructor(fn){resizeCallback=fn;}observe(){}unobserve(){}disconnect(){}},
    addEventListener:(name,fn)=>{events[name]=fn;},removeEventListener:name=>{delete events[name];},
    requestAnimationFrame:fn=>{frames.set(++id,fn);return id;},cancelAnimationFrame:key=>frames.delete(key),
    setTimeout:(fn,ms)=>{timers.set(++id,{fn,at:now+ms});return id;},clearTimeout:key=>timers.delete(key)
  };
  const frame=()=>{const batch=Array.from(frames.values());frames.clear();batch.forEach(fn=>fn());};
  const advance=ms=>{
    const end=now+ms;
    for(;;){
      const next=Array.from(timers).filter(([,v])=>v.at<=end).sort((a,b)=>a[1].at-b[1].at)[0];
      if(!next)break;
      now=next[1].at;timers.delete(next[0]);next[1].fn();
    }
    now=end;
  };
  vm.runInNewContext(code,c);
  c.window.__nativeDockGeometry(true);
  frame();
  assert.equal(reports.length,1);
  assert.equal(scans,1);
  const paragraph={nodeType:1,matches:()=>false,querySelector:()=>null};
  for(let i=0;i<20;i++){
    mutationCallback([{type:'childList',target:editor,addedNodes:[paragraph],removedNodes:[]}]);
    resizeCallback();frame();
  }
  assert.equal(scans,1,'formatting and typing do not rediscover composer');
  assert.equal(reports.length,1,'typing sends no unchanged geometry');
  const initialMeasurements=measureCount;
  for(const height of [650,610,570,530,490,450]){
    viewport.height=height;c.innerHeight=height;
    viewportEvents.resize();events.resize();resizeCallback();
    advance(16);frame();
    assert.equal(reports.length,1,'no intermediate keyboard geometry');
  }
  assert.equal(measureCount,initialMeasurements,'no layout reads during viewport transition');
  advance(84);frame();
  assert.equal(reports.length,2,'one settled geometry correction');
  assert.equal(reports.at(-1).viewportHeight,450);
  assert.equal(scans,1,'viewport changes keep the cached editor');
  // Re-syncing while already active (e.g. after resetComposerGeometry on zoom or page finish)
  // must clear deduplication state and re-emit unchanged geometry, then resume deduping.
  c.window.__nativeDockGeometry(true);
  frame();
  assert.equal(reports.length,3,'re-sync while active re-emits unchanged geometry');
  assert.equal(reports.at(-1).viewportHeight,450);
  assert.equal(scans,2,'re-sync triggers composer rediscovery');
  resizeCallback();frame();
  assert.equal(reports.length,3,'steady-state deduplication resumes after re-sync');
  viewport.height=500;c.innerHeight=500;viewportEvents.resize();
  viewport.height=450;c.innerHeight=450;viewportEvents.resize();
  c.window.__nativeDockGeometry(true);
  frame();
  assert.equal(reports.length,3,'re-sync during viewport settle still defers emission');
  advance(100);frame();
  assert.equal(reports.length,4,'deferred re-sync still re-emits after settling to prior geometry');
  viewport.height=680;c.innerHeight=680;events.resize();
  c.window.__nativeDockGeometry(false);
  advance(1000);frame();
  assert.equal(reports.length,4,'disable cancels pending work');
  assert.equal(timers.size,0);
  assert.equal(frames.size,0);
}
checkComposerViewportCoalescing();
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
  const imageItem={types:['text/plain','image/png'],getType:async type=>{
    assert.equal(type,'image/png','image wins over text representation');
    return {size:68,type:'image/png'};
  }};
  await assert.rejects(()=>sandbox.navigator.clipboard.write([imageItem]));
  tap();
  await sandbox.navigator.clipboard.write([imageItem]);
  assert.equal(messages.at(-1).type,'copyImage');
  assert.equal(messages.at(-1).base64,png64);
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
  sandbox.document.activeElement=null;
  emit('pointerdown',button);
  const otherEditor=new MockHTMLElement('prompt',main);
  otherEditor.focus();
  assert.equal(otherEditor.focusCount,1,'guard never blocks another editor');
  emit('pointerdown',outsideButton);
  editor.focus();
  assert.equal(editor.focusCount,5,'unrelated gesture clears a pending guard');
  emit('pointerdown',button);
  emit('pointerdown',main);
  editor.focus();
  assert.equal(editor.focusCount,6,'plain transcript tap clears a pending guard');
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
  // The production paste helper must preserve text/selection and never submit.
  const paste=sandbox.window.__chatWrapper.pasteText;
  let field=editor, inputEvents=0, nativeInsert=false;
  Object.assign(editor,{
    tagName:'TEXTAREA',isContentEditable:false,value:'Hello world',selectionStart:6,selectionEnd:11,
    getAttribute:()=>null,
    setSelectionRange(start,end){this.selectionStart=start;this.selectionEnd=end;},
    setRangeText(text,start,end){this.value=this.value.slice(0,start)+text+this.value.slice(end);this.selectionStart=this.selectionEnd=start+text.length;},
    dispatchEvent(e){if(e.type==='input') inputEvents++; return true;}
  });
  sandbox.InputEvent=class{constructor(type,options){this.type=type;Object.assign(this,options);}};
  sandbox.document.querySelector=()=>field;
  sandbox.document.querySelectorAll=()=>field?[field]:[];
  sandbox.document.execCommand=(cmd,_ui,text)=>{
    if(cmd!=='insertText'||!nativeInsert)return false;
    editor.setRangeText(text,editor.selectionStart,editor.selectionEnd);
    inputEvents++;return true;
  };
  assert.equal(paste('Việt Nam'),true);
  assert.equal(editor.value,'Hello Việt Nam');
  assert.equal(inputEvents,1);
  nativeInsert=true;
  assert.equal(paste(' <tag>'),true);
  assert.equal(editor.value,'Hello Việt Nam <tag>');
  assert.equal(inputEvents,2);
  editor.readOnly=true;
  assert.equal(paste('blocked'),false);
  editor.readOnly=false;
  assert.equal(paste(''),false);
  assert.equal(paste('x'.repeat(1000001)),false);
  field=null;
  assert.equal(paste('no editor'),false);
  field=editor;
  editor.isContentEditable=true;editor.tagName='DIV';
  const end={};
  const range={startContainer:end,endContainer:end,selectNodeContents(){},collapse(){}};
  editor.contains=node=>node===end;
  sandbox.window.getSelection=()=>({rangeCount:1,getRangeAt:()=>range});
  nativeInsert=false;
  assert.equal(paste('no unsafe DOM fallback'),false);
  nativeInsert=true;
  assert.equal(paste(' plain'),true);
  assert.equal(editor.value,'Hello Việt Nam <tag> plain');
  assert.equal(listeners.scroll.length,1,'scroll bridge uses one passive listener');
  // Simulate scrolling at high frequency with deterministic timers. The
  // bridge must not allocate a new timer for each event or write duplicate offsets.
  sandbox.Element=MockHTMLElement;
  sandbox.document.querySelector=()=>main;
  Object.assign(main,{isConnected:true,scrollTop:50,scrollHeight:1000,clientHeight:200});
  const scrollTimers=[];
  sandbox.setTimeout=(fn,delay)=>{scrollTimers.push({fn,delay});return scrollTimers.length;};
  const beforeScroll=messages.filter(m=>m.type==='scroll').length;
  sandbox.location.pathname='/c/test-chat';
  emit('scroll',main);
  clock+=250;
  emit('scroll',main);
  assert.equal(scrollTimers.length,1,'one timer while scrolling');
  clock+=250;
  scrollTimers.shift().fn();
  assert.equal(scrollTimers.length,1,'wait for scroll idle');
  clock+=250;
  scrollTimers.shift().fn();
  assert.equal(messages.filter(m=>m.type==='scroll').length,beforeScroll+1);
  assert.equal(messages.at(-1).y,50);
  assert.equal(messages.at(-1).sampledAt,sandbox.performance.timeOrigin+clock);
  emit('scroll',main);
  clock+=500;
  scrollTimers.shift().fn();
  assert.equal(messages.filter(m=>m.type==='scroll').length,beforeScroll+1,'duplicate scroll offset suppressed');
  main.scrollTop=90;
  emit('scroll',main);
  sandbox.location.pathname='/c/another-chat';
  clock+=500;
  scrollTimers.shift().fn();
  assert.equal(messages.filter(m=>m.type==='scroll').length,beforeScroll+1,'stale route scroll suppressed');
  emit('scroll',main);
  clock+=500;
  scrollTimers.shift().fn();
  assert.equal(messages.at(-1).path,'/c/another-chat');
  assert.equal(messages.at(-1).y,90);

  sandbox.getComputedStyle=()=>({overflowY:'auto'});
  sandbox.document.scrollingElement=main;
  const bridge=sandbox.window.__chatWrapper;
  emit('pointerdown',main);
  bridge.restore('/c/another-chat',240);
  assert.equal(main.scrollTop,90,'user interaction takes precedence over restoration');
  sandbox.location.pathname='/c/restored-chat';
  bridge.restore('/c/another-chat',240);
  assert.equal(main.scrollTop,90,'a previous route cannot restore onto the current chat');
  main.scrollHeight=400;
  main.scrollTop=0;
  bridge.restore('/c/restored-chat',620);
  assert.equal(bridge.position(),null,'an unfinished restore does not replace the saved offset');
  emit('scroll',main);
  main.scrollHeight=1000;
  clock+=300;
  scrollTimers.shift().fn();
  assert.equal(bridge.position(),620,'restore waits for enough chat content to render');
  clock+=500;
  while(scrollTimers.length) scrollTimers.shift().fn();
  assert.equal(bridge.scrollToEdge('bottom'), true);
  assert.equal(main.scrollTop, 800, 'scrollToEdge bottom reaches scrollHeight - clientHeight');
  assert.equal(bridge.scrollToEdge('top'), true);
  assert.equal(main.scrollTop, 0, 'scrollToEdge top reaches zero');

  // Non-conversation pages retain native scrolling. No offset persistence or
  // programmatic restoration is allowed there, even if legacy data exists.
  for(const path of ['/gpts','/apps','/images','/settings','/g/g-p/project']){
    sandbox.location.pathname=path;
    main.scrollTop=133;
    bridge.restore(path,650);
    emit('scroll',main);
    assert.equal(main.scrollTop,133,'non-chat scrolling is untouched: '+path);
    assert.equal(bridge.position(),null);
    assert.equal(scrollTimers.length,0,'no scroll-save timers on non-chat routes');
  }
  // Explicit edge navigation still works without enabling restoration.
  assert.equal(bridge.scrollToEdge('bottom'),true);
  assert.equal(main.scrollTop,800);
  assert.equal(bridge.scrollToEdge('top'),true);
  assert.equal(main.scrollTop,0);
  sandbox.location.pathname='/g/g-p/c/project-chat';
  main.scrollTop=80;
  emit('scroll',main);
  clock+=500;
  scrollTimers.shift().fn();
  assert.equal(messages.at(-1).path,'/g/g-p/c/project-chat');
  assert.equal(messages.at(-1).y,80);

  // Modern column-reverse conversations persist and restore negative scrollTop offsets.
  sandbox.location.pathname='/c/reversed-chat';
  sandbox.getComputedStyle=()=>({overflowY:'auto',flexDirection:'column-reverse'});
  main.scrollHeight=400;
  main.clientHeight=200;
  main.scrollTop=-150;
  emit('scroll',main);
  clock+=500;
  scrollTimers.shift().fn();
  assert.equal(messages.at(-1).path,'/c/reversed-chat');
  assert.equal(messages.at(-1).y,-150,'negative reversed scrollTop is sent to native');
  sandbox.location.pathname='/c/reversed-restore';
  main.scrollTop=0;
  bridge.restore('/c/reversed-restore',300);
  assert.equal(bridge.position(),0,'positive offset does not apply to a column-reverse scroller');
  while(scrollTimers.length) scrollTimers.shift().fn();
  bridge.restore('/c/reversed-restore',-620);
  assert.equal(bridge.position(),null,'reversed restore waits until negative scroll extent grows');
  main.scrollHeight=1000;
  clock+=300;
  scrollTimers.shift().fn();
  assert.equal(main.scrollTop,-620,'reversed restore lands on negative scrollTop');
  assert.equal(bridge.position(),-620);
  sandbox.getComputedStyle=()=>({overflowY:'auto'});

  // Response navigation: separate panes, semantic turns and immediate jumps.
  const roleSelector='[data-message-author-role="user"]';
  const turnSelector='[data-turn="user"]';
  const mainSelector='main,[role="main"]';
  const root={scrollTop:0,scrollHeight:200,clientHeight:200};
  const scrollerFor=(height,viewport)=>({
    isConnected:true,parentElement:root,closest:()=>null,scrollTop:height-viewport,scrollHeight:height,
    clientHeight:viewport,clientTop:0,getBoundingClientRect:()=>({top:40}),
    scrollTo(options){assert.equal(options.behavior,'instant');this.scrollTop=options.top;}
  });
  const transcript=scrollerFor(3000,400), secondary=scrollerFor(1000,200);
  const mockReply=(id,y,parent=transcript,semantic=false,hidden=false,wrapper=null)=>({
    isConnected:true,parentElement:parent,
    closest(selector){
      if(selector.includes('[hidden]'))return hidden?{}:null;
      if(selector===mainSelector)return parent;
      if(selector===turnSelector)return semantic?this:wrapper;
      if(selector.includes('[data-testid'))return wrapper;
      return null;
    },
    getAttribute:attr=>attr==='data-turn-id'&&semantic?id:attr==='data-message-id'?id:null,
    getClientRects:()=>[{}],
    getBoundingClientRect:()=>({top:y-parent.scrollTop+40})
  });
  const oldest=mockReply('first',200), middle=mockReply('second',700,transcript,true), latest=mockReply('third',1400,transcript,true);
  const duplicate=mockReply('part',750,transcript,false,false,middle);
  const hiddenReply=mockReply('hidden',1600,transcript,false,true);
  const unrelated=mockReply('secondary',500,secondary,true);
  const assistant=mockReply('assistant',1800);
  assistant.closest=selector=>selector.includes('[data-message-author-role="assistant"]')?assistant:null;
  let replies=[oldest,middle,duplicate,latest,hiddenReply,unrelated,assistant];
  sandbox.document.querySelectorAll=sel=>sel.includes(turnSelector)&&sel.includes(roleSelector)?replies.filter(node=>node!==assistant):[];
  sandbox.document.scrollingElement=root;
  sandbox.getComputedStyle=()=>({overflowY:'auto',visibility:'visible',scrollPaddingTop:'12px'});
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,1388);
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,688,'consecutive tap is immediate; duplicate part skipped');
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,188);
  assert.equal(bridge.previousResponse(),'at-start');
  assert.equal(secondary.scrollTop,800,'secondary pane untouched');
  transcript.scrollTop=2600;
  emit('pointerdown',main);
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,1388,'manual scroll resets cursor');
  const newReply=mockReply('fourth',2300);
  replies=[oldest,middle,latest,newReply,unrelated];
  transcript.scrollTop=2600;
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,2288,'new reply resets cursor');
  sandbox.location.pathname='/c/other-response-chat';
  transcript.scrollTop=2600;
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,2288,'route change resets cursor');
  transcript.scrollTop=1000;
  emit('pointerdown',main);
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,688,'manual position picks nearest earlier reply');
  // Safari fallback: scrollTo silently ignores instant, direct assignment works.
  transcript.scrollTop=2600;
  transcript.scrollTo=()=>{};
  emit('pointerdown',main);
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(transcript.scrollTop,2288);
  // The current Chat/Work timeline uses only search-unit keys and
  // column-reverse. No legacy role or conversation-turn test ID exists.
  const reverse=scrollerFor(3000,400);
  reverse.scrollTop=0;
  reverse.getAttribute=attr=>attr==='data-app-action-timeline-scroll'?'':null;
  sandbox.getComputedStyle=node=>({overflowY:'auto',visibility:'visible',scrollPaddingTop:'12px',
    flexDirection:node===reverse?'column-reverse':'column'});
  const modern=(id,y,attribute)=>{
    const node=mockReply(id,y,reverse);
    node.closest=selector=>selector.includes('[hidden]')?null:
      selector.includes('['+attribute+'$=":user"]')?node:null;
    node.getAttribute=attr=>attr===attribute?id+':0:user':null;
    return node;
  };
  const modernOld=modern('old',-2200,'data-content-search-unit-key');
  const modernMiddle=modern('middle',-1400,'data-chatgpt-search-unit-key');
  const modernLatest=modern('new',-450,'data-content-search-unit-key');
  replies=[modernLatest,modernMiddle,modernOld]; // DOM order can be reversed
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(reverse.scrollTop,-462,'reverse newest uses negative coordinate');
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(reverse.scrollTop,-1412);
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(reverse.scrollTop,-2212);
  assert.equal(bridge.previousResponse(),'at-start');
  reverse.scrollTop=0;
  emit('pointerdown',main);
  assert.equal(bridge.previousResponse(),'jumped');
  assert.equal(reverse.scrollTop,-462);
  modernOld.textContent='Old prompt';
  modernMiddle.textContent='Middle prompt';
  modernLatest.textContent='Latest prompt';
  reverse.scrollTop=0;
  const list=bridge.responseList();
  assert.deepEqual(Array.from(list.items,x=>x.index),[2,1,0]);
  assert.deepEqual(Array.from(list.items,x=>x.preview),['Latest prompt','Middle prompt','Old prompt']);
  assert.equal(list.activeIndex,2,'activeIndex points to latest sent message at bottom of reversed timeline');
  assert.equal(bridge.responseText(list.ticket,1).text,'Middle prompt','responseText reads prompt without consuming ticket');
  assert.equal(bridge.responseText(list.ticket,99).status,'not-found');
  assert.equal(bridge.responseText('bad-ticket',1).status,'not-found');
  reverse.scrollTop=0;
  assert.equal(bridge.selectResponse(list.ticket,1),'jumped');
  assert.equal(reverse.scrollTop,-1412,'list selection jumps straight to middle even after responseText');
  assert.equal(bridge.selectResponse(list.ticket,0),'not-found','ticket is one-shot');
  const afterJumpList=bridge.responseList();
  assert.equal(afterJumpList.activeIndex,1,'activeIndex tracks jumped-to sent message');
  reverse.scrollTop=-2600;
  emit('pointerdown',main);
  assert.equal(bridge.responseList().activeIndex,0,'activeIndex clamps to first sent message above start');
  // Full multi-line >240-char prompt is truncated in preview but preserved verbatim in responseText.
  const longLine='A'.repeat(140)+'\n'+'B'.repeat(140);
  const preWrapChild={nodeType:3,nodeValue:longLine};
  modernMiddle.matches=sel=>sel.includes('.whitespace-pre-wrap');
  modernMiddle.childNodes=[preWrapChild];
  const longList=bridge.responseList();
  assert.equal(longList.items[1].preview.length,241,'preview truncates to 240 chars + ellipsis');
  assert.ok(longList.items[1].preview.endsWith('…'));
  const fullCopy=bridge.responseText(longList.ticket,1);
  assert.equal(fullCopy.status,'ok');
  assert.equal(fullCopy.text,longLine,'responseText preserves full length and newlines');
  // Reusing a sent prompt in composer via responseText + pasteText leaves ticket intact until cleared.
  editor.value='Draft: '; editor.isContentEditable=false; editor.tagName='TEXTAREA';
  editor.selectionStart=editor.value.length; editor.selectionEnd=editor.value.length;
  const savedQSA=sandbox.document.querySelectorAll;
  sandbox.document.querySelectorAll=()=>[editor];
  sandbox.document.activeElement=editor;
  assert.equal(bridge.pasteText(fullCopy.text),true,'reused sent prompt pastes cleanly into composer');
  assert.equal(editor.value,'Draft: '+longLine,'existing draft is preserved when inserting sent prompt');
  assert.equal(bridge.responseText(longList.ticket,1).status,'ok','ticket remains valid until dismissed/cleared');
  sandbox.document.querySelectorAll=savedQSA;
  delete modernMiddle.matches;
  delete modernMiddle.childNodes;
  // Attachment-only sent message reports empty text.
  const attachImg={nodeType:1,matches:sel=>sel.includes('img')};
  modernOld.childNodes=[attachImg];
  const attachList=bridge.responseList();
  assert.equal(bridge.responseText(attachList.ticket,0).status,'empty');
  delete modernOld.childNodes;
  const stale=bridge.responseList();
  sandbox.location.pathname='/c/different-chat';
  assert.equal(bridge.selectResponse(stale.ticket,0),'not-found','stale selection cannot scroll another chat');
  assert.equal(bridge.responseText(stale.ticket,0).status,'not-found','stale responseText rejects after route change');
  replies=[assistant];
  assert.equal(bridge.previousResponse(),'not-found','assistant-only chat has no sent messages');
  assert.equal(bridge.responseList().items.length,0);
  assert.equal(bridge.responseList().activeIndex,-1);

  // copyLatestResponse: extracts latest visible assistant reply cleanly, strips code headers/chrome
  // (including inside detached cloneNode subtrees and sibling headers before <pre>), preserves code
  // indentation, collapses prose formatting whitespace, formats tables with tabs, and cleans KaTeX.
  {
    const makeEl = (tag, {attrs={}, classes=[], children=[], parent=null, y=0, hidden=false, text='', isConnected=true} = {}) => {
      const el = {
        nodeType: 1, tagName: tag.toUpperCase(), parentElement: parent, childNodes: [], isConnected,
        get className() {
          return classes.length ? classes.join(' ') : (attrs.class || '');
        },
        get textContent() {
          return this.childNodes.map(c => c.nodeType === 3 ? (c.nodeValue || '') : c.textContent).join('');
        },
        set textContent(value) {
          const str = value == null ? '' : String(value);
          this.childNodes = str ? [{nodeType: 3, nodeValue: str}] : [];
        },
        get innerHTML() {
          const esc = s => String(s || '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
          return this.childNodes.map(c => c.nodeType === 3 ? esc(c.nodeValue) : `<${c.tagName.toLowerCase()}>${c.innerHTML}</${c.tagName.toLowerCase()}>`).join('');
        },
        get nextElementSibling() {
          if (!this.parentElement?.childNodes) return null;
          const siblings = this.parentElement.childNodes;
          for (let i = siblings.indexOf(this) + 1; i < siblings.length; i++) {
            if (siblings[i].nodeType === 1) return siblings[i];
          }
          return null;
        },
        get previousElementSibling() {
          if (!this.parentElement?.childNodes) return null;
          const siblings = this.parentElement.childNodes;
          for (let i = siblings.indexOf(this) - 1; i >= 0; i--) {
            if (siblings[i].nodeType === 1) return siblings[i];
          }
          return null;
        },
        getAttribute: k => Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null,
        matches(sel) {
          return sel.split(',').some(part => {
            const s = part.trim();
            if (!s) return false;
            if (s === tag) return true;
            if (s.startsWith('.') && classes.includes(s.slice(1))) return true;
            const eq = s.match(/^([a-z0-9]*)?\[([^=$*\]]+)="([^"]+)"\]$/);
            if (eq) return (!eq[1] || eq[1] === tag) && attrs[eq[2]] === eq[3];
            const ends = s.match(/^\[([^=\]]+)\$="([^"]+)"\]$/);
            if (ends) return typeof attrs[ends[1]] === 'string' && attrs[ends[1]].endsWith(ends[2]);
            const contains = s.match(/^\[([^=\]]+)\*="([^"]+)"\]$/);
            if (contains) return typeof attrs[contains[1]] === 'string' && attrs[contains[1]].includes(contains[2]);
            const bare = s.match(/^\[([^\]]+)\]$/);
            if (bare) return Object.prototype.hasOwnProperty.call(attrs, bare[1]) || (bare[1] === 'hidden' && hidden);
            return false;
          });
        },
        closest(sel) {
          for (let cur = this; cur; cur = cur.parentElement) {
            if (cur.matches?.(sel)) return cur;
          }
          return null;
        },
        querySelectorAll(sel) {
          const out = [];
          const walk = node => {
            for (const child of node.childNodes || []) {
              if (child.nodeType !== 1) continue;
              if (child.matches(sel)) out.push(child);
              walk(child);
            }
          };
          walk(this);
          return out;
        },
        querySelector(sel) { return this.querySelectorAll(sel)[0] || null; },
        contains(target) {
          for (let cur = target; cur; cur = cur.parentElement) if (cur === this) return true;
          return false;
        },
        getClientRects: () => hidden ? [] : [{width: 300, height: 100}],
        getBoundingClientRect: () => ({top: y - (parent?.scrollTop || 0) + 40}),
        remove() {
          if (this.parentElement?.childNodes) {
            const idx = this.parentElement.childNodes.indexOf(this);
            if (idx >= 0) this.parentElement.childNodes.splice(idx, 1);
            this.parentElement = null;
            this.isConnected = false;
          }
        },
        cloneNode() {
          // Real DOM cloneNode returns a detached subtree where isConnected is false.
          const copy = makeEl(tag, {attrs: {...attrs}, classes: [...classes], y, hidden, isConnected: false});
          copy.childNodes = this.childNodes.map(c => {
            if (c.nodeType === 3) return {nodeType: 3, nodeValue: c.nodeValue};
            const cc = c.cloneNode(true);
            cc.parentElement = copy;
            return cc;
          });
          return copy;
        }
      };
      if (text) el.childNodes.push({nodeType: 3, nodeValue: text});
      for (const c of children) {
        if (c.nodeType === 1) c.parentElement = el;
        el.childNodes.push(c);
      }
      return el;
    };
    const txt = s => ({nodeType: 3, nodeValue: s});
    const chatPane = scrollerFor(2000, 400);
    chatPane.matches = sel => sel.includes('main');
    const olderReply = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 200,
      children: [makeEl('p', {text: 'First answer'})]
    });
    const katex = makeEl('span', {
      classes: ['katex'],
      children: [
        makeEl('span', {
          classes: ['katex-mathml'],
          children: [makeEl('math', {
            children: [
              makeEl('mrow', {text: 'E=mc2'}),
              makeEl('annotation', {attrs: {encoding: 'application/x-tex'}, text: 'E = mc^2'})
            ]
          })]
        }),
        makeEl('span', {classes: ['katex-html'], attrs: {'aria-hidden': 'true'}, text: 'E = mc2'})
      ]
    });
    const table = makeEl('table', {
      children: [
        makeEl('tr', {children: [makeEl('th', {text: 'Model'}), makeEl('th', {text: 'Speed'})]}),
        makeEl('tr', {children: [makeEl('td', {text: 'GPT'}), makeEl('td', {text: 'Fast'})]})
      ]
    });
    const latestMarkdown = makeEl('div', {
      attrs: {'data-assistant-markdown': ''},
      children: [
        txt('\n  '),
        makeEl('p', {children: [txt('\n    Summary   line '), katex, txt('\n  ')]}),
        txt('\n  '),
        table,
        txt('\n  '),
        makeEl('pre', {
          children: [
            txt('\n    '),
            makeEl('div', {children: [makeEl('span', {text: 'swift'}), makeEl('button', {text: 'Copy code'})]}),
            txt('\n    '),
            makeEl('div', {children: [makeEl('code', {children: [txt('func hi() {\n    return 1\n}')]})]}),
            txt('\n  ')
          ]
        }),
        makeEl('div', {
          children: [
            makeEl('div', {children: [makeEl('span', {text: 'python'}), makeEl('button', {text: 'Copy'})]}),
            makeEl('div', {children: [makeEl('pre', {children: [makeEl('code', {children: [txt('print(42)')]})]})]})
          ]
        }),
        makeEl('p', {text: 'Closing note'})
      ]
    });
    const latestTurn = makeEl('div', {
      attrs: {'data-turn-key': 'a2'}, parent: chatPane, y: 900,
      children: [
        makeEl('h4', {attrs: {'data-conversation-role': 'assistant'}, classes: ['sr-only'], text: 'ChatGPT said'}),
        latestMarkdown,
        makeEl('div', {attrs: {'data-testid': 'processing-duration'}, text: 'Thought for 4s'}),
        makeEl('button', {text: 'Copy'})
      ]
    });
    const emptyTrailing = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1400,
      children: [makeEl('button', {text: 'Regenerate'})]
    });
    const hiddenAssistant = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1600, hidden: true,
      children: [makeEl('p', {text: 'Hidden answer'})]
    });
    sandbox.getComputedStyle = el => ({
      overflowY: 'auto', visibility: 'visible', scrollPaddingTop: '12px',
      // Simulate CSS inheritance of white-space: pre inside <pre> descendants
      // and WebKit's MathML Core UA rule (`semantics > :not(:first-child) { display: none }`).
      display: el?.tagName === 'ANNOTATION' ? 'none' : 'block',
      whiteSpace: el?.closest?.('pre') ? 'pre' : 'normal'
    });
    const allAssistants = [olderReply, latestTurn.childNodes[0], latestMarkdown, emptyTrailing, hiddenAssistant];
    sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? allAssistants : [];
    const copied = bridge.copyLatestResponse();
    assert.equal(copied.status, 'ok');
    assert.equal(copied.text, 'Summary line E = mc^2\nModel\tSpeed\nGPT\tFast\nfunc hi() {\n    return 1\n}\nprint(42)\nClosing note');
    assert.ok(!copied.text.includes('ChatGPT said'), 'attribution heading stripped');
    assert.ok(!copied.text.includes('Copy code'), 'code header button stripped');
    assert.ok(!copied.text.includes('swift'), 'in-pre code header language label stripped');
    assert.ok(!copied.text.includes('python'), 'sibling code header language label stripped');
    assert.ok(!copied.text.includes('Thought for 4s'), 'processing status stripped');
    assert.ok(!copied.text.includes('E=mc2'), 'KaTeX mathml fallback not duplicated');
    assert.ok(copied.html.includes('<code>func hi() {\n    return 1\n}</code>'), 'rich HTML preserves code block');
    assert.ok(copied.html.includes('E = mc^2'), 'rich HTML preserves clean KaTeX TeX text');
    assert.ok(!copied.html.includes('E=mc2'), 'rich HTML strips duplicated KaTeX mathml fallback');
    assert.ok(!copied.html.includes('E = mc2'), 'rich HTML strips aria-hidden katex-html');
    assert.ok(!copied.html.includes('Copy code'), 'rich HTML strips code header button');
    assert.ok(!copied.html.includes('swift'), 'rich HTML strips in-pre language label even on detached cloneNode');
    assert.ok(!copied.html.includes('python'), 'rich HTML strips sibling code header language label');
    assert.equal(latestTurn.querySelectorAll('button').length, 3, 'live DOM buttons remain untouched');
    assert.ok(latestTurn.querySelector('.katex-html'), 'live DOM KaTeX markup remains untouched');
    // KaTeX TeX containing HTML special characters (<, >, &) is escaped safely in rich HTML.
    const katexInequality = makeEl('span', {
      classes: ['katex'],
      children: [
        makeEl('span', {
          classes: ['katex-mathml'],
          children: [makeEl('math', {
            children: [
              makeEl('mrow', {text: 'a<b'}),
              makeEl('annotation', {attrs: {encoding: 'application/x-tex'}, text: ' a < b & c > 0 '})
            ]
          })]
        }),
        makeEl('span', {classes: ['katex-html'], attrs: {'aria-hidden': 'true'}, text: 'a < b'})
      ]
    });
    const mathTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1200,
      children: [makeEl('p', {children: [txt('Check '), katexInequality]})]
    });
    sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? [mathTurn] : [];
    const mathCopy = bridge.copyLatestResponse();
    assert.equal(mathCopy.status, 'ok');
    assert.equal(mathCopy.text, 'Check a < b & c > 0');
    assert.ok(mathCopy.html.includes('a &lt; b &amp; c &gt; 0'), 'rich HTML safely escapes KaTeX TeX text');
    assert.ok(!mathCopy.html.includes('a&lt;b'), 'rich HTML strips mathml fallback for inequality');
    // KaTeX without annotation keeps mathml while stripping aria-hidden katex-html.
    const katexNoAnnotation = makeEl('span', {
      classes: ['katex'],
      children: [
        makeEl('span', {classes: ['katex-mathml'], children: [makeEl('math', {text: 'x+y'})]}),
        makeEl('span', {classes: ['katex-html'], attrs: {'aria-hidden': 'true'}, text: 'x + y'})
      ]
    });
    const fallbackMathTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1200,
      children: [makeEl('p', {children: [katexNoAnnotation]})]
    });
    sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? [fallbackMathTurn] : [];
    const fallbackMathCopy = bridge.copyLatestResponse();
    assert.equal(fallbackMathCopy.status, 'ok');
    assert.equal(fallbackMathCopy.text, 'x+y');
    assert.ok(fallbackMathCopy.html.includes('x+y') && !fallbackMathCopy.html.includes('x + y'), 'fallback KaTeX keeps mathml without duplicating aria-hidden katex-html');
    // Lists (unordered, ordered with start, loose <p> items, nested indentation, empty chrome-only <li>) and <hr>.
    const listTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1200,
      children: [
        makeEl('div', {
          attrs: {'data-assistant-markdown': ''},
          children: [
            makeEl('ul', {
              children: [
                makeEl('li', {children: [txt('\n  '), makeEl('p', {text: 'First point'}), makeEl('p', {text: 'More detail'})]}),
                makeEl('li', {children: [
                  txt('Parent'),
                  makeEl('ul', {children: [makeEl('li', {text: 'Child A'}), makeEl('li', {text: 'Child B'})]})
                ]}),
                makeEl('li', {children: [makeEl('button', {text: 'Copy'})]})
              ]
            }),
            makeEl('hr'),
            makeEl('ol', {
              attrs: {start: '3'},
              children: [
                makeEl('li', {children: [makeEl('button', {text: 'Hidden action'})]}),
                makeEl('li', {text: 'Third step'}),
                makeEl('li', {text: 'Fourth step'})
              ]
            })
          ]
        })
      ]
    });
    sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? [listTurn] : [];
    const listCopy = bridge.copyLatestResponse();
    assert.equal(listCopy.status, 'ok');
    assert.equal(listCopy.text, '- First point\nMore detail\n- Parent\n  - Child A\n  - Child B\n---\n3. Third step\n4. Fourth step');
    // Edge cases: chrome-only nested block inside <li>, nested list as first child of <li>, <li value="N">, chrome-only <p> before real <p>.
    const edgeListTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1200,
      children: [
        makeEl('div', {
          attrs: {'data-assistant-markdown': ''},
          children: [
            makeEl('ol', {
              children: [
                makeEl('li', {children: [makeEl('div', {children: [makeEl('button', {text: 'Copy'})]})]}),
                makeEl('li', {text: 'One'}),
                makeEl('li', {attrs: {value: '5'}, text: 'Five'}),
                makeEl('li', {text: 'Six'})
              ]
            }),
            makeEl('ul', {
              children: [
                makeEl('li', {children: [makeEl('ul', {children: [makeEl('li', {text: 'Sub A'}), makeEl('li', {text: 'Sub B'})]})]}),
                makeEl('li', {children: [makeEl('p', {children: [makeEl('button', {text: 'Action'})]}), makeEl('p', {text: 'Clean'})]})
              ]
            })
          ]
        })
      ]
    });
    sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? [edgeListTurn] : [];
    const edgeListCopy = bridge.copyLatestResponse();
    assert.equal(edgeListCopy.status, 'ok');
    assert.equal(edgeListCopy.text, '1. One\n5. Five\n6. Six\n  - Sub A\n  - Sub B\n- Clean');
    // Regression: empty leading/middle table cells preserve column alignment, hidden ancestor markdown
    // and CSS display:none elements are excluded from both plain text and rich HTML, prose callouts
    // before mixed prose+<pre> sections are preserved, long (>48-char) code headers are stripped,
    // and multibyte UTF-8 text is truncated strictly within the 1,000,000-byte Swift boundary.
    const emptyCellTable = makeEl('table', {
      children: [
        makeEl('tr', {children: [makeEl('th', {text: 'A'}), makeEl('th', {text: 'B'}), makeEl('th', {text: 'C'})]}),
        makeEl('tr', {children: [makeEl('td', {text: '1'}), makeEl('td'), makeEl('td', {text: '3'})]}),
        makeEl('tr', {children: [makeEl('td'), makeEl('td', {text: '2'}), makeEl('td')]})
      ]
    });
    const cssHiddenNote = makeEl('p', {classes: ['collapsed-thought'], text: 'CSS hidden reasoning'});
    const cssHiddenKatex = makeEl('span', {
      classes: ['katex', 'collapsed-thought'],
      children: [makeEl('annotation', {attrs: {encoding: 'application/x-tex'}, text: 'hidden_math = 1'})]
    });
    const calloutBeforeSection = makeEl('div', {
      children: [
        makeEl('div', {children: [makeEl('span', {text: 'Tip'}), makeEl('button', {text: 'Info'})]}),
        makeEl('div', {children: [makeEl('p', {text: 'Explanation'}), makeEl('pre', {children: [makeEl('code', {text: 'x = 1'})]})]})
      ]
    });
    const longHeaderCodeBlock = makeEl('div', {
      children: [
        makeEl('div', {children: [makeEl('span', {text: 'Sources/ToolbarSettingsScreen.swift'}), makeEl('button', {text: 'Copy code'}), makeEl('button', {text: 'Edit in Canvas'})]}),
        makeEl('div', {children: [makeEl('pre', {children: [makeEl('code', {text: 'let ok = true'})]})]})
      ]
    });
    const regressionTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1200,
      children: [
        makeEl('div', {hidden: true, children: [makeEl('div', {classes: ['markdown'], children: [makeEl('p', {text: 'Hidden ancestor thought'})]})]}),
        makeEl('div', {classes: ['markdown'], children: [emptyCellTable, cssHiddenNote, cssHiddenKatex, calloutBeforeSection, longHeaderCodeBlock]})
      ]
    });
    const prevComputedStyle = sandbox.getComputedStyle;
    sandbox.getComputedStyle = el => ({
      ...prevComputedStyle(el),
      display: (el?.matches?.('.collapsed-thought') || el?.tagName === 'ANNOTATION') ? 'none' : 'block'
    });
    sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? [regressionTurn] : [];
    const regCopy = bridge.copyLatestResponse();
    assert.equal(regCopy.status, 'ok');
    assert.equal(regCopy.text, 'A\tB\tC\n1\t\t3\n\t2\nTip\nExplanation\nx = 1\nlet ok = true');
    assert.ok(!regCopy.text.includes('Hidden ancestor thought'), 'hidden ancestor markdown excluded from text');
    assert.ok(!regCopy.html.includes('Hidden ancestor thought'), 'hidden ancestor markdown excluded from HTML');
    assert.ok(!regCopy.text.includes('CSS hidden reasoning'), 'CSS display:none excluded from text');
    assert.ok(!regCopy.html.includes('CSS hidden reasoning'), 'CSS display:none excluded from HTML');
    assert.ok(!regCopy.text.includes('hidden_math'), 'CSS display:none KaTeX excluded from text');
    assert.ok(!regCopy.html.includes('hidden_math'), 'CSS display:none KaTeX excluded from HTML');
    assert.ok(regCopy.html.includes('Tip'), 'prose callout before mixed prose+<pre> preserved in HTML');
    assert.ok(!regCopy.text.includes('ToolbarSettingsScreen.swift'), 'long sibling code header stripped from text');
    assert.ok(!regCopy.html.includes('ToolbarSettingsScreen.swift'), 'long sibling code header stripped from HTML');
    assert.ok(regressionTurn.querySelector('.collapsed-thought'), 'live DOM untouched by HTML pruning');
    sandbox.getComputedStyle = prevComputedStyle;
    // Multibyte Vietnamese + emoji response strictly respects Swift's 1,000,000-byte UTF-8 budget.
    const hugeVN = 'ệ'.repeat(350000) + '🚀'.repeat(2000);
    const hugeTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 1200,
      children: [makeEl('div', {classes: ['markdown'], children: [makeEl('p', {text: hugeVN})]})]
    });
    sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? [hugeTurn] : [];
    const hugeCopy = bridge.copyLatestResponse();
    assert.equal(hugeCopy.status, 'ok');
    assert.ok(Buffer.byteLength(hugeCopy.text, 'utf8') <= 1000000, 'multibyte response stays within 1,000,000 UTF-8 bytes');
    assert.ok(Buffer.byteLength(hugeCopy.text, 'utf8') >= 999997, 'multibyte truncation preserves maximal prefix');
    assert.equal(hugeCopy.html, '', 'truncated response drops partial/mismatched HTML');
    // User-only chat returns not-found.
    sandbox.document.querySelectorAll = () => [];
    assert.equal(bridge.copyLatestResponse().status, 'not-found');
    assert.equal(bridge.exportConversation().status, 'not-found');

    // exportConversation + Markdown formatting (asMarkdown = true):
    // 1) Legacy & modern turns, .whitespace-pre-wrap user prompt (no code fences),
    //    <pre><code> fenced blocks with valid short language tags vs path/button headers,
    //    4+ backtick fences, headings, blockquotes, inline backtick code, [Attachment],
    //    and 0 querySelector calls on syntax-highlighted <span> tokens inside <pre><code>.
    let tokenQuerySelectorCalls = 0;
    const makeCodeSpan = (cls, text) => {
      const span = makeEl('span', {classes: [cls], text});
      span.querySelector = () => { tokenQuerySelectorCalls++; return null; };
      span.querySelectorAll = () => { tokenQuerySelectorCalls++; return []; };
      return span;
    };
    const u1 = makeEl('div', {
      attrs: {'data-message-author-role': 'user'}, parent: chatPane, y: 100,
      children: [makeEl('div', {
        attrs: {'data-user-message-bubble': ''}, classes: ['whitespace-pre-wrap'],
        text: 'Explain closures\nwith an example'
      })]
    });
    const fencedSwift = makeEl('pre', {
      children: [
        makeEl('div', {children: [makeEl('span', {text: 'swift'}), makeEl('button', {text: 'Copy code'})]}),
        makeEl('code', {children: [
          makeCodeSpan('hljs-keyword', 'func'), txt(' '), makeCodeSpan('hljs-title', 'hi'), txt('() {\n  return 1\n}')
        ]})
      ]
    });
    const pathHeaderPre = makeEl('div', {
      children: [
        makeEl('div', {children: [makeEl('span', {text: 'Sources/Foo.swift'}), makeEl('button', {text: 'Copy code'}), makeEl('button', {text: 'Edit in Canvas'})]}),
        makeEl('pre', {children: [makeEl('code', {children: [makeCodeSpan('hljs-keyword', 'let'), txt(' x = 2')]})]})
      ]
    });
    const nestedBacktickPre = makeEl('div', {
      children: [
        makeEl('div', {children: [makeEl('span', {text: 'markdown'}), makeEl('button', {text: 'Copy'})]}),
        makeEl('pre', {children: [makeEl('code', {text: '```js\nconsole.log(1)\n```'})]})
      ]
    });
    const buttonOnlyHeaderPre = makeEl('pre', {
      children: [
        makeEl('div', {children: [makeEl('button', {text: 'Copy code'}), makeEl('button', {text: 'Edit in Canvas'})]}),
        makeEl('code', {text: 'echo ok'})
      ]
    });
    const a1 = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 200,
      children: [makeEl('div', {
        attrs: {'data-assistant-markdown': ''},
        children: [
          makeEl('h1', {text: 'Overview'}),
          makeEl('h6', {text: 'Footnote'}),
          makeEl('blockquote', {children: [makeEl('p', {text: 'Quoted line 1'}), makeEl('p', {text: 'Quoted line 2'})]}),
          makeEl('p', {children: [txt('Use '), makeEl('code', {text: 'a`b'}), txt(' or '), makeEl('code', {text: 'plain'}), txt(' inline.')]}),
          fencedSwift,
          pathHeaderPre,
          nestedBacktickPre,
          buttonOnlyHeaderPre
        ]
      })]
    });
    const u2Attachment = makeEl('div', {
      attrs: {'data-content-search-unit-key': 'turn2:0:user'}, parent: chatPane, y: 300,
      children: [makeEl('div', {attrs: {'data-user-message-bubble': ''}, children: [makeEl('img', {attrs: {alt: 'Diagram'}})]})]
    });
    const a2Modern = makeEl('div', {
      attrs: {'data-chatgpt-search-unit-key': 'turn2:1:assistant'}, parent: chatPane, y: 400,
      children: [makeEl('div', {classes: ['markdown'], children: [makeEl('p', {text: 'Looks good!'})]})]
    });
    const chromeOnlyTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 500,
      children: [makeEl('button', {text: 'Regenerate'})]
    });

    const queryForTurns = turns => sel => {
      const out = [];
      for (const t of turns) {
        if (t.matches(sel)) out.push(t);
        out.push(...t.querySelectorAll(sel));
      }
      return out;
    };
    // Feed turns out of chronological order; exportConversation must sort ascending by y.
    const mixedTurns = [a2Modern, u2Attachment, a1, u1, chromeOnlyTurn];
    sandbox.document.querySelectorAll = queryForTurns(mixedTurns);
    const prevTitle = sandbox.document.title;
    sandbox.document.title = 'Swift Closures Guide - ChatGPT';
    const exported = bridge.exportConversation('Người dùng', 'Trợ lý');
    assert.equal(exported.status, 'ok');
    assert.equal(exported.title, 'Swift Closures Guide');
    assert.equal(exported.turnCount, 4);
    assert.equal(tokenQuerySelectorCalls, 0, '0 querySelector calls on syntax-highlighted <span> tokens inside <pre><code>');

    const expectedMarkdown = [
      '## Người dùng\n\nExplain closures\nwith an example',
      '## Trợ lý\n\n# Overview\n###### Footnote\n> Quoted line 1\n> Quoted line 2\nUse ``a`b`` or `plain` inline.\n```swift\nfunc hi() {\n  return 1\n}\n```\n```\nlet x = 2\n```\n````markdown\n```js\nconsole.log(1)\n```\n````\n```\necho ok\n```',
      '## Người dùng\n\n[Attachment]',
      '## Trợ lý\n\nLooks good!'
    ].join('\n\n---\n\n');
    assert.equal(exported.markdown, expectedMarkdown);
    assert.ok(!exported.markdown.includes('```Sources/Foo.swift'), 'path-like code header must not become language fence tag');
    assert.ok(!exported.markdown.includes('Copy code'), 'button label stripped from export');
    assert.ok(!exported.markdown.includes('Edit in Canvas'), 'canvas button label stripped from export');

    // copyLatestResponse() remains unaffected by asMarkdown headings/blockquotes/fences.
    sandbox.document.querySelectorAll = queryForTurns([a1]);
    const latestPlainCopy = bridge.copyLatestResponse();
    assert.equal(latestPlainCopy.status, 'ok');
    assert.ok(!latestPlainCopy.text.includes('# Overview'), 'copyLatestResponse does not emit Markdown heading markers');
    assert.ok(!latestPlainCopy.text.includes('> Quoted'), 'copyLatestResponse does not emit Markdown blockquote markers');
    assert.ok(!latestPlainCopy.text.includes('```swift') && !latestPlainCopy.text.includes('````markdown'), 'copyLatestResponse does not emit Markdown code fences');
    assert.equal(tokenQuerySelectorCalls, 0, 'copyLatestResponse also performs 0 querySelector calls on syntax-highlighted <span> tokens inside <pre><code>');

    // Title fallback rules: 'ChatGPT - Title' -> 'Title', 'ChatGPT' -> first prompt snippet, attachment-only -> 'ChatGPT Conversation'.
    sandbox.document.querySelectorAll = queryForTurns(mixedTurns);
    sandbox.document.title = 'ChatGPT | Prefix Title';
    const defaultLabelExport = bridge.exportConversation('', '   ');
    assert.equal(defaultLabelExport.title, 'Prefix Title');
    assert.ok(defaultLabelExport.markdown.startsWith('## You\n\n'));
    assert.ok(defaultLabelExport.markdown.includes('\n\n## ChatGPT\n\n'));
    sandbox.document.title = 'ChatGPT';
    assert.equal(bridge.exportConversation().title, 'Explain closures with an example');
    const mixedResponseList = bridge.responseList();
    assert.equal(mixedResponseList.items.length, 2, 'responseList remains unchanged on mixed legacy/modern turns');
    assert.equal(bridge.responseText(mixedResponseList.ticket, 0).text, 'Explain closures\nwith an example');
    sandbox.document.title = '';
    sandbox.document.querySelectorAll = queryForTurns([u2Attachment, a2Modern]);
    assert.equal(bridge.exportConversation().title, 'ChatGPT Conversation');

    // Chrome-only / empty turns return not-found.
    sandbox.document.querySelectorAll = queryForTurns([chromeOnlyTurn]);
    assert.equal(bridge.exportConversation().status, 'not-found');

    // Equal-y tie-breaker: works without compareDocumentPosition AND respects compareDocumentPosition when present.
    const tieA = makeEl('div', {
      attrs: {'data-message-author-role': 'user'}, parent: chatPane, y: 100,
      children: [makeEl('div', {attrs: {'data-user-message-bubble': ''}, text: 'Tie first'})]
    });
    const tieB = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 100,
      children: [makeEl('div', {classes: ['markdown'], children: [makeEl('p', {text: 'Tie second'})]})]
    });
    sandbox.document.querySelectorAll = queryForTurns([tieA, tieB]);
    const tieNoCompare = bridge.exportConversation();
    assert.equal(tieNoCompare.status, 'ok');
    assert.equal(tieNoCompare.turnCount, 2);
    // Add compareDocumentPosition indicating tieB precedes tieA in DOM order.
    tieA.compareDocumentPosition = other => (other === tieB ? 2 : 0);
    tieB.compareDocumentPosition = other => (other === tieA ? 4 : 0);
    const tieWithCompare = bridge.exportConversation();
    assert.equal(tieWithCompare.status, 'ok');
    assert.ok(tieWithCompare.markdown.indexOf('Tie second') < tieWithCompare.markdown.indexOf('Tie first'),
      'compareDocumentPosition tie-breaker orders equal-y nodes by DOM position');

    // 4,000,000-byte UTF-8 bound enforcement on exportConversation().
    const hugeExportText = 'ệ'.repeat(1_350_000) + '🚀'.repeat(5_000);
    const hugeExportTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 100,
      children: [makeEl('div', {classes: ['markdown'], children: [makeEl('p', {text: hugeExportText})]})]
    });
    sandbox.document.querySelectorAll = queryForTurns([hugeExportTurn]);
    const hugeExport = bridge.exportConversation();
    assert.equal(hugeExport.status, 'ok');
    assert.ok(Buffer.byteLength(hugeExport.markdown, 'utf8') <= 4_000_000, 'exported markdown stays within 4,000,000 UTF-8 bytes');
    assert.ok(Buffer.byteLength(hugeExport.markdown, 'utf8') >= 3_999_996, 'exported markdown preserves maximal valid UTF-8 prefix');

    // Edge cases: empty/whitespace <pre>, 5/6-backtick fences, bare <pre>, nested blockquote+<pre>,
    // XSS chrome (<script>/<style>/<svg>) stripped while literal <code> tags remain escaped, and NaN y skipped.
    const edgePreTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 100,
      children: [makeEl('div', {
        attrs: {'data-assistant-markdown': ''},
        children: [
          makeEl('script', {text: 'window.__xss=1'}),
          makeEl('style', {text: 'body{display:none}'}),
          makeEl('svg', {text: '<path/>'}),
          makeEl('pre', {children: [makeEl('div', {children: [makeEl('button', {text: 'Copy'})]}), makeEl('code', {text: ''})]}),
          makeEl('pre', {children: [makeEl('code', {text: '\n\n'})]}),
          makeEl('pre', {children: [makeEl('div', {children: [makeEl('span', {text: 'c++'}), makeEl('button', {text: 'Copy'})]}), makeEl('code', {text: '````\n5 ticks\n````'})]}),
          makeEl('pre', {children: [makeEl('code', {text: '`````'})]}),
          makeEl('pre', {text: 'bare pre'}),
          makeEl('blockquote', {children: [
            makeEl('p', {text: 'Outer'}),
            makeEl('blockquote', {children: [makeEl('p', {text: 'Inner'})]}),
            makeEl('pre', {children: [makeEl('code', {text: 'q = 1'})]})
          ]}),
          makeEl('p', {children: [txt('Literal '), makeEl('code', {text: '<script>alert(1)</script>'})]})
        ]
      })]
    });
    const nanYTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'user'}, parent: chatPane, y: NaN,
      children: [makeEl('div', {classes: ['whitespace-pre-wrap'], text: 'Invalid y'})]
    });
    sandbox.document.querySelectorAll = queryForTurns([edgePreTurn, nanYTurn]);
    const edgeExport = bridge.exportConversation();
    assert.equal(edgeExport.status, 'ok');
    assert.equal(edgeExport.turnCount, 1, 'non-finite y turn is excluded');
    assert.ok(edgeExport.markdown.includes('`````c++\n````\n5 ticks\n````\n`````'));
    assert.ok(edgeExport.markdown.includes('``````\n`````\n``````'));
    assert.ok(edgeExport.markdown.includes('```\nbare pre\n```'));
    assert.ok(edgeExport.markdown.includes('> Outer\n> > Inner\n> ```\n> q = 1\n> ```'));
    assert.ok(edgeExport.markdown.includes('Literal `<script>alert(1)</script>`'));
    assert.ok(!edgeExport.markdown.includes('window.__xss'));
    assert.ok(!edgeExport.markdown.includes('body{display:none}'));
    const edgeHtmlCopy = bridge.copyLatestResponse();
    assert.equal(edgeHtmlCopy.status, 'ok');
    assert.ok(!edgeHtmlCopy.html.includes('<script>alert(1)</script>'));
    assert.ok(edgeHtmlCopy.html.includes('&lt;script&gt;alert(1)&lt;/script&gt;'));

    // Regression & perf: <br> inside .whitespace-pre-wrap and <pre><code> preserves newlines
    // with 0 querySelector / matches('pre') calls on <span> tokens inside <pre><code>,
    // and <pre><code class="hljs language-..."> falls back to a safe language tag when no header supplied one.
    let brTokenQueryCalls = 0;
    let brTokenPreMatchesCalls = 0;
    const makeTrackedCodeSpan = (cls, text) => {
      const span = makeEl('span', {classes: [cls], text});
      const origMatches = span.matches.bind(span);
      const origClosest = span.closest.bind(span);
      let inClosest = false;
      span.closest = sel => {
        inClosest = true;
        try { return origClosest(sel); } finally { inClosest = false; }
      };
      span.matches = sel => {
        if (!inClosest && sel === 'pre') brTokenPreMatchesCalls++;
        return origMatches(sel);
      };
      span.querySelector = () => { brTokenQueryCalls++; return null; };
      span.querySelectorAll = () => { brTokenQueryCalls++; return []; };
      return span;
    };
    const brUserTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'user'}, parent: chatPane, y: 100,
      children: [makeEl('div', {
        attrs: {'data-user-message-bubble': ''}, classes: ['whitespace-pre-wrap'],
        children: [txt('Prompt line 1'), makeEl('br'), txt('Prompt line 2')]
      })]
    });
    const brAndLangAssistantTurn = makeEl('div', {
      attrs: {'data-message-author-role': 'assistant'}, parent: chatPane, y: 200,
      children: [makeEl('div', {
        attrs: {'data-assistant-markdown': ''},
        children: [
          makeEl('pre', {
            children: [makeEl('code', {
              classes: ['hljs', 'language-python'],
              children: [
                makeTrackedCodeSpan('hljs-keyword', 'def'), txt(' f():'), makeEl('br'),
                txt('    '), makeTrackedCodeSpan('hljs-keyword', 'return'), txt(' 1')
              ]
            })]
          }),
          makeEl('pre', {
            children: [makeEl('code', {
              classes: ['hljs', 'lang-c++'],
              children: [makeTrackedCodeSpan('hljs-keyword', 'int'), txt(' main() {}')]
            })]
          }),
          makeEl('pre', {
            children: [makeEl('code', {
              classes: ['language-Sources/App.swift'],
              text: 'unsafe class ignored'
            })]
          }),
          makeEl('pre', {
            children: [makeEl('code', {
              classes: ['language-..', 'lang---'],
              text: 'punctuation class ignored'
            })]
          }),
          makeEl('pre', {
            children: [makeEl('code', {
              classes: ['language-Sources/App.swift', 'language-ts'],
              text: 'const ok: number = 1'
            })]
          }),
          makeEl('pre', {
            children: [
              makeEl('div', {children: [makeEl('span', {text: 'rust'}), makeEl('button', {text: 'Copy'})]}),
              makeEl('code', {classes: ['language-plaintext'], text: 'fn main() {}'})
            ]
          }),
          makeEl('div', {
            children: [
              makeEl('div', {children: [makeEl('span', {text: 'Sources/App.swift'}), makeEl('button', {text: 'Copy code'})]}),
              makeEl('pre', {children: [makeEl('code', {classes: ['hljs', 'language-swift'], text: 'let fallbackLang = true'})]})
            ]
          })
        ]
      })]
    });
    sandbox.document.querySelectorAll = queryForTurns([brUserTurn, brAndLangAssistantTurn]);
    const brExport = bridge.exportConversation('You', 'ChatGPT');
    assert.equal(brExport.status, 'ok');
    assert.equal(brExport.turnCount, 2);
    assert.equal(brTokenQueryCalls, 0, '0 querySelector calls on <span> tokens inside <pre><code> with <br>');
    assert.equal(brTokenPreMatchesCalls, 0, '0 matches("pre") calls on <span> tokens inside <pre><code>');
    assert.ok(brExport.markdown.includes('## You\n\nPrompt line 1\nPrompt line 2'), '<br> inside .whitespace-pre-wrap preserves newline in export');
    assert.ok(brExport.markdown.includes('```python\ndef f():\n    return 1\n```'), '<br> inside <pre><code> preserves newline and extracts language-python class');
    assert.ok(brExport.markdown.includes('```c++\nint main() {}\n```'), 'lang-c++ class extracts full c++ tag');
    assert.ok(brExport.markdown.includes('```\nunsafe class ignored\n```'), 'unsafe path-like language class is rejected');
    assert.ok(brExport.markdown.includes('```\npunctuation class ignored\n```'), 'non-alphanumeric leading language classes are rejected');
    assert.ok(brExport.markdown.includes('```ts\nconst ok: number = 1\n```'), 'valid later language class is extracted after an unsafe earlier class');
    assert.ok(brExport.markdown.includes('```rust\nfn main() {}\n```'), 'header language takes precedence over code class');
    assert.ok(brExport.markdown.includes('```swift\nlet fallbackLang = true\n```'), 'code class supplies fallback language when sibling header is a path');
    // Verify <br> preservation in responseText, space collapse in responseList preview, and <br> in copyLatestResponse.
    const brList = bridge.responseList();
    assert.equal(brList.items.length, 1);
    assert.equal(brList.items[0].preview, 'Prompt line 1 Prompt line 2', 'responseList preview turns <br> into a space');
    assert.equal(bridge.responseText(brList.ticket, 0).text, 'Prompt line 1\nPrompt line 2', 'responseText preserves <br> inside .whitespace-pre-wrap');
    const brCopy = bridge.copyLatestResponse();
    assert.equal(brCopy.status, 'ok');
    assert.ok(brCopy.text.includes('def f():\n    return 1'), 'copyLatestResponse preserves <br> inside <pre><code>');
    assert.equal(brTokenQueryCalls, 0, 'copyLatestResponse performs 0 querySelector calls on <span> tokens');
    assert.equal(brTokenPreMatchesCalls, 0, 'copyLatestResponse performs 0 matches("pre") calls on <span> tokens');
    sandbox.document.title = prevTitle;
  }
  delete sandbox.document.querySelectorAll;

  // Validate Swift-unescaped JavaScript syntax inside tests/ToolbarWebKitTest.swift so
  // unescaped \n inside non-raw Swift """ strings cannot break macOS WebKit CI.
  {
    const wkSwift = fs.readFileSync('tests/ToolbarWebKitTest.swift', 'utf8');
    const unescapeSwiftString = raw => raw.replace(/\\(["'\\ntr0])/g, (_, ch) => {
      if (ch === 'n') return '\n';
      if (ch === 't') return '\t';
      if (ch === 'r') return '\r';
      if (ch === '0') return '\0';
      return ch;
    });
    let checked = 0;
    for (const m of wkSwift.matchAll(/js\(web,\s*"""\r?\n([\s\S]*?)\r?\n\s*"""/g)) {
      const jsBody = unescapeSwiftString(m[1]);
      new vm.Script(`(async () => {\n${jsBody}\n})`, { filename: `ToolbarWebKitTest-block-${++checked}.js` });
    }
    assert.ok(checked >= 10, `expected to syntax-check >=10 embedded JS blocks in ToolbarWebKitTest.swift, got ${checked}`);
  }

  // OAuth / SSO authorize endpoints must stay inside WKWebView, while non-auth pages on the same domains open externally.
  tap();
  assert.equal(open('https://appleid.apple.com/auth/authorize?client_id=test'),'original');
  assert.equal(open('https://login.microsoftonline.com/common/oauth2/v2.0/authorize?client_id=test'),'original');
  assert.equal(open('https://accounts.google.com/o/oauth2/v2/auth?client_id=test'),'original');
  assert.equal(open('https://www.google.com/search?q=swift'),null);
  assert.equal(messages.at(-1).type,'openURL');
  assert.equal(open('https://appleid.apple.com/'),null);
  assert.equal(messages.at(-1).type,'openURL');
  // While on /auth or /login, any redirect/popup to Apple/Microsoft/Google SSO stays in WKWebView.
  sandbox.location.pathname='/auth/login';
  tap();
  assert.equal(open('https://accounts.google.com/ServiceLogin?elo=1'),'original');
  assert.equal(open('https://appleid.apple.com/sign-in'),'original');
  assert.equal(open('https://login.live.com/ppsecure/post.srf'),'original');
  assert.equal(open('https://www.google.com/search?q=swift'),null);
  assert.equal(messages.at(-1).type,'openURL');
  sandbox.location.pathname='/';

  // Data-URL conversation images should preview directly without issuing a network/CSP fetch.
  const fetchBeforeDataImage = fetchCalls;
  const dataImage = new MockImage('data:image/png;base64,' + png64);
  assert.equal(click(dataImage).defaultPrevented, true);
  assert.equal(messages.at(-2).type, 'imageLoading');
  assert.equal(fetchCalls, fetchBeforeDataImage, 'data URL preview must not call fetch');
  assert.equal(messages.at(-1).type, 'imagePreview');
  assert.equal(messages.at(-1).base64, png64);

  // Rich HTML + plain text ClipboardItem preserves both representations; HTML-only falls back via DOMParser.
  await sandbox.navigator.clipboard.write([{
    types: ['text/plain', 'text/html'],
    getType: async t => ({ text: async () => t === 'text/html' ? '<b>Bold</b>' : 'Bold' })
  }]);
  assert.equal(messages.at(-1).type, 'copy');
  assert.equal(messages.at(-1).text, 'Bold');
  assert.equal(messages.at(-1).html, '<b>Bold</b>');

  sandbox.DOMParser = class {
    parseFromString(html) { return { body: { textContent: html.replace(/<[^>]+>/g, '') } }; }
  };
  await sandbox.navigator.clipboard.write([{
    types: ['text/html'],
    getType: async () => ({ text: async () => '<p>Table cell</p>' })
  }]);
  assert.equal(messages.at(-1).type, 'copy');
  assert.equal(messages.at(-1).text, 'Table cell');
  assert.equal(messages.at(-1).html, '<p>Table cell</p>');

  // Web Share API with files enforces user activation and size bounds.
  const shareFile = { name: 'chart.png', type: 'image/png', size: 68 };
  assert.equal(sandbox.navigator.canShare({ files: [shareFile] }), true);
  assert.equal(sandbox.navigator.canShare({ files: [{ name: 'huge.bin', type: 'application/octet-stream', size: 20 * 1024 * 1024 }] }), false);
  clock += 5000;
  await assert.rejects(() => sandbox.navigator.share({ files: [shareFile], title: 'Chart' }));
  tap();
  await sandbox.navigator.share({ files: [shareFile], text: 'Analysis' });
  assert.equal(messages.at(-1).type, 'share');
  assert.equal(messages.at(-1).text, 'Analysis');
  assert.equal(messages.at(-1).files.length, 1);
  assert.equal(messages.at(-1).files[0].name, 'chart.png');
  assert.equal(messages.at(-1).files[0].base64, png64);

  // Focused secondary editor (e.g. inline message edit) must win over an unfocused #prompt-textarea.
  const inlineEditor = new MockHTMLElement('inline', main);
  Object.assign(inlineEditor, {
    isConnected: true, disabled: false, readOnly: false, isContentEditable: false, tagName: 'TEXTAREA',
    value: 'Original turn', selectionStart: 9, selectionEnd: 13,
    getAttribute: () => null,
    getClientRects: () => [{ width: 200, height: 40 }],
    matches: sel => sel.includes('form textarea'),
    setSelectionRange(s, e) { this.selectionStart = s; this.selectionEnd = e; },
    setRangeText(t, s, e) { this.value = this.value.slice(0, s) + t + this.value.slice(e); },
    dispatchEvent: () => true
  });
  Object.assign(editor, {
    isConnected: true, disabled: false, readOnly: false, isContentEditable: false, tagName: 'TEXTAREA',
    value: 'Bottom draft', selectionStart: 0, selectionEnd: 0,
    getAttribute: () => null,
    getClientRects: () => [{ width: 200, height: 40 }]
  });
  nativeInsert = false;
  sandbox.document.activeElement = inlineEditor;
  sandbox.document.querySelectorAll = sel => {
    if (sel.includes('#prompt-textarea')) return [editor];
    if (sel.includes('form textarea')) return [inlineEditor];
    return [];
  };
  assert.equal(paste('edit'), true);
  assert.equal(inlineEditor.value, 'Original edit', 'focused inline editor receives paste');
  assert.equal(editor.value, 'Bottom draft', 'bottom composer draft remains untouched');

  // Portal file upload opens +, attaches decoded bytes (via Uint8Array.fromBase64 and atob fallback), and auto-closes +.
  {
    let rafQueue = [];
    sandbox.requestAnimationFrame = fn => rafQueue.push(fn);
    sandbox.setTimeout = (fn) => { fn(); return 1; };
    sandbox.atob = b64 => Buffer.from(b64, 'base64').toString('binary');
    sandbox.File = class {
      constructor(parts, name, opts) {
        this.name = name;
        this.type = opts?.type || '';
        this.bytes = parts[0];
        this.size = parts[0].byteLength;
      }
    };
    sandbox.DataTransfer = class {
      constructor() {
        const list = [];
        this.files = list;
        this.items = { add: file => list.push(file) };
      }
    };
    sandbox.Event = class { constructor(type, opts) { this.type = type; Object.assign(this, opts); } };
    let menuExpanded = 'false', mountedInput = null, attachedFiles = [];
    const plusBtn = {
      isConnected: true, disabled: false,
      closest: () => null, getClientRects: () => [{ width: 32, height: 32 }],
      getAttribute: k => k === 'aria-expanded' ? menuExpanded : null,
      click() {
        menuExpanded = menuExpanded === 'true' ? 'false' : 'true';
        if (menuExpanded === 'true' && !mountedInput) {
          mountedInput = {
            id: 'upload-files', multiple: true, accept: '', disabled: false, isConnected: true,
            hasAttribute: () => false, closest: () => null, parentElement: null, files: [],
            dispatchEvent(e) { if (e.type === 'change') attachedFiles = Array.from(this.files); return true; }
          };
        }
      }
    };
    composer.querySelectorAll = sel => {
      if (sel.includes('composer-plus-btn')) return [plusBtn];
      return [];
    };
    editor.parentElement = composer;
    sandbox.document.activeElement = editor;
    sandbox.document.querySelectorAll = sel => {
      if (sel.includes('#prompt-textarea')) return [editor];
      if (sel === 'input[type="file"]') return mountedInput ? [mountedInput] : [];
      if (sel.includes('composer-plus-btn')) return [plusBtn];
      return [];
    };
    // 1) Test native Uint8Array.fromBase64 path + auto-closing opened + menu.
    sandbox.Uint8Array = Object.assign(function(...a) { return new Uint8Array(...a); }, {
      fromBase64: b64 => new Uint8Array(Buffer.from(b64, 'base64'))
    });
    assert.equal(await bridge.pasteClipboard('', [{ name: 'doc.pdf', mime: 'application/pdf', base64: 'AQIDBA==' }]), 'ok');
    assert.equal(attachedFiles.length, 1);
    assert.deepEqual(Array.from(attachedFiles[0].bytes), [1, 2, 3, 4]);
    assert.equal(menuExpanded, 'true', 'menu close is deferred past synchronous change handler');
    while (rafQueue.length) rafQueue.shift()();
    assert.equal(menuExpanded, 'false', 'opened attachment menu closes on next frame');
    // 2) Test chunked atob fallback when Uint8Array.fromBase64 is unavailable.
    sandbox.Uint8Array = Uint8Array;
    delete sandbox.Uint8Array.fromBase64;
    assert.equal(await bridge.pasteClipboard('', [{ name: 'note.bin', mime: 'application/octet-stream', base64: 'BwgJ' }]), 'ok');
    assert.deepEqual(Array.from(attachedFiles[0].bytes), [7, 8, 9]);
  }

  // scrollToEdge must respect prefers-reduced-motion: reduce (instant) vs default (smooth).
  {
    const prevPath = sandbox.location.pathname;
    const prevQSA = sandbox.document.querySelectorAll;
    const prevQS = sandbox.document.querySelector;
    const prevGCS = sandbox.getComputedStyle;
    const prevScrollEl = sandbox.document.scrollingElement;
    const prevMatchMedia = sandbox.window.matchMedia;
    const calls = [];
    const scrollerEl = {
      scrollHeight: 2000, clientHeight: 600, scrollTop: 500,
      closest: () => null,
      scrollTo(opts) { calls.push(opts); this.scrollTop = opts.top; }
    };
    sandbox.location.pathname = '/c/reduced-motion-edge';
    sandbox.document.querySelectorAll = () => [];
    sandbox.document.querySelector = () => null;
    sandbox.document.scrollingElement = scrollerEl;
    sandbox.getComputedStyle = () => ({ flexDirection: 'column', overflowY: 'auto' });

    sandbox.window.matchMedia = q => ({ matches: false });
    assert.equal(bridge.scrollToEdge('top'), true);
    assert.equal(calls.at(-1).top, 0);
    assert.equal(calls.at(-1).behavior, 'smooth');

    sandbox.window.matchMedia = q => ({ matches: q.includes('prefers-reduced-motion') });
    assert.equal(bridge.scrollToEdge('bottom'), true);
    assert.equal(calls.at(-1).top, 1400);
    assert.equal(calls.at(-1).behavior, 'instant');

    // If WebKit ignores behavior:'instant', scrollTop must still jump immediately.
    scrollerEl.scrollTop = 500;
    scrollerEl.scrollTo = opts => { calls.push(opts); };
    assert.equal(bridge.scrollToEdge('top'), true);
    assert.equal(calls.at(-1).behavior, 'instant');
    assert.equal(scrollerEl.scrollTop, 0);

    // If matchMedia throws, gracefully fall back to smooth scroll without throwing.
    sandbox.window.matchMedia = () => { throw new Error('blocked'); };
    scrollerEl.scrollTo = opts => { calls.push(opts); scrollerEl.scrollTop = opts.top; };
    assert.equal(bridge.scrollToEdge('bottom'), true);
    assert.equal(calls.at(-1).behavior, 'smooth');
    assert.equal(scrollerEl.scrollTop, 1400);

    sandbox.location.pathname = prevPath;
    sandbox.document.querySelectorAll = prevQSA;
    sandbox.document.querySelector = prevQS;
    sandbox.getComputedStyle = prevGCS;
    sandbox.document.scrollingElement = prevScrollEl;
    sandbox.window.matchMedia = prevMatchMedia;
  }

  // previewImage route-abort, non-image MIME rejection, and credentialed URL rejection.
  {
    const prevFetch = sandbox.fetch;
    const prevSetTimeout = sandbox.setTimeout;
    const prevClearTimeout = sandbox.clearTimeout;
    const prevImageFetchFails = imageFetchFails;
    const prevPath = sandbox.location.pathname;
    const prevSearch = sandbox.location.search;
    const prevHref = sandbox.location.href;
    sandbox.setTimeout = setTimeout;
    sandbox.clearTimeout = clearTimeout;
    imageFetchFails = false;

    const createAbortableFetch = () => {
      const pending = [];
      sandbox.fetch = (url, options) => {
        fetchCalls++;
        assert.equal(options.credentials, 'same-origin');
        return new Promise((resolve, reject) => {
          const entry = { url, signal: options.signal, resolve, reject };
          if (options.signal?.aborted) {
            reject(Object.assign(new Error('Aborted'), { name: 'AbortError' }));
            return;
          }
          options.signal?.addEventListener('abort', () => {
            reject(Object.assign(new Error('Aborted'), { name: 'AbortError' }));
          }, { once: true });
          pending.push(entry);
        });
      };
      return pending;
    };

    // 1) history.pushState mid-fetch aborts AbortController, resets imagePending immediately,
    // skips image.click() fallback on stale route, and permits immediate preview on new chat.
    let pending = createAbortableFetch();
    sandbox.history.pushState({}, '', '/c/route-a');
    const staleImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=stale-1');
    assert.equal(click(staleImg).defaultPrevented, true);
    assert.equal(messages.at(-1).type, 'imageLoading');
    assert.equal(pending.length, 1);
    assert.equal(pending[0].signal.aborted, false);
    // Same-route click while fetch is pending is blocked by imagePending.
    const sameRouteImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=same-route');
    const beforeSameRouteCount = messages.length;
    assert.equal(click(sameRouteImg).defaultPrevented, true);
    assert.equal(messages.length, beforeSameRouteCount, 'same-route click blocked while imagePending is true');
    assert.equal(pending.length, 1);

    sandbox.history.pushState({}, '', '/c/route-b');
    assert.equal(pending[0].signal.aborted, true, 'pushState aborts in-flight image fetch immediately');

    // Immediate preview on the new chat must not be blocked by the aborted fetch.
    const newChatImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=new-chat-1');
    assert.equal(click(newChatImg).defaultPrevented, true);
    assert.equal(messages.at(-1).type, 'imageLoading', 'imagePending reset immediately on route change');
    assert.equal(pending.length, 2);
    pending[1].resolve({ ok: true, headers: { get: () => 'image/png' }, blob: async () => ({ type: 'image/png', size: 68 }) });
    await new Promise(resolve => setTimeout(resolve, 0));
    assert.equal(messages.at(-1).type, 'imagePreview');
    assert.equal(staleImg.fallbackClicks, 0, 'aborted old-route fetch must not trigger image.click() fallback');
    assert.equal(newChatImg.fallbackClicks, 0);

    // 2) history.replaceState toggling ?temporary-chat=true aborts in-flight fetch.
    pending = createAbortableFetch();
    sandbox.history.replaceState({}, '', '/');
    const tempOldImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=temp-old');
    assert.equal(click(tempOldImg).defaultPrevented, true);
    assert.equal(pending[0].signal.aborted, false);
    sandbox.history.replaceState({}, '', '/?temporary-chat=true');
    assert.equal(pending[0].signal.aborted, true, 'temporary-chat=true change aborts in-flight image fetch');
    const tempNewImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=temp-new');
    assert.equal(click(tempNewImg).defaultPrevented, true);
    assert.equal(messages.at(-1).type, 'imageLoading');
    pending[1].resolve({ ok: true, headers: { get: () => 'image/png' }, blob: async () => ({ type: 'image/png', size: 68 }) });
    await new Promise(resolve => setTimeout(resolve, 0));
    assert.equal(messages.at(-1).type, 'imagePreview');
    assert.equal(tempOldImg.fallbackClicks, 0);

    // 3) popstate mid-fetch aborts in-flight fetch.
    pending = createAbortableFetch();
    sandbox.history.pushState({}, '', '/c/pop-a');
    const popOldImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=pop-old');
    assert.equal(click(popOldImg).defaultPrevented, true);
    assert.equal(pending[0].signal.aborted, false);
    sandbox.location.pathname = '/c/pop-b';
    sandbox.location.search = '';
    sandbox.location.href = 'https://chatgpt.com/c/pop-b';
    for (const fn of listeners.popstate || []) fn({ type: 'popstate' });
    assert.equal(pending[0].signal.aborted, true, 'popstate aborts in-flight image fetch');
    const popNewImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=pop-new');
    assert.equal(click(popNewImg).defaultPrevented, true);
    assert.equal(messages.at(-1).type, 'imageLoading');
    pending[1].resolve({ ok: true, headers: { get: () => 'image/png' }, blob: async () => ({ type: 'image/png', size: 68 }) });
    await new Promise(resolve => setTimeout(resolve, 0));
    assert.equal(messages.at(-1).type, 'imagePreview');
    assert.equal(popOldImg.fallbackClicks, 0);

    // 4) Subsequent click after direct location mutation also aborts stale fetch and resets imagePending.
    pending = createAbortableFetch();
    sandbox.location.pathname = '/c/click-a';
    sandbox.location.href = 'https://chatgpt.com/c/click-a';
    const clickOldImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=click-old');
    assert.equal(click(clickOldImg).defaultPrevented, true);
    assert.equal(pending[0].signal.aborted, false);
    sandbox.location.pathname = '/c/click-b';
    sandbox.location.href = 'https://chatgpt.com/c/click-b';
    const clickNewImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=click-new');
    assert.equal(click(clickNewImg).defaultPrevented, true);
    assert.equal(pending[0].signal.aborted, true, 'subsequent click on new route aborts stale fetch');
    assert.equal(messages.at(-1).type, 'imageLoading');
    pending[1].resolve({ ok: true, headers: { get: () => 'image/png' }, blob: async () => ({ type: 'image/png', size: 68 }) });
    await new Promise(resolve => setTimeout(resolve, 0));
    assert.equal(messages.at(-1).type, 'imagePreview');
    assert.equal(clickOldImg.fallbackClicks, 0);

    // 5) Explicit non-image MIME rejection in previewImage (header and blob checks).
    let blobReadCount = 0;
    sandbox.fetch = async () => ({
      ok: true,
      headers: { get: name => name.toLowerCase() === 'content-type' ? 'text/html; charset=utf-8' : null },
      blob: async () => { blobReadCount++; return { type: 'text/html', size: 32 }; }
    });
    const htmlImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=non-image-html');
    assert.equal(click(htmlImg).defaultPrevented, true);
    await new Promise(resolve => setTimeout(resolve, 0));
    assert.equal(messages.at(-1).type, 'imageFailed', 'text/html response rejects preview');
    assert.equal(blobReadCount, 0, 'non-image content-type header rejects before reading blob');
    assert.equal(htmlImg.fallbackClicks, 1);

    sandbox.fetch = async () => ({
      ok: true,
      headers: { get: () => null },
      blob: async () => ({ type: 'application/json', size: 24 })
    });
    const jsonImg = new MockImage('https://chatgpt.com/backend-api/estuary/content?id=non-image-json');
    assert.equal(click(jsonImg).defaultPrevented, true);
    await new Promise(resolve => setTimeout(resolve, 0));
    assert.equal(messages.at(-1).type, 'imageFailed', 'non-image blob type rejects preview');
    assert.equal(jsonImg.fallbackClicks, 1);

    // 6) routeURL / window.open / click reject credentialed URLs for both download and openURL.
    const credentialedURLs = [
      'https://user:pass@github.com/quangtruong2003/chatgpt-ios-wrapper/releases/latest/download/ChatGPTWeb-unsigned.ipa',
      'https://user:pass@chatgpt.com/backend-api/estuary/content?id=secret',
      'https://user:pass@example.com/report.pdf',
      'https://user:pass@example.com/landing',
      'https://user@example.com/landing',
      'https://:pass@example.com/landing'
    ];
    tap();
    for (const credURL of credentialedURLs) {
      const beforeOpenCount = messages.length;
      assert.equal(open(credURL), 'original', `window.open must not bridge credentialed URL: ${credURL}`);
      assert.equal(messages.length, beforeOpenCount, `no native message emitted for credentialed window.open: ${credURL}`);

      const beforeClickCount = messages.length;
      const anchorEvent = click(new MockAnchor(credURL));
      assert.equal(anchorEvent.defaultPrevented, false, `anchor click must not bridge credentialed URL: ${credURL}`);
      const clickBridgeMessages = messages.slice(beforeClickCount).filter(m => m.type !== 'haptic');
      assert.equal(clickBridgeMessages.length, 0, `no download/openURL message emitted for credentialed click: ${credURL}`);
    }
    const credImg = new MockImage('https://user:pass@example.com/photo.png');
    const beforeCredImgCount = messages.length;
    assert.equal(click(credImg).defaultPrevented, false, 'credentialed image URL must not preview');
    assert.equal(messages.length, beforeCredImgCount);

    sandbox.fetch = prevFetch;
    sandbox.setTimeout = prevSetTimeout;
    sandbox.clearTimeout = prevClearTimeout;
    imageFetchFails = prevImageFetchFails;
    sandbox.location.pathname = prevPath;
    sandbox.location.search = prevSearch;
    sandbox.location.href = prevHref;
  }

  // M1: Shadow DOM composedPath, SVGAElement, link-button resolution, external app schemes,
  // signed attachment query params, unsafe scheme rejection, gesture refresh, deferred window.open
  // proxy, HTMLAnchorElement.prototype.click hook, and R2 perf checks.
  {
    assert.ok(source.includes('if (!e.isTrusted) return;'), 'ToolbarWebKitTest.swift depends on exact isTrusted literal');

    // Helper for DOM nodes with attributes, download, disabled, querySelectorAll, etc.
    const makeDomNode = (tag, {attrs={}, parent=null, children=[], href=undefined, target='', isConnected=true, disabled=false, nodeType=1} = {}) => {
      const node = {
        nodeType, tagName: tag.toUpperCase(), parentElement: parent, childNodes: [], isConnected, disabled, target,
        getAttribute: k => Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null,
        hasAttribute: k => Object.prototype.hasOwnProperty.call(attrs, k),
        matches(sel) {
          return sel.split(',').some(part => {
            let s = part.trim();
            if (!s) return false;
            const tagMatch = s.match(/^([a-z0-9-]+)(.*)$/i);
            if (tagMatch) {
              if (tagMatch[1].toLowerCase() !== tag.toLowerCase()) return false;
              s = tagMatch[2];
            }
            if (!s) return true;
            const attrRe = /^\[((?:\\.|[^=\]])+)(?:="([^"]*)")?\]/;
            while (s.length) {
              const m = s.match(attrRe);
              if (!m) return false;
              const attrName = m[1].replace(/\\:/g, ':');
              if (attrName.startsWith('*|')) {
                const local = attrName.slice(2);
                const matchKey = Object.keys(attrs).find(k => k === local || k.endsWith(':' + local));
                const nsVal = local === 'href' && typeof node.getAttributeNS === 'function'
                  ? node.getAttributeNS('http://www.w3.org/1999/xlink', 'href')
                  : null;
                const val = matchKey !== undefined ? attrs[matchKey] : nsVal;
                if (m[2] !== undefined ? val !== m[2] : val == null) return false;
              } else if (m[2] !== undefined ? attrs[attrName] !== m[2] : !Object.prototype.hasOwnProperty.call(attrs, attrName)) return false;
              s = s.slice(m[0].length);
            }
            return true;
          });
        },
        closest(sel) {
          for (let cur = this; cur; cur = cur.parentElement) {
            if (cur.matches?.(sel)) return cur;
          }
          return null;
        },
        querySelectorAll(sel) {
          const out = [];
          const walk = n => {
            for (const c of n.childNodes || []) {
              if (c.nodeType !== 1) continue;
              if (c.matches?.(sel)) out.push(c);
              walk(c);
            }
          };
          walk(this);
          return out;
        }
      };
      if (href !== undefined) node.href = href;
      for (const c of children) {
        if (c.nodeType === 1) c.parentElement = node;
        node.childNodes.push(c);
      }
      return node;
    };

    // 1) Open Shadow DOM composedPath() scanning (inner anchor & outer light-DOM anchor).
    const shadowHost = makeDomNode('my-card', { parent: main });
    const shadowAnchor = makeDomNode('a', { attrs: { href: releaseURL }, href: releaseURL });
    const shadowSpan = makeDomNode('span', { parent: shadowAnchor });
    const shadowEvent = click(shadowHost, {
      composedPath: () => [{ nodeType: 3 }, shadowSpan, shadowAnchor, { nodeType: 11 }, shadowHost, main]
    });
    assert.equal(shadowEvent.defaultPrevented, true, 'open shadow DOM anchor resolves via composedPath');
    assert.equal(messages.at(-1).type, 'openURL');
    assert.equal(messages.at(-1).url, releaseURL);

    const lightOuterAnchor = makeDomNode('a', { attrs: { href: 'https://example.com/slotted' }, href: 'https://example.com/slotted', parent: main });
    const slottedHost = makeDomNode('my-badge', { parent: lightOuterAnchor });
    const slottedInnerSpan = makeDomNode('span'); // parentElement is null (stops at ShadowRoot)
    const slottedEvent = click(slottedHost, {
      composedPath: () => [slottedInnerSpan, { nodeType: 11 }, slottedHost, lightOuterAnchor, main]
    });
    assert.equal(slottedEvent.defaultPrevented, true, 'light-DOM anchor wrapping shadow host resolves via composedPath');
    assert.equal(messages.at(-1).type, 'openURL');
    assert.equal(messages.at(-1).url, 'https://example.com/slotted');

    // 2) SVGAElement (SVGAnimatedString href.baseVal) + placeholder fallback.
    const svgAnimatedHref = { baseVal: 'https://example.com/svg-target', animVal: 'https://example.com/svg-target', toString: () => '[object SVGAnimatedString]' };
    const svgAnchor = makeDomNode('a', { attrs: { href: 'https://example.com/svg-target' }, href: svgAnimatedHref, parent: main });
    const svgRect = makeDomNode('rect', { parent: svgAnchor });
    assert.equal(click(svgRect).defaultPrevented, true, 'SVGAElement resolves href.baseVal');
    assert.equal(messages.at(-1).type, 'openURL');
    assert.equal(messages.at(-1).url, 'https://example.com/svg-target');

    const svgPlaceholder = makeDomNode('a', {
      attrs: { href: '#', 'data-href': 'https://example.com/svg-data' },
      href: { baseVal: '#', toString: () => '[object SVGAnimatedString]' },
      parent: main
    });
    assert.equal(click(svgPlaceholder).defaultPrevented, true, 'SVGAElement placeholder falls back to data-href');
    assert.equal(messages.at(-1).url, 'https://example.com/svg-data');

    const svgXlink = makeDomNode('a', {
      attrs: { 'xlink:href': 'https://example.com/xlink-svg' },
      href: { baseVal: '', toString: () => '[object SVGAnimatedString]' },
      parent: main
    });
    const svgXlinkRect = makeDomNode('rect', { parent: svgXlink });
    assert.equal(click(svgXlinkRect).defaultPrevented, true, 'SVGAElement resolves xlink:href');
    assert.equal(messages.at(-1).type, 'openURL');
    assert.equal(messages.at(-1).url, 'https://example.com/xlink-svg');

    const svgNsXlink = makeDomNode('a', {
      attrs: {},
      href: { baseVal: '', toString: () => '[object SVGAnimatedString]' },
      parent: main
    });
    svgNsXlink.getAttribute = () => null;
    svgNsXlink.getAttributeNS = (ns, name) => ns === 'http://www.w3.org/1999/xlink' && name === 'href' ? 'https://example.com/xlink-ns' : null;
    assert.equal(click(svgNsXlink).defaultPrevented, true, 'SVGAElement resolves namespaced xlink:href via *|href');
    assert.equal(messages.at(-1).url, 'https://example.com/xlink-ns');

    // 3) Placeholder href fallback & 3-step resolveLinkTarget precedence.
    const hashAnchor = makeDomNode('a', { attrs: { href: '#', 'data-href': 'https://example.com/hash-data' }, href: 'https://chatgpt.com/#', parent: main });
    assert.equal(click(hashAnchor).defaultPrevented, true);
    assert.equal(messages.at(-1).url, 'https://example.com/hash-data');

    const jsAnchor = makeDomNode('a', { attrs: { href: 'javascript:void(0)', 'data-url': 'https://example.com/js-data' }, href: 'javascript:void(0)', parent: main });
    assert.equal(click(jsAnchor).defaultPrevented, true);
    assert.equal(messages.at(-1).url, 'https://example.com/js-data');

    // Placeholder <a href="#"> inside [role="link"][data-href] falls through step 1 -> step 2.
    const roleLink = makeDomNode('div', { attrs: { role: 'link', 'data-href': 'https://example.com/role-link' }, parent: main });
    const innerPlaceholder = makeDomNode('a', { attrs: { href: '#' }, href: 'https://chatgpt.com/#', parent: roleLink });
    assert.equal(click(innerPlaceholder).defaultPrevented, true);
    assert.equal(messages.at(-1).type, 'openURL');
    assert.equal(messages.at(-1).url, 'https://example.com/role-link');

    // Internal non-placeholder <a href="https://chatgpt.com/c/123"> inside [role="link"][data-href] must NOT fall through.
    const roleLinkInternal = makeDomNode('div', { attrs: { role: 'link', 'data-href': 'https://example.com/should-not-open' }, parent: main });
    const innerRealChat = makeDomNode('a', { attrs: { href: '/c/123' }, href: 'https://chatgpt.com/c/123', parent: roleLinkInternal });
    assert.equal(click(innerRealChat).defaultPrevented, false);

    // button[data-href], button[data-url], [role="button"][data-url].
    const dataHrefBtn = makeDomNode('button', { attrs: { 'data-href': 'https://example.com/btn-href' }, parent: main });
    assert.equal(click(dataHrefBtn).defaultPrevented, true);
    assert.equal(messages.at(-1).url, 'https://example.com/btn-href');

    const dataUrlRoleBtn = makeDomNode('div', { attrs: { role: 'button', 'data-url': 'https://example.com/role-btn-url' }, parent: main });
    assert.equal(click(dataUrlRoleBtn).defaultPrevented, true);
    assert.equal(messages.at(-1).url, 'https://example.com/role-btn-url');

    // Disabled button[data-href] must not open.
    const disabledBtn = makeDomNode('button', { attrs: { 'data-href': 'https://example.com/disabled' }, parent: main, disabled: true });
    assert.equal(click(disabledBtn).defaultPrevented, false);

    // Step 3: <button> wrapping a single <a href> (e.g. pointer-events: none) outside excluded containers.
    const wrappedAnchor = makeDomNode('a', { attrs: { href: 'https://example.com/wrapped' }, href: 'https://example.com/wrapped' });
    const wrapperBtn = makeDomNode('button', { parent: main, children: [wrappedAnchor] });
    assert.equal(click(wrapperBtn).defaultPrevented, true);
    assert.equal(messages.at(-1).url, 'https://example.com/wrapped');

    // Multiple anchors inside <button> -> ambiguous -> not bridged.
    const multiBtn = makeDomNode('button', {
      parent: main,
      children: [
        makeDomNode('a', { attrs: { href: 'https://a.com' }, href: 'https://a.com' }),
        makeDomNode('a', { attrs: { href: 'https://b.com' }, href: 'https://b.com' })
      ]
    });
    assert.equal(click(multiBtn).defaultPrevented, false);

    // <button> inside <form> or <nav> wrapping single <a href> -> excluded -> not bridged.
    const formEl = makeDomNode('form', { parent: main });
    const formBtn = makeDomNode('button', { parent: formEl, children: [makeDomNode('a', { attrs: { href: 'https://example.com/form' }, href: 'https://example.com/form' })] });
    assert.equal(click(formBtn).defaultPrevented, false);

    const navEl = makeDomNode('nav', { parent: main });
    const navBtn = makeDomNode('button', { parent: navEl, children: [makeDomNode('a', { attrs: { href: 'https://example.com/nav' }, href: 'https://example.com/nav' })] });
    assert.equal(click(navBtn).defaultPrevented, false);

    // <button> wrapping single <a href download> -> preserved -> not bridged.
    const dlWrapperBtn = makeDomNode('button', { parent: main, children: [makeDomNode('a', { attrs: { href: 'https://example.com/f.zip', download: '' }, href: 'https://example.com/f.zip' })] });
    assert.equal(click(dlWrapperBtn).defaultPrevented, false);

    // 4) External app schemes (mailto, tel, sms, facetime, facetime-audio) & validation.
    for (const appURL of [
      'mailto:hello@example.com',
      'mailto:?subject=Report',
      'tel:+15551234567',
      'sms:+15551234567',
      'facetime:user@example.com',
      'facetime://apple.com',
      'facetime-audio:+15551234567',
      'facetime-audio://15551234567'
    ]) {
      const appBtn = makeDomNode('button', { attrs: { 'data-href': appURL }, parent: main });
      assert.equal(click(appBtn).defaultPrevented, true, `app scheme should route via click: ${appURL}`);
      assert.equal(messages.at(-1).type, 'openURL');
      assert.equal(messages.at(-1).url, appURL);
      tap();
      assert.equal(open(appURL), null, `app scheme should route via window.open: ${appURL}`);
      assert.equal(messages.at(-1).type, 'openURL');
    }
    for (const badAppURL of ['mailto:', 'tel:', 'sms:   ', 'facetime:', 'facetime://', 'facetime://user@apple.com', 'facetime://user:pass@apple.com', 'mailto://user:pass@example.com']) {
      const badBtn = makeDomNode('button', { attrs: { 'data-href': badAppURL }, parent: main });
      assert.equal(click(badBtn).defaultPrevented, false, `invalid/empty app scheme rejected: ${badAppURL}`);
    }

    // 5) Signed cloud-storage attachment query params (rscd / response-content-disposition).
    for (const signedDL of [
      'https://files.oaiusercontent.com/file-123?rscd=attachment%3B%20filename%3D%22out.csv%22',
      'https://s3.amazonaws.com/bucket/object?RESPONSE-CONTENT-DISPOSITION=ATTACHMENT%3Bfilename%3Ddata.json',
      'https://chatgpt.com/backend-api/blob/xyz?RSCD=%20attachment'
    ]) {
      assert.equal(click(new MockAnchor(signedDL)).defaultPrevented, true);
      assert.equal(messages.at(-1).type, 'download', `signed attachment routes to download: ${signedDL}`);
      assert.equal(messages.at(-1).url, signedDL);
    }
    tap();
    assert.equal(open('https://s3.amazonaws.com/bucket/object?Response-Content-Disposition=attachment%3B%20filename%3D%22out.csv%22'), null);
    assert.equal(messages.at(-1).type, 'download');
    assert.equal(click(new MockAnchor('https://example.com/view?rscd=inline')).defaultPrevented, true);
    assert.equal(messages.at(-1).type, 'openURL', 'rscd=inline opens as web URL, not download');
    assert.equal(click(new MockAnchor('https://user:pass@example.com/file?rscd=attachment')).defaultPrevented, false, 'credentialed rscd rejected');

    // 6) Unsafe schemes rejected everywhere.
    tap();
    for (const unsafeURL of ['javascript:alert(1)', 'data:text/html,<script>1</script>', 'file:///etc/passwd', 'vbscript:msgbox(1)', 'blob:https://chatgpt.com/abc', 'https://user:pass@example.com/']) {
      const unsafeBtn = makeDomNode('button', { attrs: { 'data-href': unsafeURL }, parent: main });
      assert.equal(click(unsafeBtn).defaultPrevented, false, `unsafe scheme rejected on button: ${unsafeURL}`);
      const beforeOpen = messages.length;
      assert.equal(open(unsafeURL), 'original', `unsafe scheme rejected on window.open: ${unsafeURL}`);
      assert.equal(messages.length, beforeOpen);
    }

    // 7) Gesture refresh on pointerup, touchend, and keydown (Enter / Space).
    for (const [type, extra] of [
      ['pointerup', {}],
      ['touchend', {}],
      ['keydown', { key: 'Enter' }],
      ['keydown', { key: ' ' }]
    ]) {
      clock += 2000; // expire prior gesture
      assert.equal(open('https://example.com/expired'), 'original');
      emit(type, main, extra);
      assert.equal(open('https://example.com/refreshed'), null, `${type} (${extra.key || ''}) refreshes gesture`);
      assert.equal(messages.at(-1).type, 'openURL');
    }
    clock += 2000;
    emit('keydown', main, { key: 'Escape' });
    assert.equal(open('https://example.com/non-action-key'), 'original', 'Escape does not refresh gesture');
    emit('pointerup', main, { isTrusted: false });
    assert.equal(open('https://example.com/untrusted'), 'original', 'untrusted pointerup does not refresh gesture');

    // 8) Deferred window.open('', ...) / window.open('about:blank', ...) proxy.
    {
      const prevAssign = sandbox.location.assign;
      const assignedLocations = [];
      sandbox.location.assign = u => { assignedLocations.push(u); sandbox.location.href = u; };

      clock += 2000; // no gesture
      assert.equal(sandbox.window.open('', '_blank'), 'original', 'blank popup without gesture uses originalOpen');
      assert.equal(sandbox.window.open('about:blank', '_blank'), 'original');

      tap();
      const popup = sandbox.window.open('', '_blank', 'noopener');
      assert.ok(popup && typeof popup === 'object', 'blank popup with gesture returns proxy');
      popup.opener = null;
      assert.equal(popup.closed, false);
      assert.equal(String(popup.location), 'about:blank');
      assert.equal(popup.location.href, 'about:blank');
      popup.focus();
      popup.blur();

      // Pre-navigation resets to '' / 'about:blank' must be ignored.
      popup.location.href = '';
      popup.location.href = 'about:blank';
      popup.location.replace('');
      popup.location.replace('about:blank');
      popup.location = '  ABOUT:BLANK  ';
      assert.equal(assignedLocations.length, 0);

      // External URL, download URL, app scheme, internal chatgpt.com, and OAuth forwarding.
      popup.location = 'https://example.com/deferred-1';
      assert.equal(messages.at(-1).type, 'openURL');
      assert.equal(messages.at(-1).url, 'https://example.com/deferred-1');

      popup.location.href = 'https://example.com/deferred-report.pdf';
      assert.equal(messages.at(-1).type, 'download');
      assert.equal(messages.at(-1).url, 'https://example.com/deferred-report.pdf');

      popup.location.replace('mailto:support@example.com');
      assert.equal(messages.at(-1).type, 'openURL');
      assert.equal(messages.at(-1).url, 'mailto:support@example.com');

      popup.location.assign('https://chatgpt.com/c/deferred-chat');
      assert.equal(assignedLocations.at(-1), 'https://chatgpt.com/c/deferred-chat');

      popup.location.href = 'https://accounts.google.com/o/oauth2/v2/auth?client_id=1';
      assert.equal(assignedLocations.at(-1), 'https://accounts.google.com/o/oauth2/v2/auth?client_id=1');

      popup.location.replace('https://appleid.apple.com/auth/authorize?client_id=2');
      assert.equal(assignedLocations.at(-1), 'https://appleid.apple.com/auth/authorize?client_id=2');

      // Credentialed & unsafe URLs on deferred popup are ignored.
      const msgCountBeforeBad = messages.length;
      const assignCountBeforeBad = assignedLocations.length;
      popup.location.href = 'https://user:pass@chatgpt.com/c/evil';
      popup.location.href = 'https://user:pass@accounts.google.com/o/oauth2/v2/auth?client_id=1';
      popup.location.href = 'javascript:alert(1)';
      popup.location.href = 'blob:https://chatgpt.com/123';
      assert.equal(messages.length, msgCountBeforeBad);
      assert.equal(assignedLocations.length, assignCountBeforeBad);

      // close() disables further navigation.
      popup.close();
      assert.equal(popup.closed, true);
      popup.location.href = 'https://example.com/after-close';
      assert.equal(messages.length, msgCountBeforeBad);

      // 5000ms window expiry disables navigation.
      const popup2 = sandbox.window.open('about:blank', '_blank');
      clock += 5000;
      popup2.location = 'https://example.com/expired-proxy';
      assert.equal(messages.length, msgCountBeforeBad);

      // Opening about:blank without setting .location leaves active page untouched.
      tap();
      const locBefore = sandbox.location.href;
      const popup3 = sandbox.window.open('about:blank', '_blank');
      assert.equal(popup3.closed, false);
      assert.equal(sandbox.location.href, locBefore);

      if (prevAssign === undefined) delete sandbox.location.assign;
      else sandbox.location.assign = prevAssign;
      sandbox.location.href = 'https://chatgpt.com/';
    }

    // 9) Programmatic HTMLAnchorElement.prototype.click hook (tested in isolated VM with HTMLAnchorElement).
    {
      let hookNow = 10000;
      const hookMsgs = [], hookListeners = {}, nativeAnchorClicks = [];
      class MockHTMLAnchorElement extends MockHTMLElement {
        constructor(href, { isConnected = false, target = '', download = false, hiddenAncestor = false } = {}) {
          super('anchor', null);
          this.href = href;
          this.isConnected = isConnected;
          this.target = target;
          this._download = download;
          this._hiddenAncestor = hiddenAncestor;
        }
        hasAttribute(k) { return k === 'download' && this._download; }
        closest(sel) {
          if (sel.includes('[hidden]') && this._hiddenAncestor) return {};
          return super.closest(sel);
        }
      }
      MockHTMLAnchorElement.prototype.click = function() { nativeAnchorClicks.push(this.href); };
      const hookSandbox = {
        URL, URLSearchParams, Promise, Proxy, Reflect,
        HTMLElement: MockHTMLElement,
        HTMLAnchorElement: MockHTMLAnchorElement,
        AbortController, FileReader: MockFileReader,
        location: { hostname: 'chatgpt.com', pathname: '/', search: '', href: 'https://chatgpt.com/' },
        navigator: { userActivation: { isActive: false } },
        performance: { timeOrigin: 1700000000000, now: () => hookNow },
        window: {
          open: () => 'original',
          webkit: { messageHandlers: { chatWrapper: { postMessage: m => hookMsgs.push(m) } } },
          getSelection: () => '', scrollY: 0
        },
        document: { readyState: 'loading', activeElement: null, querySelector: () => null, addEventListener() {}, execCommand: () => false },
        addEventListener(name, fn) { (hookListeners[name] ||= []).push(fn); },
        setTimeout, clearTimeout
      };
      vm.runInNewContext(source, hookSandbox);
      const hookTap = () => hookListeners.click.forEach(fn => fn({ isTrusted: true }));

      // Without gesture -> native click runs, no bridge message.
      const noGestureAnchor = new MockHTMLAnchorElement('https://example.com/no-gesture');
      noGestureAnchor.click();
      assert.equal(nativeAnchorClicks.length, 1);
      assert.equal(hookMsgs.length, 0);

      // Detached anchor with gesture -> bridged to openURL, native click skipped.
      hookTap();
      const detachedAnchor = new MockHTMLAnchorElement('https://example.com/detached', { isConnected: false });
      detachedAnchor.click();
      assert.equal(hookMsgs.at(-1).type, 'openURL');
      assert.equal(hookMsgs.at(-1).url, 'https://example.com/detached');
      assert.equal(nativeAnchorClicks.length, 1);

      // Connected target="_blank" anchor with active userActivation -> bridged to openURL.
      hookSandbox.navigator.userActivation.isActive = true;
      const blankAnchor = new MockHTMLAnchorElement('https://example.com/blank-target', { isConnected: true, target: '_blank' });
      blankAnchor.click();
      assert.equal(hookMsgs.at(-1).type, 'openURL');
      assert.equal(hookMsgs.at(-1).url, 'https://example.com/blank-target');

      // Connected anchor with [download] HTTP(S) -> bridged to download with explicit:true.
      const dlAnchor = new MockHTMLAnchorElement('https://example.com/export-file', { isConnected: true, target: '_blank', download: true });
      dlAnchor.click();
      assert.equal(hookMsgs.at(-1).type, 'download');
      assert.equal(hookMsgs.at(-1).url, 'https://example.com/export-file');
      assert.equal(hookMsgs.at(-1).explicit, true);

      // Connected anchor with [download] blob: -> falls through to native click (client-side download).
      const beforeBlobCount = hookMsgs.length;
      const blobDlAnchor = new MockHTMLAnchorElement('blob:https://chatgpt.com/export-csv', { isConnected: true, target: '_blank', download: true });
      blobDlAnchor.click();
      assert.equal(hookMsgs.length, beforeBlobCount);
      assert.equal(nativeAnchorClicks.at(-1), 'blob:https://chatgpt.com/export-csv');

      // Hidden ancestor anchor -> bridged even when connected.
      const hiddenAnchor = new MockHTMLAnchorElement('https://example.com/hidden-link', { isConnected: true, hiddenAncestor: true });
      hiddenAnchor.click();
      assert.equal(hookMsgs.at(-1).type, 'openURL');
      assert.equal(hookMsgs.at(-1).url, 'https://example.com/hidden-link');

      // Credentialed / unsafe anchor -> falls through to native click, never bridged.
      const beforeUnsafe = hookMsgs.length;
      new MockHTMLAnchorElement('https://user:pass@example.com/cred').click();
      new MockHTMLAnchorElement('javascript:alert(1)').click();
      assert.equal(hookMsgs.length, beforeUnsafe);
      assert.equal(nativeAnchorClicks.length, 4);
    }

    // 10) R2 Perf checks: isVisibleRoot avoids getClientRects() on hidden nodes, and
    //     boot() MutationObserver fast-exits on pending.has(document.body) & non-Element nodes.
    {
      let hiddenClientRectCalls = 0;
      const makePerfEl = (tag, { attrs = {}, hidden = false, text = '', children = [], rects = [{ width: 200, height: 40 }], trackRects = false } = {}) => {
        const el = {
          nodeType: 1, tagName: tag.toUpperCase(), parentElement: null, childNodes: [], isConnected: true,
          getAttribute: k => Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null,
          matches: sel => sel.split(',').some(p => {
            const s = p.trim();
            if (s === tag) return true;
            const eq = s.match(/^\[([^=\]]+)="([^"]+)"\]$/);
            if (eq) return attrs[eq[1]] === eq[2];
            const bare = s.match(/^\[([^\]]+)\]$/);
            return bare && (Object.prototype.hasOwnProperty.call(attrs, bare[1]) || (bare[1] === 'hidden' && hidden));
          }),
          closest(sel) {
            for (let cur = this; cur; cur = cur.parentElement) if (cur.matches?.(sel)) return cur;
            return null;
          },
          querySelectorAll(sel) {
            const out = [];
            for (const c of this.childNodes) {
              if (c.nodeType !== 1) continue;
              if (c.matches(sel)) out.push(c);
              out.push(...c.querySelectorAll(sel));
            }
            return out;
          },
          querySelector(sel) { return this.querySelectorAll(sel)[0] || null; },
          contains: t => t === el || el.childNodes.includes(t),
          getClientRects: () => { if (trackRects) hiddenClientRectCalls++; return rects; },
          getBoundingClientRect: () => ({ top: 100 })
        };
        if (text) el.childNodes.push({ nodeType: 3, nodeValue: text });
        for (const c of children) { c.parentElement = el; el.childNodes.push(c); }
        return el;
      };
      const hiddenBody = makePerfEl('div', { attrs: { 'data-assistant-markdown': '' }, hidden: true, trackRects: true, rects: [], children: [makePerfEl('p', { text: 'Hidden' })] });
      const cssHiddenBody = makePerfEl('div', { attrs: { 'data-assistant-markdown': '', 'data-css-none': '1' }, trackRects: true, rects: [], children: [makePerfEl('p', { text: 'CSS Hidden' })] });
      const visibleBody = makePerfEl('div', { attrs: { 'data-assistant-markdown': '' }, children: [makePerfEl('p', { text: 'Visible' })] });
      const turn = makePerfEl('div', { attrs: { 'data-message-author-role': 'assistant' }, children: [hiddenBody, cssHiddenBody, visibleBody] });
      turn.parentElement = { scrollTop: 0, scrollHeight: 800, clientHeight: 400, clientTop: 0, getBoundingClientRect: () => ({ top: 0 }), closest: () => null };
      const prevQSA = sandbox.document.querySelectorAll;
      const prevGCS = sandbox.getComputedStyle;
      sandbox.document.querySelectorAll = sel => sel.includes('[data-message-author-role="assistant"]') ? [turn] : [];
      sandbox.getComputedStyle = el => ({
        overflowY: 'auto',
        display: el?.getAttribute?.('data-css-none') === '1' ? 'none' : 'block',
        visibility: 'visible',
        scrollPaddingTop: '12px'
      });
      const res = bridge.copyLatestResponse();
      assert.equal(res.status, 'ok');
      assert.equal(res.text, 'Visible');
      assert.equal(hiddenClientRectCalls, 0, 'isVisibleRoot checks closest/style before calling getClientRects() on hidden/display:none nodes');
      sandbox.document.querySelectorAll = prevQSA;
      sandbox.getComputedStyle = prevGCS;

      // boot() MutationObserver perf & banner hiding.
      let moCallback = null;
      let nonElementMatchCalls = 0;
      let overflowMatchCalls = 0;
      const bannerStyles = {};
      const bannerLink = {
        nodeType: 1, isConnected: true, childElementCount: 0,
        getBoundingClientRect: () => ({ height: 20, width: 100 }),
        parentElement: {
          nodeType: 1,
          getAttribute: k => k === 'role' ? 'banner' : null,
          getBoundingClientRect: () => ({ height: 60, width: 390 }),
          style: { setProperty: (k, v) => { bannerStyles[k] = v; } }
        },
        closest: () => null,
        matches: sel => sel.includes('apps.apple.com')
      };
      const bodyNode = {
        nodeType: 1, isConnected: true, childElementCount: 1,
        closest: () => null,
        matches: () => false,
        querySelectorAll: () => [bannerLink]
      };
      bannerLink.parentElement.parentElement = bodyNode;
      const timers = [];
      const moSandbox = {
        URL, URLSearchParams, Promise, Proxy, Reflect, HTMLElement: MockHTMLElement,
        AbortController, FileReader: MockFileReader,
        innerWidth: 390,
        location: { hostname: 'chatgpt.com', pathname: '/', search: '', href: 'https://chatgpt.com/' },
        navigator: { userActivation: { isActive: false } },
        performance: { timeOrigin: 1700000000000, now: () => 5000 },
        getComputedStyle: () => ({ position: 'fixed' }),
        MutationObserver: class { constructor(fn) { moCallback = fn; } observe() {} },
        window: { open: () => 'original', webkit: { messageHandlers: { chatWrapper: { postMessage() {} } } }, getSelection: () => '', scrollY: 0 },
        document: { readyState: 'complete', body: bodyNode, activeElement: null, querySelector: () => null, addEventListener() {}, execCommand: () => false },
        addEventListener() {},
        setTimeout: fn => { timers.push(fn); return timers.length; },
        clearTimeout() {}
      };
      vm.runInNewContext(source, moSandbox);
      assert.equal(bannerStyles.display, 'none', 'initial boot hides App Store banner');
      assert.ok(typeof moCallback === 'function');

      // Text nodes must be skipped before closest/matches.
      const textNode = {
        nodeType: 3,
        closest() { nonElementMatchCalls++; return null; },
        matches() { nonElementMatchCalls++; return false; }
      };
      moCallback([{ target: bodyNode, addedNodes: [textNode] }]);
      assert.equal(nonElementMatchCalls, 0, 'MutationObserver skips non-Element nodes before closest/matches');

      // Filling >= 32 pending items promotes document.body; subsequent mutation batch fast-exits.
      const batch = [];
      for (let i = 0; i < 34; i++) {
        batch.push({ nodeType: 1, childElementCount: 1, closest: () => null, matches: () => false });
      }
      moCallback([{ target: bodyNode, addedNodes: batch }]);
      const overflowNode = {
        nodeType: 1, childElementCount: 1,
        closest() { overflowMatchCalls++; return null; },
        matches() { overflowMatchCalls++; return false; }
      };
      moCallback([{ target: bodyNode, addedNodes: [overflowNode] }]);
      assert.equal(overflowMatchCalls, 0, 'MutationObserver fast-exits when pending already has document.body');
      while (timers.length) timers.shift()();
    }

    // M2: HTMLAnchorElement.prototype.click extensions, <aside> & multi-anchor same-URL resolution,
    // data-link / data-external-url, visit() attachment-chip + tagName-less mock fallback,
    // composerVisibility / scroll perf, and window.__chatWrapper.chatLinks().
    {
      // 1) HTMLAnchorElement.prototype.click: case-insensitive / named targets, CSS-hidden,
      //    getClientRects().length === 0 ancestor, and connected [download] without target="_blank".
      let hookNow = 20000;
      const hookMsgs = [], hookListeners = {}, nativeAnchorClicks = [];
      class M2Anchor extends MockHTMLElement {
        constructor(href, {
          isConnected = true, target = '', targetAttr = null, download = false,
          hiddenAncestor = false, ariaHidden = false, style = null, computedStyle = null, clientRects = undefined
        } = {}) {
          super('anchor', null);
          this.href = href;
          this.isConnected = isConnected;
          this.target = target;
          this._targetAttr = targetAttr;
          this._download = download;
          this._hiddenAncestor = hiddenAncestor;
          this._ariaHidden = ariaHidden;
          if (style) this.style = style;
          this._computedStyle = computedStyle;
          if (clientRects !== undefined) this.getClientRects = () => clientRects;
        }
        getAttribute(k) {
          if (k === 'target') return this._targetAttr;
          return null;
        }
        hasAttribute(k) { return k === 'download' && this._download; }
        closest(sel) {
          if (this._hiddenAncestor && sel.includes('[hidden]')) return {};
          if (this._ariaHidden && sel.includes('[aria-hidden="true"]')) return {};
          return super.closest(sel);
        }
      }
      M2Anchor.prototype.click = function() { nativeAnchorClicks.push(this.href); };
      const hookSandbox = {
        URL, URLSearchParams, Promise, Proxy, Reflect,
        HTMLElement: MockHTMLElement,
        HTMLAnchorElement: M2Anchor,
        AbortController, FileReader: MockFileReader,
        getComputedStyle: el => el._computedStyle || { display: 'inline', visibility: 'visible' },
        location: { hostname: 'chatgpt.com', pathname: '/', search: '', href: 'https://chatgpt.com/' },
        navigator: { userActivation: { isActive: true } },
        performance: { timeOrigin: 1700000000000, now: () => hookNow },
        window: {
          open: () => 'original',
          webkit: { messageHandlers: { chatWrapper: { postMessage: m => hookMsgs.push(m) } } },
          getSelection: () => '', scrollY: 0
        },
        document: { readyState: 'loading', activeElement: null, querySelector: () => null, addEventListener() {}, execCommand: () => false },
        addEventListener(name, fn) { (hookListeners[name] ||= []).push(fn); },
        setTimeout, clearTimeout
      };
      vm.runInNewContext(source, hookSandbox);

      // Uppercase _BLANK, _new, named window target, and getAttribute('target') fallback -> bridged.
      for (const [label, opts] of [
        ['uppercase _BLANK', { target: '_BLANK' }],
        ['_new target', { target: '_new' }],
        ['named target', { target: 'external_tab' }],
        ['attr target fallback', { target: '', targetAttr: 'EXTERNAL' }],
        ['inline style.display=none', { style: { display: 'none' } }],
        ['inline style.visibility=hidden', { style: { visibility: 'hidden' } }],
        ['computed display=none', { computedStyle: { display: 'none', visibility: 'visible' } }],
        ['computed visibility=hidden', { computedStyle: { display: 'inline', visibility: 'hidden' } }],
        ['aria-hidden ancestor', { ariaHidden: true }],
        ['display:none ancestor via empty getClientRects', { clientRects: [] }]
      ]) {
        const beforeNative = nativeAnchorClicks.length;
        const url = `https://example.com/${encodeURIComponent(label)}`;
        new M2Anchor(url, opts).click();
        assert.equal(hookMsgs.at(-1).type, 'openURL', `M2 anchor click bridged for ${label}`);
        assert.equal(hookMsgs.at(-1).url, url);
        assert.equal(nativeAnchorClicks.length, beforeNative, `native click skipped for ${label}`);
      }

      // Connected visible _self / _parent / _top -> native click runs (not bridged).
      for (const sameFrameTarget of ['', '_self', '_SELF', '_parent', '_top']) {
        const beforeMsg = hookMsgs.length;
        const url = `https://example.com/same-${sameFrameTarget || 'empty'}`;
        new M2Anchor(url, { target: sameFrameTarget, clientRects: [{ width: 50, height: 18 }] }).click();
        assert.equal(hookMsgs.length, beforeMsg, `target=${sameFrameTarget} stays native`);
        assert.equal(nativeAnchorClicks.at(-1), url);
      }

      // Connected [download] without target="_blank": HTTP(S) bridges explicitly, blob: falls through to native.
      new M2Anchor('https://example.com/export-no-target', { target: '', download: true, clientRects: [{ width: 50, height: 18 }] }).click();
      assert.equal(hookMsgs.at(-1).type, 'download');
      assert.equal(hookMsgs.at(-1).url, 'https://example.com/export-no-target');
      assert.equal(hookMsgs.at(-1).explicit, true);

      const beforeBlobMsg = hookMsgs.length;
      new M2Anchor('blob:https://chatgpt.com/local-csv', { target: '', download: true, clientRects: [{ width: 50, height: 18 }] }).click();
      assert.equal(hookMsgs.length, beforeBlobMsg, 'blob [download] falls through to native click');
      assert.equal(nativeAnchorClicks.at(-1), 'blob:https://chatgpt.com/local-csv');

      // 2) Link & button resolution: data-link, data-external-url, <aside> citation buttons,
      //    and multi-anchor same-URL vs multi-destination wrappers.
      for (const [tag, extraAttrs, url] of [
        ['button', { 'data-link': 'https://example.com/btn-data-link' }, 'https://example.com/btn-data-link'],
        ['button', { 'data-external-url': 'https://example.com/btn-ext-url' }, 'https://example.com/btn-ext-url'],
        ['div', { role: 'button', 'data-link': 'https://example.com/role-btn-link' }, 'https://example.com/role-btn-link'],
        ['div', { role: 'button', 'data-external-url': 'https://example.com/role-ext-url' }, 'https://example.com/role-ext-url'],
        ['span', { role: 'link', 'data-link': 'https://example.com/role-link-data-link' }, 'https://example.com/role-link-data-link'],
        ['a', { href: '#', 'data-external-url': 'https://example.com/anchor-ext-fallback' }, 'https://example.com/anchor-ext-fallback']
      ]) {
        const el = makeDomNode(tag, { attrs: extraAttrs, href: tag === 'a' ? 'https://chatgpt.com/#' : undefined, parent: main });
        assert.equal(click(el).defaultPrevented, true, `resolved ${tag} with ${Object.keys(extraAttrs).join(',')}`);
        assert.equal(messages.at(-1).type, 'openURL');
        assert.equal(messages.at(-1).url, url);
      }

      // <aside> Sources drawer citation button & multi-anchor same-URL wrapper.
      const asideEl = makeDomNode('aside', { parent: main });
      const asideBtn = makeDomNode('button', {
        parent: asideEl,
        children: [makeDomNode('a', { attrs: { href: 'https://example.com/aside-source' }, href: 'https://example.com/aside-source' })]
      });
      assert.equal(click(asideBtn).defaultPrevented, true, '<aside> citation button wrapping anchor must open');
      assert.equal(messages.at(-1).url, 'https://example.com/aside-source');

      const sameUrlCardBtn = makeDomNode('button', {
        parent: asideEl,
        children: [
          makeDomNode('a', { attrs: { href: '#' }, href: 'https://chatgpt.com/#' }),
          makeDomNode('a', { attrs: { href: 'https://example.com/citation' }, href: 'https://example.com/citation' }),
          makeDomNode('a', { attrs: { href: 'https://example.com/citation' }, href: 'https://example.com/citation' })
        ]
      });
      assert.equal(click(sameUrlCardBtn).defaultPrevented, true, 'multi-anchor same-URL + placeholder button opens unique destination');
      assert.equal(messages.at(-1).url, 'https://example.com/citation');

      const sameUrlRoleLink = makeDomNode('div', {
        attrs: { role: 'link' },
        parent: main,
        children: [
          makeDomNode('a', { attrs: { href: 'https://example.com/role-same' }, href: 'https://example.com/role-same' }),
          makeDomNode('a', { attrs: { href: 'https://example.com/role-same' }, href: 'https://example.com/role-same' })
        ]
      });
      assert.equal(click(sameUrlRoleLink).defaultPrevented, true, '[role="link"] wrapping two identical anchors resolves');
      assert.equal(messages.at(-1).url, 'https://example.com/role-same');

      const multiWithDownloadBtn = makeDomNode('button', {
        parent: main,
        children: [
          makeDomNode('a', { attrs: { href: 'https://example.com/same' }, href: 'https://example.com/same' }),
          makeDomNode('a', { attrs: { href: 'https://example.com/same', download: '' }, href: 'https://example.com/same' })
        ]
      });
      assert.equal(click(multiWithDownloadBtn).defaultPrevented, false, 'multi-anchor wrapper with [download] rejected');

      // 3) visit() <button data-testid="attachment-chip"> + minimal tagName-less mock fallback.
      {
        const prevQSA = sandbox.document.querySelectorAll;
        const prevGCS = sandbox.getComputedStyle;
        const prevTitle = sandbox.document.title;
        const chatPane = scrollerFor(2000, 400);
        chatPane.matches = sel => sel.includes('main');
        sandbox.getComputedStyle = () => ({ overflowY: 'auto', display: 'block', visibility: 'visible', whiteSpace: 'normal', scrollPaddingTop: '12px' });

        // Attachment chip <button data-testid="attachment-chip"> must be evaluated BEFORE BUTTON chrome fast-path.
        const makePlainEl = (tag, { attrs = {}, children = [], text = '', parent = null, y = 100 } = {}) => {
          const el = {
            nodeType: 1, parentElement: parent, childNodes: [], isConnected: true,
            ...(tag ? { tagName: tag.toUpperCase() } : {}),
            get textContent() { return this.childNodes.map(c => c.nodeType === 3 ? (c.nodeValue || '') : c.textContent).join(''); },
            getAttribute: k => Object.prototype.hasOwnProperty.call(attrs, k) ? attrs[k] : null,
            matches(sel) {
              return sel.split(',').some(p => {
                const s = p.trim();
                if (tag && s === tag) return true;
                if (this._mockMatchTag && s === this._mockMatchTag) return true;
                const eq = s.match(/^([a-z0-9]*)?\[([^=$*\]]+)="([^"]+)"\]$/);
                if (eq) return (!eq[1] || eq[1] === tag || eq[1] === this._mockMatchTag) && attrs[eq[2]] === eq[3];
                const contains = s.match(/^\[([^=\]]+)\*="([^"]+)"\]$/);
                if (contains) return typeof attrs[contains[1]] === 'string' && attrs[contains[1]].includes(contains[2]);
                const bare = s.match(/^\[([^\]]+)\]$/);
                return !!(bare && Object.prototype.hasOwnProperty.call(attrs, bare[1]));
              });
            },
            closest(sel) { for (let c = this; c; c = c.parentElement) if (c.matches?.(sel)) return c; return null; },
            querySelectorAll(sel) {
              const out = [];
              for (const c of this.childNodes) {
                if (c.nodeType !== 1) continue;
                if (c.matches(sel)) out.push(c);
                out.push(...c.querySelectorAll(sel));
              }
              return out;
            },
            querySelector(sel) { return this.querySelectorAll(sel)[0] || null; },
            contains: t => t === el || el.childNodes.includes(t),
            getClientRects: () => [{ width: 200, height: 40 }],
            getBoundingClientRect: () => ({ top: y + 40 })
          };
          if (text) el.childNodes.push({ nodeType: 3, nodeValue: text });
          for (const c of children) { if (c.nodeType === 1) c.parentElement = el; el.childNodes.push(c); }
          return el;
        };
        const chipTurn = makePlainEl('div', {
          attrs: { 'data-message-author-role': 'user' }, parent: chatPane, y: 100,
          children: [makePlainEl('div', {
            attrs: { 'data-user-message-bubble': '' },
            children: [makePlainEl('button', { attrs: { 'data-testid': 'attachment-chip' }, text: 'spec.pdf' })]
          })]
        });
        // Minimal tagName-less mock fallback turn testing h2, blockquote, ul/li, hr, br, inline code, pre/code, and button chrome.
        const noTagNode = (mockTag, opts = {}) => {
          const el = makePlainEl('', opts);
          el._mockMatchTag = mockTag;
          return el;
        };
        const noTagTurn = makePlainEl('div', {
          attrs: { 'data-message-author-role': 'assistant' }, parent: chatPane, y: 200,
          children: [makePlainEl('div', {
            attrs: { 'data-assistant-markdown': '' },
            children: [
              noTagNode('h2', { text: 'Heading' }),
              noTagNode('blockquote', { children: [noTagNode('p', { text: 'Quote' })] }),
              noTagNode('ul', { children: [noTagNode('li', { children: [{ nodeType: 3, nodeValue: 'Line1' }, noTagNode('br'), { nodeType: 3, nodeValue: 'Line2' }] })] }),
              noTagNode('hr'),
              noTagNode('p', { children: [{ nodeType: 3, nodeValue: 'Run ' }, noTagNode('code', { text: 'x()' })] }),
              noTagNode('pre', { children: [noTagNode('code', { text: 'let a = 1' })] }),
              noTagNode('button', { text: 'Copy' })
            ]
          })]
        });
        sandbox.document.querySelectorAll = sel => {
          if (sel.includes('[data-message-author-role="user"]')) return [chipTurn];
          if (sel.includes('[data-message-author-role="assistant"]')) return [noTagTurn];
          return [];
        };
        sandbox.document.title = 'Perf Fallback Test';
        const fallbackExport = bridge.exportConversation('You', 'ChatGPT');
        assert.equal(fallbackExport.status, 'ok');
        assert.equal(fallbackExport.turnCount, 2);
        assert.ok(fallbackExport.markdown.includes('## You\n\n[Attachment]'), '<button data-testid="attachment-chip"> sets hasAttachment before BUTTON chrome fast-path');
        assert.ok(fallbackExport.markdown.includes('## Heading\n> Quote\n- Line1\nLine2\n---\nRun `x()`\n```\nlet a = 1\n```'), 'minimal tagName-less mock falls back to matches() cleanly');
        assert.ok(!fallbackExport.markdown.includes('Copy'), 'tagName-less button chrome still stripped');
        sandbox.document.querySelectorAll = prevQSA;
        sandbox.getComputedStyle = prevGCS;
        sandbox.document.title = prevTitle;
      }

      // 4) composerVisibility hasElementNode & scroll nodeType fast-path.
      {
        let cvMutationCb = null, cvQueryCalls = 0;
        const cvEditor = { nodeType: 1, matches: () => false, closest: () => null, getClientRects: () => [{}], contains: () => false, getAttribute: () => null, setAttribute() {}, removeAttribute() {} };
        const cvSandbox = {
          location: { hostname: 'chatgpt.com' },
          document: {
            documentElement: {}, head: null, activeElement: null,
            getElementById: () => ({ id: 'native-composer-visibility-style' }),
            createElement: () => ({ id: '', textContent: '' }),
            querySelectorAll: () => { cvQueryCalls++; return [cvEditor]; }
          },
          MutationObserver: class { constructor(fn) { cvMutationCb = fn; } observe() {} disconnect() {} },
          requestAnimationFrame: fn => fn(),
          window: {}
        };
        vm.runInNewContext(composerVisibilitySource, cvSandbox);
        cvSandbox.window.__nativeComposerVisibility(true);
        const beforeTextMutations = cvQueryCalls;
        let textClosestCalls = 0;
        const textTarget = { nodeType: 1, closest: () => { textClosestCalls++; return null; } };
        cvMutationCb([{ type: 'childList', target: textTarget, addedNodes: [{ nodeType: 3 }], removedNodes: [{ nodeType: 3 }] }]);
        assert.equal(textClosestCalls, 0, 'composerVisibility skips text-only childList mutations via hasElementNode');
        assert.equal(cvQueryCalls, beforeTextMutations);

        // scroll listener checks nodeType === 1 fast-path without invoking Element[Symbol.hasInstance].
        const prevElement = sandbox.Element;
        const prevPath = sandbox.location.pathname;
        let hasInstanceCalls = 0;
        sandbox.Element = class { static [Symbol.hasInstance]() { hasInstanceCalls++; return false; } };
        sandbox.location.pathname = '/gpts';
        emit('scroll', { nodeType: 9, closest() { throw new Error('document should not call closest'); } });
        emit('scroll', { nodeType: 1, isConnected: true, scrollHeight: 500, clientHeight: 200, scrollTop: 10 });
        assert.equal(hasInstanceCalls, 0, 'scroll listener uses nodeType fast-path for DOM nodes');
        sandbox.location.pathname = prevPath;
        sandbox.Element = prevElement;
      }

      // 5) window.__chatWrapper.chatLinks(): discovery, deduplication, title-upgrade, filtering, and 200-cap.
      {
        const prevBody = sandbox.document.body;
        const prevQSA = sandbox.document.querySelectorAll;
        const prevGCS = sandbox.getComputedStyle;
        sandbox.getComputedStyle = el => el._computedStyle || { display: 'block', visibility: 'visible' };

        const makeLinkEl = (tag, { attrs = {}, href = undefined, text = '', parent = null, disabled = false, style = null, computedStyle = null, children = [] } = {}) => {
          const el = makeDomNode(tag, { attrs, href, parent, disabled, children });
          if (style) el.style = style;
          if (computedStyle) el._computedStyle = computedStyle;
          Object.defineProperty(el, 'textContent', {
            get() {
              if (text) return text;
              return (this.childNodes || []).map(c => c.nodeType === 3 ? (c.nodeValue || '') : (c.textContent || '')).join('');
            }
          });
          return el;
        };

        const chatBody = makeLinkEl('body');
        const transcriptDiv = makeLinkEl('div', { parent: chatBody });
        const asideDrawer = makeLinkEl('aside', { parent: chatBody });
        const formBox = makeLinkEl('form', { parent: chatBody });
        const composerBox = makeLinkEl('div', { attrs: { 'data-testid': 'composer' }, parent: chatBody });
        const headerBox = makeLinkEl('header', { parent: chatBody });
        const navBox = makeLinkEl('nav', { parent: chatBody });
        const editableBox = makeLinkEl('div', { attrs: { contenteditable: 'true' }, parent: chatBody });
        const hiddenBox = makeLinkEl('div', { attrs: { hidden: '' }, parent: chatBody });
        const inertBox = makeLinkEl('div', { attrs: { inert: '' }, parent: chatBody });
        const ariaHiddenBox = makeLinkEl('div', { attrs: { 'aria-hidden': 'true' }, parent: chatBody });

        // Valid external links (including duplicate title-upgrade, descriptive preservation, 160-char truncation, www. strip).
        const l1RawUrl = makeLinkEl('a', { attrs: { href: 'https://www.example.com/guide' }, href: 'https://www.example.com/guide', text: 'https://www.example.com/guide', parent: transcriptDiv });
        const l1Better = makeLinkEl('a', { attrs: { href: 'https://www.example.com/guide' }, href: 'https://www.example.com/guide', text: '  Official   Guide  ', parent: asideDrawer });
        const l2Descriptive = makeLinkEl('a', { attrs: { href: 'https://docs.swift.org/book' }, href: 'https://docs.swift.org/book', text: 'Swift Book', parent: transcriptDiv });
        const l2Later = makeLinkEl('a', { attrs: { href: 'https://docs.swift.org/book' }, href: 'https://docs.swift.org/book', text: 'Another Label', parent: transcriptDiv });
        const l3BtnDataLink = makeLinkEl('button', { attrs: { 'data-link': 'https://news.ycombinator.com/item?id=1', 'aria-label': 'HN Discussion' }, parent: asideDrawer });
        const l4RoleBtnExt = makeLinkEl('div', { attrs: { role: 'button', 'data-external-url': 'https://developer.apple.com/documentation' }, text: 'Apple Docs', parent: transcriptDiv });
        const l5SvgAnchor = makeLinkEl('a', { attrs: { 'xlink:href': 'https://example.org/diagram' }, href: { baseVal: 'https://example.org/diagram' }, attrs2: {}, text: 'SVG Diagram', parent: transcriptDiv });
        const l6WrappedEmpty = makeLinkEl('button', {
          attrs: { 'aria-label': 'Wrapped Action Label' },
          parent: transcriptDiv,
          children: [makeLinkEl('a', { attrs: { href: 'https://example.net/wrapped-only' }, href: 'https://example.net/wrapped-only' })]
        });
        const l7LongTitle = makeLinkEl('a', { attrs: { href: 'https://example.com/long' }, href: 'https://example.com/long', text: 'A'.repeat(200), parent: transcriptDiv });

        // Direct downloads: extension, signed rscd, internal ChatGPT file download, and [download] attr.
        const d1Pdf = makeLinkEl('a', { attrs: { href: 'https://cdn.example.com/report.pdf' }, href: 'https://cdn.example.com/report.pdf', text: 'Report PDF', parent: transcriptDiv });
        const d2Signed = makeLinkEl('a', { attrs: { href: 'https://s3.amazonaws.com/bucket/item?rscd=attachment%3B%20filename%3Dx.csv' }, href: 'https://s3.amazonaws.com/bucket/item?rscd=attachment%3B%20filename%3Dx.csv', text: 'CSV Export', parent: transcriptDiv });
        const d3ChatGPTFile = makeLinkEl('a', { attrs: { href: 'https://chatgpt.com/backend-api/files/file-9/download' }, href: 'https://chatgpt.com/backend-api/files/file-9/download', text: 'Generated File', parent: transcriptDiv });
        const d4AttrDownload = makeLinkEl('a', { attrs: { href: 'https://example.com/custom-export', download: '' }, href: 'https://example.com/custom-export', text: 'Export', parent: transcriptDiv });

        // App schemes.
        const a1Mail = makeLinkEl('a', { attrs: { href: 'mailto:team@example.com' }, href: 'mailto:team@example.com', text: 'Email Team', parent: transcriptDiv });
        const a2Tel = makeLinkEl('button', { attrs: { 'data-url': 'tel:+15551234567' }, parent: transcriptDiv });

        // Rejected items: excluded containers, hidden CSS, disabled, internal non-download, OAuth, credentialed, unsafe.
        const rejected = [
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-form' }, href: 'https://example.com/in-form', text: 'Form', parent: formBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-composer' }, href: 'https://example.com/in-composer', text: 'Composer', parent: composerBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-header' }, href: 'https://example.com/in-header', text: 'Header', parent: headerBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-nav' }, href: 'https://example.com/in-nav', text: 'Nav', parent: navBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-editable' }, href: 'https://example.com/in-editable', text: 'Editable', parent: editableBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-hidden' }, href: 'https://example.com/in-hidden', text: 'Hidden', parent: hiddenBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-inert' }, href: 'https://example.com/in-inert', text: 'Inert', parent: inertBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/in-aria-hidden' }, href: 'https://example.com/in-aria-hidden', text: 'AriaHidden', parent: ariaHiddenBox }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/style-none' }, href: 'https://example.com/style-none', text: 'StyleNone', style: { display: 'none' }, parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'https://example.com/css-vis-hidden' }, href: 'https://example.com/css-vis-hidden', text: 'VisHidden', computedStyle: { display: 'inline', visibility: 'hidden' }, parent: transcriptDiv }),
          makeLinkEl('button', { attrs: { 'data-href': 'https://example.com/disabled-btn' }, text: 'Disabled', disabled: true, parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'https://chatgpt.com/c/12345' }, href: 'https://chatgpt.com/c/12345', text: 'Internal Chat', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'https://openai.com/research' }, href: 'https://openai.com/research', text: 'OpenAI Internal', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'https://accounts.google.com/o/oauth2/v2/auth?client_id=1' }, href: 'https://accounts.google.com/o/oauth2/v2/auth?client_id=1', text: 'Google OAuth', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'https://user:pass@example.com/secret' }, href: 'https://user:pass@example.com/secret', text: 'Cred', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'javascript:alert(1)' }, href: 'javascript:alert(1)', text: 'JS', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'data:text/html,hi' }, href: 'data:text/html,hi', text: 'Data', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'file:///etc/passwd' }, href: 'file:///etc/passwd', text: 'File', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'vbscript:msgbox(1)' }, href: 'vbscript:msgbox(1)', text: 'VBS', parent: transcriptDiv }),
          makeLinkEl('a', { attrs: { href: 'blob:https://chatgpt.com/abc', download: '' }, href: 'blob:https://chatgpt.com/abc', text: 'BlobDL', parent: transcriptDiv })
        ];

        const allCandidates = [
          l1RawUrl, l2Descriptive, l2Later, l3BtnDataLink, l4RoleBtnExt, l5SvgAnchor,
          l6WrappedEmpty.childNodes[0], l7LongTitle, d1Pdf, d2Signed, d3ChatGPTFile, d4AttrDownload,
          a1Mail, a2Tel, l1Better, ...rejected
        ];
        chatBody.querySelectorAll = () => allCandidates;
        sandbox.document.body = chatBody;

        const linksRes = bridge.chatLinks();
        assert.equal(linksRes.items.length, 13, 'chatLinks returns 13 deduplicated valid items');
        assert.deepEqual({ ...linksRes.items[0] }, {
          url: 'https://www.example.com/guide',
          title: 'Official Guide',
          host: 'example.com',
          isDownload: false,
          isAppScheme: false
        }, 'URL-only title is upgraded by later descriptive duplicate in <aside> while preserving DOM order & stripping www.');
        assert.equal(linksRes.items[1].title, 'Swift Book', 'already descriptive title is not overwritten by later duplicate');
        assert.equal(linksRes.items[2].url, 'https://news.ycombinator.com/item?id=1');
        assert.equal(linksRes.items[2].title, 'HN Discussion');
        assert.equal(linksRes.items[3].url, 'https://developer.apple.com/documentation');
        assert.equal(linksRes.items[4].url, 'https://example.org/diagram');
        assert.equal(linksRes.items[5].title, 'Wrapped Action Label', 'enclosing button aria-label used as fallback title');
        assert.equal(linksRes.items[6].title.length, 160, 'title truncated to 160 chars');
        assert.ok(linksRes.items[6].title.endsWith('…'));
        assert.equal(linksRes.items[7].isDownload, true, 'PDF marked as download');
        assert.equal(linksRes.items[8].isDownload, true, 'rscd=attachment marked as download');
        assert.equal(linksRes.items[9].isDownload, true, 'chatgpt.com /backend-api/files/.../download included as download');
        assert.equal(linksRes.items[10].isDownload, true, '[download] attribute marked as download');
        assert.equal(linksRes.items[11].isAppScheme, true, 'mailto marked as app scheme');
        assert.equal(linksRes.items[11].isDownload, false);
        assert.equal(linksRes.items[12].url, 'tel:+15551234567');
        assert.equal(linksRes.items[12].host, 'tel:+15551234567');
        assert.equal(linksRes.items[12].title, 'tel:+15551234567', 'empty app-scheme label falls back to host summary');

        // 200-item cap check.
        const many = [];
        for (let i = 0; i < 230; i++) {
          many.push(makeLinkEl('a', { attrs: { href: `https://example.com/item-${i}` }, href: `https://example.com/item-${i}`, text: `Item ${i}`, parent: transcriptDiv }));
        }
        chatBody.querySelectorAll = () => many;
        const capped = bridge.chatLinks();
        assert.equal(capped.items.length, 200, 'chatLinks caps results at 200 items');
        assert.equal(capped.items[0].url, 'https://example.com/item-0');
        assert.equal(capped.items[199].url, 'https://example.com/item-199');

        sandbox.document.body = prevBody;
        sandbox.document.querySelectorAll = prevQSA;
        sandbox.getComputedStyle = prevGCS;
      }
    }
  }

  // Verify 100% zero-waste localization parity across Swift sources and .strings bundles.
  const parseStrings = filePath => {
    const raw = fs.readFileSync(filePath, 'utf8');
    const map = new Map();
    for (const line of raw.split(/\r?\n/)) {
      const trimmed = line.trim();
      if (!trimmed) continue;
      const m = trimmed.match(/^"((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;$/);
      assert.ok(m, `Invalid .strings syntax in ${filePath}: ${line}`);
      assert.ok(!map.has(m[1]), `Duplicate localization key in ${filePath}: ${m[1]}`);
      assert.ok(m[2].length > 0, `Empty translation in ${filePath}: ${m[1]}`);
      map.set(m[1], m[2]);
    }
    return map;
  };
  const enStrings = parseStrings('Resources/en.lproj/Localizable.strings');
  const viStrings = parseStrings('Resources/vi.lproj/Localizable.strings');
  const enPlist = parseStrings('Resources/en.lproj/InfoPlist.strings');
  const viPlist = parseStrings('Resources/vi.lproj/InfoPlist.strings');
  for (const plistKey of ['NSMicrophoneUsageDescription', 'NSCameraUsageDescription', 'NSPhotoLibraryAddUsageDescription']) {
    assert.ok(enPlist.has(plistKey), `Missing ${plistKey} in en InfoPlist.strings`);
    assert.ok(viPlist.has(plistKey), `Missing ${plistKey} in vi InfoPlist.strings`);
  }
  const projectYml = fs.readFileSync('project.yml', 'utf8');
  assert.ok(projectYml.includes('INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription'), 'project.yml must declare NSPhotoLibraryAddUsageDescription');
  assert.ok(/knownRegions:\s*\r?\n\s*-\s*en\s*\r?\n\s*-\s*vi/.test(projectYml), 'project.yml must declare en and vi knownRegions');
  assert.ok(/sources:\s*(?:\r?\n\s*-\s*[^\r\n]+)*\r?\n\s*-\s*Resources\b/.test(projectYml), 'project.yml must include Resources under sources');
  assert.ok(!/^\s*resources:/m.test(projectYml), 'project.yml must not use invalid top-level target resources key');

  const referencedKeys = new Set(['Image', 'File', 'Link', 'Text']);
  for (const file of fs.readdirSync('Sources').filter(f => f.endsWith('.swift'))) {
    const code = fs.readFileSync('Sources/' + file, 'utf8');
    for (const m of code.matchAll(/NSLocalizedString\("([^"]+)"/g)) referencedKeys.add(m[1]);
    for (const m of code.matchAll(/showNotice\("([^"]+)"/g)) referencedKeys.add(m[1]);
    for (const m of code.matchAll(/button\("[^"]+",\s*"([^"]+)"/g)) referencedKeys.add(m[1]);
    for (const m of code.matchAll(/titleKey:\s*"([^"]+)"/g)) referencedKeys.add(m[1]);
    for (const m of code.matchAll(/\(\.[a-zA-Z]+,\s*"([^"]+)",\s*"[^"]+",\s*"toolbar\./g)) referencedKeys.add(m[1]);
    for (const m of code.matchAll(/return "(Wide|Ultra Wide|Telephoto)"/g)) referencedKeys.add(m[1]);
    for (const m of code.matchAll(/NSLocalizedString\(pasting \? "([^"]+)" : "([^"]+)"/g)) {
      referencedKeys.add(m[1]); referencedKeys.add(m[2]);
    }
    for (const m of code.matchAll(/NSLocalizedString\(docked \? \(composerHidden \? "([^"]+)" : "([^"]+)"\) : \(expanded \? "([^"]+)" : "([^"]+)"\)/g)) {
      referencedKeys.add(m[1]); referencedKeys.add(m[2]); referencedKeys.add(m[3]); referencedKeys.add(m[4]);
    }
    for (const m of code.matchAll(/NSLocalizedString\(expanded \? "([^"]+)" : "([^"]+)"/g)) {
      referencedKeys.add(m[1]); referencedKeys.add(m[2]);
    }
    for (const m of code.matchAll(/titleKey:\s*composerHidden\s*\?\s*"([^"]+)"\s*:\s*"([^"]+)"/g)) {
      referencedKeys.add(m[1]); referencedKeys.add(m[2]);
    }
  }
  for (const key of referencedKeys) {
    assert.ok(enStrings.has(key), `Missing key in en Localizable.strings: ${key}`);
    assert.ok(viStrings.has(key), `Missing key in vi Localizable.strings: ${key}`);
  }
  for (const key of enStrings.keys()) {
    assert.ok(referencedKeys.has(key), `Unused dead key in en Localizable.strings: ${key}`);
  }
  for (const key of viStrings.keys()) {
    assert.ok(referencedKeys.has(key), `Unused dead key in vi Localizable.strings: ${key}`);
  }

  console.log('Download, links, OAuth, image preview, rich copy/share, focused paste, scroll & localization parity checks: PASS');
})().catch(error => {console.error(error); process.exitCode = 1;});
