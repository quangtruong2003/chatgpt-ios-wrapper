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
  location: {hostname:'chatgpt.com', pathname:'/', href:'https://chatgpt.com/'},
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
  viewport.height=680;c.innerHeight=680;events.resize();
  c.window.__nativeDockGeometry(false);
  advance(1000);frame();
  assert.equal(reports.length,2,'disable cancels pending work');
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
  const list=bridge.responseList();
  assert.deepEqual(Array.from(list.items,x=>x.index),[2,1,0]);
  assert.deepEqual(Array.from(list.items,x=>x.preview),['Latest prompt','Middle prompt','Old prompt']);
  reverse.scrollTop=0;
  assert.equal(bridge.selectResponse(list.ticket,1),'jumped');
  assert.equal(reverse.scrollTop,-1412,'list selection jumps straight to middle');
  assert.equal(bridge.selectResponse(list.ticket,0),'not-found','ticket is one-shot');
  const stale=bridge.responseList();
  sandbox.location.pathname='/c/different-chat';
  assert.equal(bridge.selectResponse(stale.ticket,0),'not-found','stale selection cannot scroll another chat');
  replies=[assistant];
  assert.equal(bridge.previousResponse(),'not-found','assistant-only chat has no sent messages');
  assert.equal(bridge.responseList().items.length,0);
  delete sandbox.document.querySelectorAll;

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
