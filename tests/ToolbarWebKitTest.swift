import AppKit
import WebKit
import Foundation
import Network

@main
@MainActor
struct ToolbarWebKitTest {
    enum Failure: Error { case timeout(String), assertion(String) }

    static func wait(_ label: String, _ predicate: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(20)
        while !predicate() {
            guard Date() < deadline else { throw Failure.timeout(label) }
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.025))
        }
    }

    static func js(_ web: WKWebView, _ code: String, arguments: [String: Any] = [:], line: UInt = #line) throws -> Any {
        var result: Result<Any, Error>?
        web.callAsyncJavaScript(code, arguments: arguments, in: nil, in: .page) { result = $0 }
        try wait("JavaScript (line \(line))") { result != nil }
        do {
            return try result!.get()
        } catch {
            throw Failure.assertion("JavaScript failed at line \(line): \(error)")
        }
    }

    static func require(_ condition: Bool, _ label: String) throws {
        guard condition else { throw Failure.assertion(label) }
    }

    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let swift = try String(contentsOfFile: "Sources/WebScripts.swift", encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
        guard let first = swift.range(of: "static let page = #\"\"\"\n"),
              let last = swift.range(of: "\n    \"\"\"#", range: first.upperBound..<swift.endIndex) else {
            throw Failure.assertion("Cannot locate production page script")
        }
        // The fixture is local, not a real account. Only relax the production origin
        // checks in this test copy; all composer logic remains the actual source.
        let script = String(swift[first.upperBound..<last.lowerBound])
            .replacingOccurrences(of: "if (location.hostname !== 'chatgpt.com') return;", with: "")
            .replacingOccurrences(of: "const parts=path.split('/').filter(Boolean);", with: "if (path.endsWith('/two.html')) return true; const parts=path.split('/').filter(Boolean);")
            .replacingOccurrences(of: "if (!e.isTrusted) return;", with: "if (!e.isTrusted && !window.__allowSyntheticClick) return;")
            .replacingOccurrences(of: "if (location.protocol && location.protocol !== 'https:') return false;", with: "")
            .replacingOccurrences(of: "if (location.protocol && location.protocol !== 'https:') return 'page-changed';", with: "")
        guard let visibilityStart = swift.range(of: "static let composerVisibility = #\"\"\"\n"),
              let visibilityEnd = swift.range(of: "\n    \"\"\"#", range: visibilityStart.upperBound..<swift.endIndex) else {
            throw Failure.assertion("Cannot locate production composer visibility script")
        }
        let visibilityScript = String(swift[visibilityStart.upperBound..<visibilityEnd.lowerBound])
            .replacingOccurrences(of: "if (location.hostname !== 'chatgpt.com') return;", with: "")
        guard let geometryStart = swift.range(of: "static let dockGeometry = #\"\"\"\n"),
              let geometryEnd = swift.range(of: "\n    \"\"\"#", range: geometryStart.upperBound..<swift.endIndex) else {
            throw Failure.assertion("Cannot locate production dock geometry script")
        }
        let geometryScript = String(swift[geometryStart.upperBound..<geometryEnd.lowerBound])
            .replacingOccurrences(of: "if (location.hostname !== 'chatgpt.com') return;", with: "")
            .replacingOccurrences(of: "const handler = window.webkit?.messageHandlers?.chatWrapper;",
                                  with: "const handler = window.geometrySink;")
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let messageSink = ScriptMessageSink()
        config.userContentController.add(messageSink, name: "chatWrapper")
        config.userContentController.addUserScript(WKUserScript(source: geometryScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source: visibilityScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source:script,injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        let web = WKWebView(frame:NSRect(x:0,y:0,width:390,height:680),configuration:config)
        let window = NSWindow(contentRect:web.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.contentView = web
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let one = folder.appendingPathComponent("one.html")
        let two = folder.appendingPathComponent("two.html")
        let fixture = """
        <!doctype html><html><body style="background:white">
        <main><div id="prompt-textarea" contenteditable="true" style="font:24px sans-serif">Hello world</div></main>
        <script>
        window.inputs=0;
        document.addEventListener('input',()=>window.inputs++);
        window.openedURLs=[];
        window.open=url=>{window.openedURLs.push(String(url));return {closed:false};};
        </script>
        </body></html>
        """
        try fixture.write(to:one,atomically:true,encoding:.utf8)
        try "<html><body><main style='height:200px;overflow-y:auto'>Second page</main></body></html>"
            .write(to:two,atomically:true,encoding:.utf8)
        let delegate = LoadDelegate()
        web.navigationDelegate = delegate
        web.loadFileURL(one,allowingReadAccessTo:folder)
        try wait("first page") { delegate.finished }
        try require((try js(web,"window.__chatWrapper.restore(location.pathname, 200); return window.__chatWrapper.position() === null;") as? Bool) == true,"Non-conversation pages do not restore offsets")
        try require((try js(web,"return typeof window.__chatWrapper?.pasteText === 'function'") as? Bool) == true,"Production paste helper is present")
        try require((try js(web,"window.__nativeComposerVisibility(true); return document.querySelector('#prompt-textarea').getClientRects().length===0;") as? Bool) == true,"Docked toolbar hides composer")
        try require((try js(web,"""
            const original = document.querySelectorAll;
            let scans = 0;
            document.querySelectorAll = function(...args) { scans++; return original.apply(this,args); };
            const turn = document.createElement('div');
            turn.dataset.messageAuthorRole = 'assistant';
            document.querySelector('main').append(turn);
            for (let i=0;i<100;i++) turn.append(document.createTextNode('token '));
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
            document.querySelectorAll = original;
            turn.remove();
            return scans === 0;
            """) as? Bool) == true,"Streaming transcript mutations do not rescan hidden composer")
        try require((try js(web,"const e=document.querySelector('#prompt-textarea'); const replacement=e.cloneNode(true); replacement.removeAttribute('data-native-composer-hidden'); e.replaceWith(replacement); await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))); return document.querySelector('#prompt-textarea').getClientRects().length===0;") as? Bool) == true,"Hidden composer remains hidden after remount")
        try require((try js(web,"window.__nativeComposerVisibility(false); const e=document.querySelector('#prompt-textarea'); return e.getClientRects().length>0 && e.textContent==='Hello world';") as? Bool) == true,"Showing composer preserves draft")
        try require((try js(web,"""
            const e = document.querySelector('#prompt-textarea');
            e.style.cssText='position:fixed;left:20px;right:20px;bottom:20px;height:60px';
            // Capture the real production bridge payload without a native receiver.
            window.geometryEvents = [];
            window.geometrySink = {postMessage: payload => window.geometryEvents.push(payload)};
            window.__nativeDockGeometry(true);
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))));
            const g=window.geometryEvents.at(-1);
            return !!g && g.x===20 && g.trailingSpace===20 && g.width===g.viewportWidth-40;
            """) as? Bool) == true,"Dock bridge measures composer edges and trailing space")
        try require((try js(web,"""
            const original=document.querySelectorAll;
            let scans=0;
            document.querySelectorAll=function(...args){scans++;return original.apply(this,args);};
            const turn=document.createElement('div');
            turn.dataset.turnKey='modern-turn';
            // Keep the synthetic transcript from resizing the visual viewport.
            turn.style.cssText='height:100px;overflow:hidden;contain:layout size';
            document.querySelector('main').append(turn);
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
            scans=0;
            for(let i=0;i<100;i++){
              const p=document.createElement('p');
              p.textContent='streamed token';
              turn.append(p);
              p.setAttribute('aria-hidden','false');
            }
            for(let i=0;i<20;i++)window.dispatchEvent(new Event('resize'));
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
            document.querySelectorAll=original;
            turn.remove();
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))));
            return scans===0;
            """) as? Bool) == true,"Modern transcript streaming and viewport events reuse cached composer without document scans")
        try require((try js(web,"""
            const count=window.geometryEvents.length;
            const e=document.querySelector('#prompt-textarea');
            e.style.height='90px';
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))));
            return window.geometryEvents.length===count;
            """) as? Bool) == true,"Composer height changes with identical bottom geometry do not resend")
        try require((try js(web,"""
            const e=document.querySelector('#prompt-textarea');
            const count=window.geometryEvents.length;
            const original=document.querySelectorAll;
            let scans=0;
            document.querySelectorAll=function(...args){scans++;return original.apply(this,args);};
            const originalText=e.textContent;
            // Isolate editor mutations from unrelated viewport overflow.
            e.style.overflow='hidden';
            for(let i=0;i<12;i++){
              const p=document.createElement('p');
              p.textContent='typing '+i;
              e.append(p);
              e.dispatchEvent(new Event('input',{bubbles:true}));
              await new Promise(r=>requestAnimationFrame(r));
            }
            e.textContent=originalText;
            e.style.overflow='';
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
            document.querySelectorAll=original;
            return scans===0 && window.geometryEvents.length===count;
            """) as? Bool) == true,"Composer edits do not rediscover the editor or resend unchanged geometry")
        try require((try js(web,"""
            const e=document.querySelector('#prompt-textarea');
            const replacement=e.cloneNode(true);
            replacement.style.left='30px';
            e.replaceWith(replacement);
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(()=>requestAnimationFrame(r))));
            const g=window.geometryEvents.at(-1);
            return g.x===30 && g.width===g.viewportWidth-50;
            """) as? Bool) == true,"Composer remount updates measured width")
        web.pageZoom = 1.25
        try require((try js(web,"""
            window.__nativeDockGeometry(true);
            for (let attempt = 0; attempt < 20; attempt++) {
                await new Promise(r=>setTimeout(r,50));
                const g=window.geometryEvents.at(-1);
                if (g && g.viewportWidth > 0) {
                    const scale = expectedWidth / g.viewportWidth;
                    if (Math.abs(scale - 1.25) < 0.04 && Math.abs(g.viewportHeight * scale - expectedHeight) < 6) return true;
                }
            }
            return false;
            """, arguments: ["expectedWidth": Double(web.bounds.width), "expectedHeight": Double(web.bounds.height)]) as? Bool) == true,"Dock bridge scales viewport consistently under pageZoom")
        web.pageZoom = 1.0
        try require((try js(web,"""
            const count=window.geometryEvents.length;
            window.__nativeDockGeometry(false);
            document.querySelector('#prompt-textarea').style.cssText='font:24px sans-serif';
            await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
            delete window.geometrySink;
            return window.geometryEvents.length===count;
            """) as? Bool) == true,"Floating disables geometry reporting")
        _ = try js(web,"const e=document.querySelector('#prompt-textarea'); e.focus(); const r=document.createRange(); r.setStart(e.firstChild,6); r.setEnd(e.firstChild,11); const s=getSelection(); s.removeAllRanges(); s.addRange(r); return true;")
        let inserted = try js(web,"return window.__chatWrapper.pasteText(text);",arguments:["text":"Việt Nam <b>"])
        try require((inserted as? Bool) == true,"WebKit insertText")
        let value = try js(web,"return document.querySelector('#prompt-textarea').textContent;") as? String
        try require(value == "Hello Việt Nam <b>","Preserves selection and literal text")
        try require((try js(web,"return window.inputs > 0 && !document.querySelector('#prompt-textarea b');") as? Bool) == true,"Input event and no HTML insertion")

        // Force WebKit's native edit command to fail as on the affected iPhone.
        _ = try js(web,"document.execCommand=()=>false; return true;")
        let fallback = try js(web,"return window.__chatWrapper.pasteText(text);",arguments:["text":" + fallback"])
        try require((fallback as? Bool) == true,"Contenteditable fallback works without execCommand")
        let fallbackText = try js(web,"return document.querySelector('#prompt-textarea').textContent;") as? String
        try require(fallbackText == "Hello Việt Nam <b> + fallback","Fallback preserves draft and inserts literal text")
        // Focused inline message-edit textarea must win over an unfocused #prompt-textarea.
        _ = try js(web,"""
            const editForm=document.createElement('form');
            editForm.innerHTML='<textarea id="inline-turn-edit">Turn </textarea>';
            document.querySelector('main').append(editForm);
            const inline=document.getElementById('inline-turn-edit');
            inline.focus();
            inline.setSelectionRange(5,5);
            return true;
            """)
        try require((try js(web,"return window.__chatWrapper.pasteText('edited');") as? Bool) == true,"Focused inline editor accepts paste")
        try require((try js(web,"return document.getElementById('inline-turn-edit').value;") as? String) == "Turn edited","Inline editor receives pasted text")
        try require((try js(web,"return document.querySelector('#prompt-textarea').textContent;") as? String) == "Hello Việt Nam <b> + fallback","Unfocused bottom composer stays untouched")
        _ = try js(web,"document.getElementById('inline-turn-edit').closest('form').remove(); return true;")
        _ = try js(web,"document.querySelector('#prompt-textarea').addEventListener('paste', e=>{ if(e.clipboardData.files.length){ window.received=Array.from(e.clipboardData.files).map(f=>f.name+':'+f.size).join(','); e.preventDefault(); } }); return true;")
        let attached = try js(web,"return window.__chatWrapper.pasteClipboard('',files);",arguments:["files":[["name":"photo.png","mime":"image/png","base64":"AQID"],["name":"note.txt","mime":"text/plain","base64":"YWJj"]]])
        try require((attached as? String) == "files-forwarded","Synthetic paste reports handoff, not upload success")
        try require((try js(web,"return window.received;") as? String) == "photo.png:3,note.txt:3","Both file names and byte sizes match")
        // ChatGPT-style mobile page: hidden photo/file controls outside the
        // editor and an editor listener that cancels paste without attaching.
        _ = try js(web,"""
            const photo=document.createElement('input');
            photo.type='file'; photo.id='upload-photos'; photo.accept='image/*'; photo.multiple=true; photo.hidden=true;
            const general=document.createElement('input');
            general.type='file'; general.id='upload-files'; general.multiple=true; general.hidden=true;
            document.body.append(photo,general);
            window.uploaded=[];
            for(const input of [photo,general]) input.addEventListener('change',e=>window.uploaded.push(input.id+':'+Array.from(input.files).map(f=>f.name+':'+f.size).join(',')));
            return true;
            """)
        try require((try js(web,"return window.__chatWrapper.pasteClipboard('',files);",arguments:["files":[["name":"photo.png","mime":"image/png","base64":"AQID"]]]) as? String) == "ok","Photo upload route")
        try require((try js(web,"return window.__chatWrapper.pasteClipboard('',files);",arguments:["files":[["name":"note.txt","mime":"text/plain","base64":"YWJj"]]]) as? String) == "ok","File upload route")
        try require((try js(web,"return window.uploaded.join('|');") as? String) == "upload-photos:photo.png:3|upload-files:note.txt:3","Real file input change events preserve bytes and names")
        // Responsive composer: upload input is mounted asynchronously after opening +.
        _ = try js(web,"""
            document.querySelector('#upload-photos').remove();
            document.querySelector('#upload-files').remove();
            const plus=document.createElement('button');
            plus.dataset.testid='composer-plus-btn';
            plus.setAttribute('aria-expanded','false');
            plus.addEventListener('click',()=>{
                const next=plus.getAttribute('aria-expanded')==='true'?'false':'true';
                plus.setAttribute('aria-expanded',next);
                if(next==='true') setTimeout(()=>{
                    const field=document.createElement('input');
                    field.type='file'; field.id='upload-files'; field.multiple=true; field.hidden=true;
                    field.addEventListener('change',e=>window.delayedUpload=Array.from(e.target.files).map(f=>f.name+':'+f.size).join(','));
                    document.body.append(field);
                },120);
            });
            document.body.append(plus);
            return true;
            """)
        try require((try js(web,"return await window.__chatWrapper.pasteClipboard('',files);",arguments:["files":[["name":"late.pdf","mime":"application/pdf","base64":"AQID"]]]) as? String) == "ok","Delayed upload input is discovered")
        try require((try js(web,"await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))); return window.delayedUpload==='late.pdf:3' && document.querySelector('[data-testid=\"composer-plus-btn\"]').getAttribute('aria-expanded')==='false';") as? Bool) == true,"Delayed input receives actual bytes and closes opened attachment menu")
        // New-chat SPA layout: stale hidden editor + a newly mounted composer.
        // The + control uses an ID instead of data-testid and replaces the
        // active editor while creating a portal file input.
        _ = try js(web,"""
            document.querySelector('#upload-files').remove();
            document.querySelector('[data-testid="composer-plus-btn"]').remove();
            document.querySelector('#prompt-textarea').hidden=true;
            const form=document.createElement('form');
            form.innerHTML='<div id="prompt-textarea" contenteditable="true">New draft</div><button id="composer-plus-btn" type="button">+</button>';
            document.querySelector('main').append(form);
            form.querySelector('button').addEventListener('click',()=>{
                const editor=form.querySelector('[contenteditable]');
                editor.replaceWith(editor.cloneNode(true));
                setTimeout(()=>{
                    const input=document.createElement('input');
                    input.type='file'; input.accept='image/*'; input.hidden=true;
                    input.addEventListener('change',e=>window.newChatUpload=Array.from(e.target.files).map(f=>f.name+':'+f.size).join(','));
                    document.body.append(input);
                },150);
            });
            return true;
            """)
        try require((try js(web,"return await window.__chatWrapper.pasteClipboard('',files);",arguments:["files":[["name":"new-chat.jpg","mime":"image/jpeg","base64":"AQID"]]]) as? String) == "ok","New-chat composer remount and portal upload")
        try require((try js(web,"return window.newChatUpload;") as? String) == "new-chat.jpg:3","New-chat input gets actual bytes")
        try require((try js(web,"return document.querySelector('form [contenteditable]').textContent;") as? String) == "New draft","New-chat draft preserved")
        try require((try js(web,"return await window.__chatWrapper.pasteClipboard('',files);",arguments:["files":[["name":"second.jpg","mime":"image/jpeg","base64":"AQID"]]]) as? String) == "ok","Reuse portal in same composer")
        try require((try js(web,"return window.newChatUpload;") as? String) == "second.jpg:3","Repeated attachment receives fresh bytes")
        // A delayed editor after an SPA transition must not lose the payload.
        _ = try js(web,"""
            document.querySelector('form').remove();
            document.querySelector('input[type=file]').remove();
            setTimeout(()=>{
                const form=document.createElement('form');
                form.innerHTML='<textarea name="prompt">Fresh draft</textarea><input type="file" hidden>';
                form.querySelector('input').addEventListener('change',e=>window.freshUpload=e.target.files[0].name);
                document.querySelector('main').append(form);
            },150);
            return true;
            """)
        try require((try js(web,"return await window.__chatWrapper.pasteClipboard('',files);",arguments:["files":[["name":"fresh.pdf","mime":"application/pdf","base64":"AQID"]]]) as? String) == "ok","Wait for newly mounted editor")
        try require((try js(web,"return window.freshUpload;") as? String) == "fresh.pdf","Fresh composer gets actual file")
        // Exercise large binary decoding across multiple cooperative chunks.
        // Validate first/last bytes and a timer that must run before dispatch.
        _ = try js(web,"""
            const field=document.querySelector('form input[type=file]');
            field.addEventListener('change',async e=>{
                const bytes=new Uint8Array(await e.target.files[0].arrayBuffer());
                window.largeFileResult=bytes.length+':'+bytes[0]+':'+bytes[524288]+':'+bytes[bytes.length-1];
            });
            return true;
            """)
        var binary = Data(repeating: 17, count: 1_100_000)
        binary[0] = 7
        binary[524288] = 99
        binary[binary.count-1] = 231
        try require((try js(web,"""
            window.yieldedDuringDecode=false;
            setTimeout(()=>window.yieldedDuringDecode=true,0);
            const result=await window.__chatWrapper.pasteClipboard('',files);
            return result+':'+window.yieldedDuringDecode;
            """,arguments:["files":[["name":"large.bin","mime":"application/octet-stream","base64":binary.base64EncodedString()]]]) as? String) == "ok:true","Large file decodes without blocking timers")
        try wait("large file bytes") {
            (try? js(web,"return window.largeFileResult || '';") as? String) == "1100000:7:99:231"
        }
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = web.bounds
        snapshot.afterScreenUpdates = true
        var image: NSImage?
        var snapshotFinished = false
        var snapshotError: Error?
        web.takeSnapshot(with:snapshot) { value,error in
            image=value; snapshotError=error; snapshotFinished=true
        }
        try wait("WebKit snapshot") { snapshotFinished }
        if let snapshotError { throw snapshotError }
        try require((image?.size.width ?? 0)>0 && (image?.size.height ?? 0)>0,"Snapshot has valid dimensions")

        delegate.finished=false
        web.loadFileURL(two,allowingReadAccessTo:folder)
        try wait("second page") { delegate.finished }
        try require(web.canGoBack,"Back history is available")
        try require((try js(web, """
            const bridge = window.__chatWrapper;
            const panel = document.querySelector('main');
            bridge.restore(location.pathname, 340);
            if (bridge.position() !== null) return false;
            const transcript = document.createElement('div');
            transcript.style.height = '800px';
            panel.append(transcript);
            for (let attempt = 0; attempt < 15 && bridge.position() === null; attempt++) {
                await new Promise(resolve => setTimeout(resolve, 100));
            }
            bridge.restore('/a-different-chat', 20);
            return panel.scrollTop === 340 && bridge.position() === 340;
            """) as? Bool) == true, "Restore waits for the real scroller and applies only to its own route")
        try require((try js(web, """
            const bridge = window.__chatWrapper;
            const panel = document.querySelector('main');
            panel.innerHTML = '';
            panel.setAttribute('data-app-action-timeline-scroll', '');
            panel.style.display = 'flex';
            panel.style.flexDirection = 'column-reverse';
            panel.scrollTop = 0;
            bridge.restore(location.pathname, -260);
            if (bridge.position() !== null) return false;
            const block = document.createElement('div');
            block.style.cssText = 'flex:none;height:900px';
            panel.append(block);
            for (let attempt = 0; attempt < 15 && bridge.position() === null; attempt++) {
                await new Promise(resolve => setTimeout(resolve, 100));
            }
            const ok = Math.abs(panel.scrollTop + 260) <= 2 && Math.abs(bridge.position() + 260) <= 2;
            panel.removeAttribute('data-app-action-timeline-scroll');
            panel.style.display = '';
            panel.style.flexDirection = '';
            return ok;
            """) as? Bool) == true, "Restore supports negative scrollTop on modern column-reverse timelines")
        try require((try js(web, """
            const bridge = window.__chatWrapper;
            const panel = document.querySelector('main');
            panel.innerHTML = '';
            panel.style.scrollBehavior = 'smooth';
            const hiddenMain = document.createElement('main');
            hiddenMain.hidden = true;
            hiddenMain.innerHTML = '<div data-message-author-role="assistant">Hidden reply</div>';
            panel.before(hiddenMain);
            const spacer = height => {
                const node = document.createElement('div');
                node.style.height = height+'px';
                return node;
            };
            const message = (role, id) => {
                const node = spacer(400);
                node.dataset.messageAuthorRole = role;
                node.dataset.messageId = id;
                node.textContent = id;
                return node;
            };
            panel.append(spacer(80),message('user','question1'),message('assistant','answer1'),
                message('user','question2'),message('assistant','answer2'),
                message('user','question3'),message('assistant','answer3'),spacer(100));
            const target = id => panel.querySelector('[data-message-id="'+id+'"]');
            const at = id => Math.abs(target(id).getBoundingClientRect().top-panel.getBoundingClientRect().top-12) <= 2;
            panel.scrollTo({top:panel.scrollHeight,behavior:'instant'});
            if (bridge.previousResponse() !== 'jumped' || !at('question3')) return false;
            if (bridge.previousResponse() !== 'jumped' || !at('question2')) return false;
            if (bridge.previousResponse() !== 'jumped' || !at('question1')) return false;
            if (bridge.previousResponse() !== 'at-start') return false;
            panel.scrollTo({top:panel.scrollHeight,behavior:'instant'});
            panel.dispatchEvent(new Event('pointerdown',{bubbles:true}));
            if (bridge.previousResponse() !== 'jumped' || !at('question3')) return false;
            panel.append(message('user','question4'),message('assistant','answer4'),spacer(100));
            panel.scrollTo({top:panel.scrollHeight,behavior:'instant'});
            if(bridge.previousResponse() !== 'jumped' || !at('question4')) return false;
            // A modern turn can contain both the prompt and its answer.
            const mixed=document.createElement('div');
            mixed.dataset.turnKey='mixed2';
            const question2=target('question2'), answer2=target('answer2');
            question2.before(mixed);
            mixed.append(question2,answer2);
            // Reproduce actual wrapper chrome, Vietnamese attribution and status.
            question2.innerHTML='<h4 data-message-attribution>Bạn đã nói:</h4><span class="sr-only">Bạn</span><div data-user-message-bubble><span>question2</span></div><div data-testid="processing-duration">Đã xử lý trong 7m 2s</div><button>Copy</button>';
            const list=bridge.responseList();
            if(list.items.length!==4 || list.items.map(x=>x.preview).join(',')!=='question4,question3,question2,question1') return false;
            if(list.activeIndex!==3) return false;
            if(bridge.responseText(list.ticket,1).text!=='question2') return false;
            if(bridge.selectResponse(list.ticket,1)!=='jumped' || !at('question2')) return false;
            if(bridge.responseList().activeIndex!==1) return false;
            // Verify full untruncated copy of a long multi-line user prompt and clean copyLatestResponse.
            const longPrompt='Line one ' + 'x'.repeat(250) + '\\nLine two';
            target('question3').innerHTML='<div data-user-message-bubble class="whitespace-pre-wrap"></div>';
            target('question3').firstElementChild.textContent=longPrompt;
            const longList=bridge.responseList();
            if(longList.items[1].preview.length!==241 || bridge.responseText(longList.ticket,2).text!==longPrompt) return false;
            target('answer4').innerHTML='<h4 data-conversation-role="assistant" class="sr-only">ChatGPT said</h4><div data-assistant-markdown><p>Final answer <span class="katex"><span class="katex-mathml"><math><semantics><mrow>E=mc2</mrow><annotation encoding="application/x-tex">E = mc^2</annotation></semantics></math></span><span class="katex-html" aria-hidden="true">E = mc2</span></span></p><ul><li><p>Alpha</p><ul><li>Nested</li></ul></li></ul><ol start="2"><li>Step two</li></ol><hr><table><tr><th>Model</th><th>Speed</th></tr><tr><td>GPT</td><td>Fast</td></tr></table><pre><div><span>swift</span><button>Copy code</button></div><div><code>let a = 1\\n    let b = 2</code></div></pre></div><button>Copy</button>';
            const latestCopy=bridge.copyLatestResponse();
            if(latestCopy.status!=='ok' || latestCopy.text!=='Final answer E = mc^2\\n- Alpha\\n  - Nested\\n2. Step two\\n---\\nModel\\tSpeed\\nGPT\\tFast\\nlet a = 1\\n    let b = 2' || latestCopy.html.includes('Copy code') || latestCopy.html.includes('swift') || !latestCopy.html.includes('E = mc^2') || latestCopy.html.includes('E=mc2') || target('answer4').querySelectorAll('button').length!==2) return false;
            target('question4').innerHTML='<div data-user-message-bubble><img alt="Photo"></div><button>Edit</button>';
            const attachments=bridge.responseList();
            return attachments.items[0].preview==='' && attachments.items[0].hasAttachment===true && bridge.responseText(attachments.ticket,3).status==='empty';
            """) as? Bool) == true, "Previous sent message jumps to actual user starts, skips assistant messages, stops and resets")
        try require((try js(web, """
            const bridge = window.__chatWrapper;
            const prevTitle = document.title;
            document.title = 'Real WebKit Chat - ChatGPT';
            const answer1 = document.querySelector('[data-message-id="answer1"]');
            answer1.innerHTML = '<div data-assistant-markdown><h2>Plan</h2><blockquote><p>Keep it simple</p></blockquote><p>Run <code>swift test</code> now.</p><div><div><span>Sources/App.swift</span><button>Copy code</button></div><pre><code>let pathHeader = true</code></pre></div><pre><div><span>markdown</span><button>Copy</button></div><code>```swift\\nlet inner = 1\\n```</code></pre></div>';
            const exp = bridge.exportConversation('You', 'ChatGPT');
            document.title = prevTitle;
            if (!exp || exp.status !== 'ok' || exp.title !== 'Real WebKit Chat' || exp.turnCount !== 8) return false;
            const md = exp.markdown || '';
            return md.includes('## You\\n\\nquestion1') &&
                   md.includes('## ChatGPT\\n\\n## Plan\\n> Keep it simple\\nRun `swift test` now.') &&
                   md.includes('```\\nlet pathHeader = true\\n```') &&
                   !md.includes('```Sources/App.swift') &&
                   md.includes('````markdown\\n```swift\\nlet inner = 1\\n```\\n````') &&
                   md.includes('## You\\n\\nLine one ') &&
                   !md.includes('```\\nLine one ') &&
                   md.includes('```swift\\nlet a = 1\\n    let b = 2\\n```') &&
                   md.includes('## You\\n\\n[Attachment]') &&
                   !md.includes('Copy code');
            """) as? Bool) == true, "Real WKWebView exportConversation formats Markdown turns, fences, headings, quotes, and attachments")
        try require((try js(web, """
            const bridge = window.__chatWrapper;
            document.querySelector('main:not([hidden])').remove();
            const panel = document.createElement('div');
            panel.setAttribute('data-swipable-detail-body','');
            panel.style.cssText='height:280px;overflow-y:auto;scroll-behavior:smooth;';
            const transcript=document.createElement('ol');
            transcript.setAttribute('data-conversation-transcript','');
            transcript.style.cssText='margin:0;padding:0;list-style:none';
            const head=document.createElement('li');head.style.height='80px';transcript.append(head);
            for(let i=1;i<=3;i++){
              for(const role of ['user','assistant']){
                const item=document.createElement('li');
                item.dataset.messageRole=role;
                item.id=role+i;
                item.style.height='450px';
                const heading=document.createElement('h4');
                heading.setAttribute('data-message-attribution','');
                heading.textContent=role;
                item.append(heading);
                transcript.append(item);
              }
            }
            const tail=document.createElement('div');tail.style.height='350px';
            panel.append(transcript,tail);document.body.append(panel);
            const at=id=>Math.abs(document.getElementById(id).getBoundingClientRect().top-panel.getBoundingClientRect().top-12)<=2;
            panel.scrollTo({top:panel.scrollHeight,behavior:'instant'});
            if(bridge.previousResponse()!=='jumped'||!at('user3'))return false;
            if(bridge.previousResponse()!=='jumped'||!at('user2'))return false;
            if(bridge.previousResponse()!=='jumped'||!at('user1'))return false;
            return bridge.previousResponse()==='at-start';
            """) as? Bool) == true, "New semantic transcript list without legacy user markers")
        try require((try js(web, """
            const bridge = window.__chatWrapper;
            const chromeOnly = bridge.exportConversation();
            document.querySelector('[data-swipable-detail-body]')?.remove();
            const missing = bridge.exportConversation();
            return chromeOnly?.status === 'not-found' && missing?.status === 'not-found';
            """) as? Bool) == true, "Real WKWebView exportConversation returns not-found for chrome-only or missing transcripts")
        delegate.finished=false
        web.goBack()
        try wait("back navigation") { delegate.finished }
        try require(web.url?.lastPathComponent == "one.html","Back returns to previous page")
        try require(web.canGoForward,"Forward history is available")
        delegate.finished=false
        web.goForward()
        try wait("forward navigation") { delegate.finished }
        try require(web.url?.lastPathComponent == "two.html","Forward returns to next page")
        try require(!web.canGoForward,"Forward is unavailable at newest history item")

        let originHTML = """
        <!doctype html><html><body style="background:white">
        <main style="height:600px;overflow:auto"></main>
        <script>
        window.openedURLs=[];
        window.open=url=>{window.openedURLs.push(String(url));return {closed:false};};
        </script>
        </body></html>
        """
        let server = try LoopbackHTMLServer(html: originHTML)
        defer { server.stop() }
        do {
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 390, height: 680), configuration: config)
            window.contentView = web
            let bridgeDelegate = LoadDelegate()
            web.navigationDelegate = bridgeDelegate
            web.load(URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/")!))
            try wait("loopback origin page") { bridgeDelegate.finished }
            messageSink.messages.removeAll()
            let r1Result = try js(web, """
                const main = document.querySelector('main');
                const cleanupNodes = [];
                window.__allowSyntheticClick = true;
                window.openedURLs.length = 0;
                try {
                    const fireClick = el => {
                        const ev = new MouseEvent('click', {bubbles: true, cancelable: true, composed: true, button: 0});
                        el.dispatchEvent(ev);
                        return ev;
                    };

                    // 1) Detached document.createElement('a') with href and .click() inside a button handler.
                    const detachedTrigger = document.createElement('button');
                    detachedTrigger.type = 'button';
                    detachedTrigger.textContent = 'Open Report';
                    detachedTrigger.addEventListener('click', () => {
                        const a = document.createElement('a');
                        a.href = 'https://example.com/report';
                        a.target = '_blank';
                        a.rel = 'noopener';
                        a.click();
                    });
                    main.append(detachedTrigger);
                    cleanupNodes.push(detachedTrigger);
                    fireClick(detachedTrigger);

                    // 2) Connected hidden and attached target="_blank" <a>.click().
                    const hiddenHost = document.createElement('div');
                    hiddenHost.hidden = true;
                    const hiddenAnchor = document.createElement('a');
                    hiddenAnchor.href = 'https://example.com/hidden-attached';
                    hiddenHost.append(hiddenAnchor);
                    main.append(hiddenHost);
                    cleanupNodes.push(hiddenHost);
                    hiddenAnchor.click();

                    const blankAnchor = document.createElement('a');
                    blankAnchor.href = 'https://example.com/blank-attached';
                    blankAnchor.target = '_blank';
                    main.append(blankAnchor);
                    cleanupNodes.push(blankAnchor);
                    blankAnchor.click();

                    // 3) Deferred window.open('', '_blank') and window.open('about:blank', '_blank') with w.location = '' reset.
                    const w1 = window.open('', '_blank');
                    if (!w1 || typeof w1 !== 'object') return 'FAIL:deferred-w1';
                    w1.opener = null;
                    w1.location.href = 'https://example.com/deferred';

                    const w2 = window.open('about:blank', '_blank');
                    if (!w2 || typeof w2 !== 'object') return 'FAIL:deferred-w2';
                    w2.location = '';
                    w2.location = 'about:blank';
                    w2.location = 'https://example.com/deferred-after-reset';

                    // 4) <svg><a href="https://example.com/svg">...</a></svg> (SVGAElement).
                    const svgNS = 'http://www.w3.org/2000/svg';
                    const svg = document.createElementNS(svgNS, 'svg');
                    const svgLink = document.createElementNS(svgNS, 'a');
                    svgLink.setAttribute('href', 'https://example.com/svg');
                    const svgRect = document.createElementNS(svgNS, 'rect');
                    svgRect.setAttribute('width', '24');
                    svgRect.setAttribute('height', '24');
                    svgLink.append(svgRect);
                    svg.append(svgLink);
                    main.append(svg);
                    cleanupNodes.push(svg);
                    if (!fireClick(svgRect).defaultPrevented) return 'FAIL:svg-anchor';

                    const xlinkSvg = document.createElementNS(svgNS, 'svg');
                    const xlinkAnchor = document.createElementNS(svgNS, 'a');
                    xlinkAnchor.setAttributeNS('http://www.w3.org/1999/xlink', 'xlink:href', 'https://example.com/xlink-svg');
                    const xlinkRect = document.createElementNS(svgNS, 'rect');
                    xlinkRect.setAttribute('width', '24');
                    xlinkRect.setAttribute('height', '24');
                    xlinkAnchor.append(xlinkRect);
                    xlinkSvg.append(xlinkAnchor);
                    main.append(xlinkSvg);
                    cleanupNodes.push(xlinkSvg);
                    if (!fireClick(xlinkRect).defaultPrevented) return 'FAIL:svg-xlink-anchor';

                    // 5) [role="link"][data-href], button[data-href], and <button><a href="..." style="pointer-events:none">Open</a></button>.
                    const roleLink = document.createElement('div');
                    roleLink.setAttribute('role', 'link');
                    roleLink.setAttribute('data-href', 'https://example.com/role-link');
                    roleLink.textContent = 'Role Link';
                    main.append(roleLink);
                    cleanupNodes.push(roleLink);
                    if (!fireClick(roleLink).defaultPrevented) return 'FAIL:role-link';

                    const dataHrefBtn = document.createElement('button');
                    dataHrefBtn.type = 'button';
                    dataHrefBtn.setAttribute('data-href', 'https://example.com/button-data-href');
                    dataHrefBtn.textContent = 'Data Href Button';
                    main.append(dataHrefBtn);
                    cleanupNodes.push(dataHrefBtn);
                    if (!fireClick(dataHrefBtn).defaultPrevented) return 'FAIL:button-data-href';

                    const wrappedBtn = document.createElement('button');
                    wrappedBtn.type = 'button';
                    const wrappedAnchor = document.createElement('a');
                    wrappedAnchor.href = 'https://example.com/button-wrapped';
                    wrappedAnchor.style.pointerEvents = 'none';
                    wrappedAnchor.textContent = 'Open';
                    wrappedBtn.append(wrappedAnchor);
                    main.append(wrappedBtn);
                    cleanupNodes.push(wrappedBtn);
                    if (!fireClick(wrappedBtn).defaultPrevented) return 'FAIL:button-wrapped';

                    // 6) Open Shadow DOM <a href="https://example.com/shadow">.
                    const shadowHost = document.createElement('div');
                    const shadowRoot = shadowHost.attachShadow({mode: 'open'});
                    const shadowAnchor = document.createElement('a');
                    shadowAnchor.href = 'https://example.com/shadow';
                    const shadowLabel = document.createElement('span');
                    shadowLabel.textContent = 'Shadow Link';
                    shadowAnchor.append(shadowLabel);
                    shadowRoot.append(shadowAnchor);
                    main.append(shadowHost);
                    cleanupNodes.push(shadowHost);
                    if (!fireClick(shadowLabel).defaultPrevented) return 'FAIL:shadow-anchor';

                    // 7) Signed cloud downloads with ?rscd=attachment and ?Response-Content-Disposition=attachment...
                    const rscdAnchor = document.createElement('a');
                    rscdAnchor.href = 'https://files.oaiusercontent.com/file-1?rscd=attachment';
                    main.append(rscdAnchor);
                    cleanupNodes.push(rscdAnchor);
                    if (!fireClick(rscdAnchor).defaultPrevented) return 'FAIL:rscd-download';

                    const rcdAnchor = document.createElement('a');
                    rcdAnchor.href = 'https://s3.amazonaws.com/bucket/export?Response-Content-Disposition=attachment%3B%20filename%3D%22out.csv%22';
                    main.append(rcdAnchor);
                    cleanupNodes.push(rcdAnchor);
                    if (!fireClick(rcdAnchor).defaultPrevented) return 'FAIL:rcd-download';

                    // 8) mailto:user@example.com & host-only facetime://apple.com link-buttons (credentialed facetime rejected).
                    const mailBtn = document.createElement('button');
                    mailBtn.type = 'button';
                    mailBtn.setAttribute('data-href', 'mailto:user@example.com');
                    mailBtn.textContent = 'Email';
                    main.append(mailBtn);
                    cleanupNodes.push(mailBtn);
                    if (!fireClick(mailBtn).defaultPrevented) return 'FAIL:mailto-btn';

                    const ftBtn = document.createElement('button');
                    ftBtn.type = 'button';
                    ftBtn.setAttribute('data-href', 'facetime://apple.com');
                    ftBtn.textContent = 'FaceTime';
                    main.append(ftBtn);
                    cleanupNodes.push(ftBtn);
                    if (!fireClick(ftBtn).defaultPrevented) return 'FAIL:facetime-host-btn';

                    const badFtBtn = document.createElement('button');
                    badFtBtn.type = 'button';
                    badFtBtn.setAttribute('data-href', 'facetime://user@apple.com');
                    badFtBtn.textContent = 'Bad FaceTime';
                    main.append(badFtBtn);
                    cleanupNodes.push(badFtBtn);
                    if (fireClick(badFtBtn).defaultPrevented) return 'FAIL:facetime-cred-btn';

                    // 8b) Detached and connected <a href="..." download>.click() -> explicit download.
                    const detachedDl = document.createElement('a');
                    detachedDl.href = 'https://example.com/export-file';
                    detachedDl.setAttribute('download', '');
                    detachedDl.click();

                    const connectedDl = document.createElement('a');
                    connectedDl.href = 'https://example.com/export-file-connected';
                    connectedDl.target = '_blank';
                    connectedDl.setAttribute('download', '');
                    main.append(connectedDl);
                    cleanupNodes.push(connectedDl);
                    connectedDl.click();

                    // 9) Unsafe scheme rejection (javascript:, data:text/html, credentialed URL) never bridges.
                    for (const unsafeURL of ['javascript:alert(1)', 'data:text/html,<script>1</script>', 'https://user:pass@example.com/']) {
                        const unsafeBtn = document.createElement('button');
                        unsafeBtn.type = 'button';
                        unsafeBtn.setAttribute('data-href', unsafeURL);
                        main.append(unsafeBtn);
                        cleanupNodes.push(unsafeBtn);
                        if (fireClick(unsafeBtn).defaultPrevented) return 'FAIL:unsafe-btn:' + unsafeURL;

                        const unsafeAnchor = document.createElement('a');
                        unsafeAnchor.href = unsafeURL;
                        let sawDefaultPrevented = true;
                        unsafeAnchor.addEventListener('click', ev => {
                            sawDefaultPrevented = ev.defaultPrevented;
                            ev.preventDefault();
                        });
                        main.append(unsafeAnchor);
                        cleanupNodes.push(unsafeAnchor);
                        fireClick(unsafeAnchor);
                        if (sawDefaultPrevented) return 'FAIL:unsafe-anchor:' + unsafeURL;

                        if (window.open(unsafeURL, '_blank') === null) return 'FAIL:unsafe-open:' + unsafeURL;
                    }

                    return 'ok';
                } catch (err) {
                    return 'ERR:' + String(err && (err.stack || err.message || err));
                } finally {
                    window.__allowSyntheticClick = false;
                    for (const node of cleanupNodes) node.remove();
                }
                """) as? String ?? "nil"
            try require(r1Result == "ok", "Real WKWebView R1 link and link-button checks failed: \(r1Result)")
            try wait("WKScriptMessageHandler R1 link messages") {
                let msgs = messageSink.messages
                let hasOpenURL: (String) -> Bool = { target in
                    msgs.contains { ($0["type"] as? String) == "openURL" && ($0["url"] as? String) == target }
                }
                let hasDownload: (String) -> Bool = { target in
                    msgs.contains { ($0["type"] as? String) == "download" && ($0["url"] as? String) == target }
                }
                let hasExplicitDownload: (String) -> Bool = { target in
                    msgs.contains {
                        ($0["type"] as? String) == "download" &&
                        ($0["url"] as? String) == target &&
                        ($0["explicit"] as? Bool) == true
                    }
                }
                return hasOpenURL("https://example.com/report") &&
                       hasOpenURL("https://example.com/hidden-attached") &&
                       hasOpenURL("https://example.com/blank-attached") &&
                       hasOpenURL("https://example.com/deferred") &&
                       hasOpenURL("https://example.com/deferred-after-reset") &&
                       hasOpenURL("https://example.com/svg") &&
                       hasOpenURL("https://example.com/xlink-svg") &&
                       hasOpenURL("https://example.com/role-link") &&
                       hasOpenURL("https://example.com/button-data-href") &&
                       hasOpenURL("https://example.com/button-wrapped") &&
                       hasOpenURL("https://example.com/shadow") &&
                       hasOpenURL("mailto:user@example.com") &&
                       hasOpenURL("facetime://apple.com") &&
                       hasExplicitDownload("https://example.com/export-file") &&
                       hasExplicitDownload("https://example.com/export-file-connected") &&
                       hasDownload("https://files.oaiusercontent.com/file-1?rscd=attachment") &&
                       hasDownload("https://s3.amazonaws.com/bucket/export?Response-Content-Disposition=attachment%3B%20filename%3D%22out.csv%22")
            }
            let r1Messages = messageSink.messages
            try require(!r1Messages.contains {
                let type = $0["type"] as? String
                let url = ($0["url"] as? String ?? "").lowercased()
                return (type == "openURL" || type == "download") &&
                    (url.hasPrefix("javascript:") || url.hasPrefix("data:") || url.contains("user:pass@") || url.contains("user@apple.com"))
            }, "Unsafe or credentialed URLs never reach native download/openURL handler")
            messageSink.messages.removeAll()

            let r2Result = try js(web, """
                const main = document.querySelector('main');
                const cleanupNodes = [];
                window.__allowSyntheticClick = true;
                try {
                    const fireClick = el => {
                        const ev = new MouseEvent('click', {bubbles: true, cancelable: true, composed: true, button: 0});
                        el.dispatchEvent(ev);
                        return ev;
                    };

                    // Refresh user gesture independently of R1 timing before programmatic <a>.click() checks.
                    const gestureBtn = document.createElement('button');
                    gestureBtn.type = 'button';
                    gestureBtn.textContent = 'Gesture';
                    main.append(gestureBtn);
                    cleanupNodes.push(gestureBtn);
                    fireClick(gestureBtn);

                    // 1) Uppercase/named target <a>.click(), connected CSS-hidden <a>.click(), and connected [download] without target="_blank".
                    const upperBlank = document.createElement('a');
                    upperBlank.href = 'https://example.com/r2-upper-blank';
                    upperBlank.setAttribute('target', '_BLANK');
                    main.append(upperBlank);
                    cleanupNodes.push(upperBlank);
                    upperBlank.click();

                    const namedTarget = document.createElement('a');
                    namedTarget.href = 'https://example.com/r2-named-target';
                    namedTarget.target = 'external';
                    main.append(namedTarget);
                    cleanupNodes.push(namedTarget);
                    namedTarget.click();

                    const displayNoneAnchor = document.createElement('a');
                    displayNoneAnchor.href = 'https://example.com/r2-display-none';
                    displayNoneAnchor.style.display = 'none';
                    main.append(displayNoneAnchor);
                    cleanupNodes.push(displayNoneAnchor);
                    displayNoneAnchor.click();

                    const visHiddenAnchor = document.createElement('a');
                    visHiddenAnchor.href = 'https://example.com/r2-visibility-hidden';
                    visHiddenAnchor.style.visibility = 'hidden';
                    main.append(visHiddenAnchor);
                    cleanupNodes.push(visHiddenAnchor);
                    visHiddenAnchor.click();

                    const hiddenParent = document.createElement('div');
                    hiddenParent.style.display = 'none';
                    const hiddenParentAnchor = document.createElement('a');
                    hiddenParentAnchor.href = 'https://example.com/r2-hidden-parent';
                    hiddenParent.append(hiddenParentAnchor);
                    main.append(hiddenParent);
                    cleanupNodes.push(hiddenParent);
                    hiddenParentAnchor.click();

                    const connectedDlNoTarget = document.createElement('a');
                    connectedDlNoTarget.href = 'https://example.com/r2-connected-dl';
                    connectedDlNoTarget.setAttribute('download', '');
                    main.append(connectedDlNoTarget);
                    cleanupNodes.push(connectedDlNoTarget);
                    connectedDlNoTarget.click();

                    // 2) <aside> Sources/Citations drawer button wrapping a link.
                    const aside = document.createElement('aside');
                    const asideBtn = document.createElement('button');
                    asideBtn.type = 'button';
                    const asideAnchor = document.createElement('a');
                    asideAnchor.href = 'https://example.com/cite';
                    asideAnchor.style.pointerEvents = 'none';
                    asideAnchor.textContent = 'Citation Source';
                    asideBtn.append(asideAnchor);
                    aside.append(asideBtn);
                    main.append(aside);
                    cleanupNodes.push(aside);
                    if (!fireClick(asideBtn).defaultPrevented) return 'FAIL:aside-btn';

                    // 3) Multi-anchor <button>: same-URL favicon+title (opens) vs 2 distinct URLs (does not hijack).
                    const sameCardBtn = document.createElement('button');
                    sameCardBtn.type = 'button';
                    const placeholderAnchor = document.createElement('a');
                    placeholderAnchor.href = '#';
                    placeholderAnchor.style.pointerEvents = 'none';
                    const faviconAnchor = document.createElement('a');
                    faviconAnchor.href = 'https://example.com/r2-same-card';
                    faviconAnchor.style.pointerEvents = 'none';
                    faviconAnchor.textContent = 'Favicon';
                    const titleAnchor = document.createElement('a');
                    titleAnchor.href = 'https://example.com/r2-same-card';
                    titleAnchor.style.pointerEvents = 'none';
                    titleAnchor.textContent = 'Title';
                    sameCardBtn.append(placeholderAnchor, faviconAnchor, titleAnchor);
                    main.append(sameCardBtn);
                    cleanupNodes.push(sameCardBtn);
                    if (!fireClick(sameCardBtn).defaultPrevented) return 'FAIL:same-card-btn';

                    const diffCardBtn = document.createElement('button');
                    diffCardBtn.type = 'button';
                    const diffAnchorA = document.createElement('a');
                    diffAnchorA.href = 'https://example.com/r2-diff-a';
                    diffAnchorA.style.pointerEvents = 'none';
                    diffAnchorA.textContent = 'Destination A';
                    const diffAnchorB = document.createElement('a');
                    diffAnchorB.href = 'https://example.com/r2-diff-b';
                    diffAnchorB.style.pointerEvents = 'none';
                    diffAnchorB.textContent = 'Destination B';
                    diffCardBtn.append(diffAnchorA, diffAnchorB);
                    main.append(diffCardBtn);
                    cleanupNodes.push(diffCardBtn);
                    if (fireClick(diffCardBtn).defaultPrevented) return 'FAIL:diff-card-btn';

                    // 4) data-link and data-external-url buttons/links.
                    const dataLinkBtn = document.createElement('button');
                    dataLinkBtn.type = 'button';
                    dataLinkBtn.setAttribute('data-link', 'https://example.com/r2-data-link');
                    dataLinkBtn.textContent = 'Data Link';
                    main.append(dataLinkBtn);
                    cleanupNodes.push(dataLinkBtn);
                    if (!fireClick(dataLinkBtn).defaultPrevented) return 'FAIL:data-link-btn';

                    const dataExtRoleBtn = document.createElement('div');
                    dataExtRoleBtn.setAttribute('role', 'button');
                    dataExtRoleBtn.setAttribute('data-external-url', 'https://example.com/r2-data-external-url');
                    dataExtRoleBtn.textContent = 'External URL Button';
                    main.append(dataExtRoleBtn);
                    cleanupNodes.push(dataExtRoleBtn);
                    if (!fireClick(dataExtRoleBtn).defaultPrevented) return 'FAIL:data-external-url-btn';

                    const anchorDataLink = document.createElement('a');
                    anchorDataLink.href = '#';
                    anchorDataLink.setAttribute('data-link', 'https://example.com/r2-anchor-data-link');
                    anchorDataLink.textContent = 'Anchor Data Link';
                    main.append(anchorDataLink);
                    cleanupNodes.push(anchorDataLink);
                    if (!fireClick(anchorDataLink).defaultPrevented) return 'FAIL:anchor-data-link';

                    // 5) window.__chatWrapper.chatLinks() real WKWebView discovery, dedup, and exclusions.
                    for (const node of cleanupNodes) node.remove();
                    cleanupNodes.length = 0;

                    const chatRoot = document.createElement('div');
                    cleanupNodes.push(chatRoot);
                    main.append(chatRoot);

                    const addAnchor = (parent, href, text, attrs = {}) => {
                        const a = document.createElement('a');
                        a.href = href;
                        a.textContent = text;
                        for (const [k, v] of Object.entries(attrs)) a.setAttribute(k, v);
                        parent.append(a);
                        return a;
                    };

                    addAnchor(chatRoot, 'https://www.example.com/r2-guide', 'https://www.example.com/r2-guide');

                    const citeAside = document.createElement('aside');
                    const citeWrap = document.createElement('button');
                    citeWrap.type = 'button';
                    addAnchor(citeWrap, 'https://example.com/cite', 'Citation Source');
                    citeAside.append(citeWrap);
                    addAnchor(citeAside, 'https://www.example.com/r2-guide', '  R2 Official   Guide  ');
                    chatRoot.append(citeAside);

                    const dlLinkBtn = document.createElement('button');
                    dlLinkBtn.type = 'button';
                    dlLinkBtn.setAttribute('data-link', 'https://example.com/r2-data-link');
                    dlLinkBtn.textContent = 'Data Link';
                    chatRoot.append(dlLinkBtn);

                    const extRole = document.createElement('div');
                    extRole.setAttribute('role', 'button');
                    extRole.setAttribute('data-external-url', 'https://example.com/r2-data-external-url');
                    extRole.textContent = 'External URL';
                    chatRoot.append(extRole);

                    const svgNS = 'http://www.w3.org/2000/svg';
                    const chatXlinkSvg = document.createElementNS(svgNS, 'svg');
                    const chatXlinkA = document.createElementNS(svgNS, 'a');
                    chatXlinkA.setAttributeNS('http://www.w3.org/1999/xlink', 'xlink:href', 'https://example.com/r2-xlink-svg');
                    chatXlinkA.setAttribute('aria-label', 'XLink Diagram');
                    chatXlinkSvg.append(chatXlinkA);
                    chatRoot.append(chatXlinkSvg);

                    addAnchor(chatRoot, 'mailto:help@example.com', 'Mail Help');
                    addAnchor(chatRoot, 'https://cdn.example.com/r2-spec.pdf', 'Spec PDF');
                    addAnchor(chatRoot, 'https://example.com/r2-export', 'Export Data', {download: ''});
                    addAnchor(chatRoot, 'https://chatgpt.com/backend-api/files/file-r2/download', 'ChatGPT File');

                    // Excluded containers, hidden, unsafe, credentialed, and internal non-download URLs.
                    const composer = document.createElement('div');
                    composer.setAttribute('data-testid', 'composer');
                    addAnchor(composer, 'https://example.com/excluded-composer', 'Composer');
                    const nav = document.createElement('nav');
                    addAnchor(nav, 'https://example.com/excluded-nav', 'Nav');
                    const hiddenAttr = document.createElement('div');
                    hiddenAttr.hidden = true;
                    addAnchor(hiddenAttr, 'https://example.com/excluded-hidden', 'Hidden');
                    const hiddenCss = addAnchor(chatRoot, 'https://example.com/excluded-css-none', 'CSS None');
                    hiddenCss.style.display = 'none';
                    const visCss = addAnchor(chatRoot, 'https://example.com/excluded-css-vis', 'CSS Vis');
                    visCss.style.visibility = 'hidden';
                    addAnchor(chatRoot, 'javascript:alert(1)', 'Unsafe JS');
                    addAnchor(chatRoot, 'data:text/html,hi', 'Unsafe Data');
                    addAnchor(chatRoot, 'https://user:pass@example.com/secret', 'Credentialed');
                    addAnchor(chatRoot, 'https://chatgpt.com/c/r2-internal', 'Internal Chat');
                    addAnchor(chatRoot, 'https://openai.com/r2-internal', 'Internal OpenAI');
                    chatRoot.append(composer, nav, hiddenAttr);

                    const linksPayload = window.__chatWrapper.chatLinks();
                    if (!linksPayload || !Array.isArray(linksPayload.items)) return 'FAIL:chatLinks-payload';
                    if (linksPayload.items.length !== 9) return 'FAIL:chatLinks-count:' + linksPayload.items.length;

                    const expected = [
                        {url: 'https://www.example.com/r2-guide', title: 'R2 Official Guide', host: 'example.com', isDownload: false, isAppScheme: false},
                        {url: 'https://example.com/cite', title: 'Citation Source', host: 'example.com', isDownload: false, isAppScheme: false},
                        {url: 'https://example.com/r2-data-link', title: 'Data Link', host: 'example.com', isDownload: false, isAppScheme: false},
                        {url: 'https://example.com/r2-data-external-url', title: 'External URL', host: 'example.com', isDownload: false, isAppScheme: false},
                        {url: 'https://example.com/r2-xlink-svg', title: 'XLink Diagram', host: 'example.com', isDownload: false, isAppScheme: false},
                        {url: 'mailto:help@example.com', title: 'Mail Help', host: 'mailto:help@example.com', isDownload: false, isAppScheme: true},
                        {url: 'https://cdn.example.com/r2-spec.pdf', title: 'Spec PDF', host: 'cdn.example.com', isDownload: true, isAppScheme: false},
                        {url: 'https://example.com/r2-export', title: 'Export Data', host: 'example.com', isDownload: true, isAppScheme: false},
                        {url: 'https://chatgpt.com/backend-api/files/file-r2/download', title: 'ChatGPT File', host: 'chatgpt.com', isDownload: true, isAppScheme: false}
                    ];
                    for (let i = 0; i < expected.length; i++) {
                        const actual = linksPayload.items[i];
                        const exp = expected[i];
                        for (const key of ['url', 'title', 'host', 'isDownload', 'isAppScheme']) {
                            if (actual[key] !== exp[key]) {
                                return 'FAIL:chatLinks-item-' + i + '-' + key + ':' + String(actual[key]) + '!=' + String(exp[key]);
                            }
                        }
                    }
                    return 'ok';
                } catch (err) {
                    return 'ERR:' + String(err && (err.stack || err.message || err));
                } finally {
                    window.__allowSyntheticClick = false;
                    for (const node of cleanupNodes) node.remove();
                }
                """) as? String ?? "nil"
            try require(r2Result == "ok", "Real WKWebView R2 link, button, and chatLinks checks failed: \(r2Result)")
            try wait("WKScriptMessageHandler R2 link messages") {
                let msgs = messageSink.messages
                let hasOpenURL: (String) -> Bool = { target in
                    msgs.contains { ($0["type"] as? String) == "openURL" && ($0["url"] as? String) == target }
                }
                let hasExplicitDownload: (String) -> Bool = { target in
                    msgs.contains {
                        ($0["type"] as? String) == "download" &&
                        ($0["url"] as? String) == target &&
                        ($0["explicit"] as? Bool) == true
                    }
                }
                return hasOpenURL("https://example.com/r2-upper-blank") &&
                       hasOpenURL("https://example.com/r2-named-target") &&
                       hasOpenURL("https://example.com/r2-display-none") &&
                       hasOpenURL("https://example.com/r2-visibility-hidden") &&
                       hasOpenURL("https://example.com/r2-hidden-parent") &&
                       hasExplicitDownload("https://example.com/r2-connected-dl") &&
                       hasOpenURL("https://example.com/cite") &&
                       hasOpenURL("https://example.com/r2-same-card") &&
                       hasOpenURL("https://example.com/r2-data-link") &&
                       hasOpenURL("https://example.com/r2-data-external-url") &&
                       hasOpenURL("https://example.com/r2-anchor-data-link")
            }
            let r2Messages = messageSink.messages
            try require(!r2Messages.contains {
                let type = $0["type"] as? String
                let url = $0["url"] as? String ?? ""
                return (type == "openURL" || type == "download") &&
                    (url.contains("r2-diff-a") || url.contains("r2-diff-b"))
            }, "Multi-destination button never triggers openURL or download")
            messageSink.messages.removeAll()
            let bridgeResult = try js(web, """
                const main = document.querySelector('main');
                const origFetch = window.fetch;
                const createdURLs = [];
                const cleanupNodes = [];
                window.__allowSyntheticClick = true;
                try {
                    // 1) Credentialed URLs must not be bridged by routeURL (click or window.open).
                    window.openedURLs.length = 0;
                    const credDownload = 'https://user:pass@github.com/quangtruong2003/chatgpt-ios-wrapper/releases/latest/download/ChatGPTWeb-unsigned.ipa';
                    const credExternal = 'https://user:pass@example.com/landing';
                    const probeBtn = document.createElement('button');
                    probeBtn.type = 'button';
                    probeBtn.textContent = 'Gesture';
                    main.append(probeBtn);
                    cleanupNodes.push(probeBtn);
                    probeBtn.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, button: 0}));

                    if (window.open(credDownload, '_blank') === null) return 'FAIL:credDownload-window-open';
                    if (window.open(credExternal, '_blank') === null) return 'FAIL:credExternal-window-open';
                    if (window.openedURLs.length !== 2) return 'FAIL:openedURLs-count:' + window.openedURLs.length;
                    if (window.open('https://example.com/landing', '_blank') !== null) return 'FAIL:normal-external-open';

                    for (const href of [credDownload, credExternal]) {
                        const a = document.createElement('a');
                        a.href = href;
                        a.textContent = 'CredLink';
                        let bubbleReached = false;
                        let sawDefaultPrevented = true;
                        a.addEventListener('click', ev => {
                            bubbleReached = true;
                            sawDefaultPrevented = ev.defaultPrevented;
                            ev.preventDefault();
                        });
                        main.append(a);
                        cleanupNodes.push(a);
                        a.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, button: 0}));
                        if (!bubbleReached || sawDefaultPrevented) return 'FAIL:cred-anchor:' + href;
                    }

                    // 2) previewImage aborts in-flight fetch on history.pushState('/c/route-b'),
                    //    ?temporary-chat=true toggle, and history.back() popstate without image.click() fallback.
                    const canvas = document.createElement('canvas');
                    canvas.width = 120;
                    canvas.height = 120;
                    const ctx = canvas.getContext('2d');
                    ctx.fillStyle = '#22aa66';
                    ctx.fillRect(0, 0, 120, 120);
                    const pngBlob = await new Promise(resolve => canvas.toBlob(resolve, 'image/png'));
                    if (!pngBlob) return 'FAIL:canvas-toBlob';
                    const makeImage = () => {
                        const blobURL = URL.createObjectURL(pngBlob);
                        createdURLs.push(blobURL);
                        const img = document.createElement('img');
                        img.style.cssText = 'display:block;width:120px;height:120px';
                        img.src = blobURL;
                        main.append(img);
                        cleanupNodes.push(img);
                        return img;
                    };
                    const img1 = makeImage();
                    const img2 = makeImage();
                    const img3 = makeImage();
                    const img4 = makeImage();
                    const img5 = makeImage();
                    await Promise.all([img1.decode(), img2.decode(), img3.decode(), img4.decode(), img5.decode()]);

                    let pendingSignals = [];
                    let holdPending = true;
                    window.fetch = (url, options) => {
                        if (holdPending) {
                            return new Promise((resolve, reject) => {
                                const sig = options?.signal;
                                pendingSignals.push(sig);
                                if (sig?.aborted) {
                                    reject(new DOMException('Aborted', 'AbortError'));
                                    return;
                                }
                                sig?.addEventListener('abort', () => {
                                    reject(new DOMException('Aborted', 'AbortError'));
                                }, {once: true});
                            });
                        }
                        return Promise.resolve(new Response(pngBlob, {status: 200, headers: {'content-type': 'image/png'}}));
                    };

                    let fallback1 = 0;
                    const origClick1 = img1.click.bind(img1);
                    img1.click = () => { fallback1++; return origClick1(); };
                    img1.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, button: 0}));
                    if (pendingSignals.length !== 1 || pendingSignals[0].aborted) return 'FAIL:img1-start:' + pendingSignals.length;

                    // pushState changing route path must abort synchronously and clear imagePending.
                    history.pushState({}, '', '/c/route-b');
                    if (!pendingSignals[0].aborted) return 'FAIL:pushState-path-abort';

                    holdPending = false;
                    img2.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, button: 0}));
                    await new Promise(resolve => setTimeout(resolve, 60));
                    if (fallback1 !== 0) return 'FAIL:img1-fallback:' + fallback1;

                    // pushState toggling ?temporary-chat=true must also abort synchronously and clear imagePending.
                    holdPending = true;
                    let fallback3 = 0;
                    const origClick3 = img3.click.bind(img3);
                    img3.click = () => { fallback3++; return origClick3(); };
                    img3.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, button: 0}));
                    if (pendingSignals.length !== 2 || pendingSignals[1].aborted) return 'FAIL:img3-start:' + pendingSignals.length;

                    history.pushState({}, '', '?temporary-chat=true');
                    if (!pendingSignals[1].aborted) return 'FAIL:pushState-temp-abort';
                    await new Promise(resolve => setTimeout(resolve, 30));
                    if (fallback3 !== 0) return 'FAIL:img3-fallback:' + fallback3;

                    // popstate via history.back() must also abort in-flight fetch without image.click() fallback.
                    let fallback4 = 0;
                    const origClick4 = img4.click.bind(img4);
                    img4.click = () => { fallback4++; return origClick4(); };
                    img4.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, button: 0}));
                    if (pendingSignals.length !== 3 || pendingSignals[2].aborted) return 'FAIL:img4-start:' + pendingSignals.length;

                    history.back();
                    for (let attempt = 0; attempt < 30 && !pendingSignals[2].aborted; attempt++) {
                        await new Promise(resolve => setTimeout(resolve, 15));
                    }
                    if (!pendingSignals[2].aborted) return 'FAIL:popstate-abort';
                    await new Promise(resolve => setTimeout(resolve, 30));
                    if (fallback4 !== 0) return 'FAIL:img4-fallback:' + fallback4;

                    // Explicit non-image MIME rejection triggers imageFailed + fallback click.
                    window.fetch = async () => new Response('<html>not-an-image</html>', {
                        status: 200,
                        headers: {'content-type': 'text/html; charset=utf-8'}
                    });
                    let fallback5 = 0;
                    const origClick5 = img5.click.bind(img5);
                    img5.click = () => { fallback5++; return origClick5(); };
                    img5.dispatchEvent(new MouseEvent('click', {bubbles: true, cancelable: true, button: 0}));
                    for (let attempt = 0; attempt < 30 && fallback5 === 0; attempt++) {
                        await new Promise(resolve => setTimeout(resolve, 15));
                    }
                    return fallback5 === 1 ? 'ok' : 'FAIL:img5-fallback:' + fallback5;
                } catch (err) {
                    return 'ERR:' + String(err && (err.stack || err.message || err));
                } finally {
                    window.__allowSyntheticClick = false;
                    window.fetch = origFetch;
                    for (const node of cleanupNodes) node.remove();
                    for (const url of createdURLs) URL.revokeObjectURL(url);
                }
                """) as? String ?? "nil"
            try require(bridgeResult == "ok", "Real WKWebView bridge checks failed: \(bridgeResult)")
            try wait("WKScriptMessageHandler bridge messages") {
                let msgs = messageSink.messages
                return msgs.contains { ($0["type"] as? String) == "openURL" && ($0["url"] as? String) == "https://example.com/landing" } &&
                       msgs.contains { ($0["type"] as? String) == "imagePreview" } &&
                       msgs.contains { ($0["type"] as? String) == "imageFailed" }
            }
            let bridgeMessages = messageSink.messages
            try require(!bridgeMessages.contains {
                let type = $0["type"] as? String
                let url = $0["url"] as? String ?? ""
                return (type == "openURL" || type == "download") && url.contains("user:pass@")
            }, "Credentialed URLs never reach native download/openURL handler")
        }
        print("Real macOS WKWebView: rich-text paste, input events, screenshot, and back history: PASS")
    }
}

@MainActor
final class LoadDelegate: NSObject, WKNavigationDelegate {
    var finished=false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished=true }
}

@MainActor
final class ScriptMessageSink: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] {
            messages.append(body)
        }
    }
}

final class LoopbackHTMLServer {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.loopback.http")
    private let responseData: Data
    private(set) var port: UInt16 = 0

    init(html: String) throws {
        let body = Data(html.utf8)
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var data = Data(header.utf8)
        data.append(body)
        self.responseData = data
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        self.listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        var signaled = false
        var startError: Error?
        listener.stateUpdateHandler = { [weak self] state in
            guard !signaled else { return }
            switch state {
            case .ready:
                self?.port = self?.listener.port?.rawValue ?? 0
                signaled = true
                ready.signal()
            case .failed(let error):
                startError = error
                signaled = true
                ready.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [responseData, queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in
                connection.send(content: responseData, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, startError == nil, port > 0 else {
            listener.cancel()
            throw startError ?? ToolbarWebKitTest.Failure.timeout("Loopback server start")
        }
    }

    func stop() {
        listener.cancel()
    }
}
