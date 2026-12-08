#if DEBUG
import Foundation
import UIKit
import WebKit
import UniformTypeIdentifiers

extension Browser {
    nonisolated static func fixtureDataProvider(name: String, typeIdentifier: String, data: Data) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = name
        provider.registerDataRepresentation(forTypeIdentifier: typeIdentifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    func loadToolbarUITestFixture() {
        guard !started else { return }
        started = true
        if ProcessInfo.processInfo.arguments.contains("--nonchat-scroll-ui-test") {
            // Model a non-chat SPA route with a non-scrolling root and an
            // independently scrolling page/dialog, as used by app directories.
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>
            html,body{height:100%;margin:0;overflow:hidden;font:18px -apple-system;background:white;color:black}
            header{position:absolute;top:0;left:0;right:0;height:86px;text-align:center}
            button{font:16px -apple-system;padding:8px}
            main{position:absolute;inset:86px 0 0;overflow-y:auto;overscroll-behavior:contain}
            .item{height:110px;padding:12px;border-bottom:1px solid #ddd;box-sizing:border-box}
            #dialog{position:absolute;inset:86px 0 0;background:white;overflow-y:auto;overscroll-behavior:contain;z-index:2}
            </style></head><body>
            <header><div id="status">Directory at top</div><button id="open">Open settings</button></header>
            <main id="directory"></main>
            <div id="dialog" role="dialog" aria-label="Settings" hidden></div>
            <script>
            const directory=document.getElementById('directory'),dialog=document.getElementById('dialog'),status=document.getElementById('status');
            for(let i=0;i<24;i++){
              for(const panel of [directory,dialog]){
                const row=document.createElement('div');row.className='item';row.textContent=(panel===directory?'App ':'Setting ')+(i+1);panel.append(row);
              }
            }
            directory.addEventListener('scroll',()=>{status.textContent=directory.scrollTop>80?'Directory scrolled':'Directory at top'},{passive:true});
            dialog.addEventListener('scroll',()=>{status.textContent=dialog.scrollTop>80?'Settings scrolled':'Settings at top'},{passive:true});
            document.getElementById('open').onclick=()=>{directory.hidden=true;dialog.hidden=false;status.textContent='Settings at top'};
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: URL(string: "https://chatgpt.com/apps")!)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--response-navigation-ui-test") {
            let modern = ProcessInfo.processInfo.arguments.contains("--response-navigation-modern")
            let turns = modern ? """
            <div class="timeline-content">
            <div style="height:80px"></div>
            <div class="turn" data-turn-key="q1"><div data-content-search-unit-key="q1:0:user">Question one</div></div>
            <div class="turn" data-turn-key="a1"><div data-content-search-turn-key="a1"><div data-content-search-unit-key="a1:0:assistant"><h4 data-conversation-role="assistant" class="sr">ChatGPT said</h4>First response</div></div></div>
            <div class="turn" data-turn-key="q2"><h4 data-message-attribution class="sr">You said:</h4><div data-chatgpt-search-unit-key="q2:0:user"><div data-user-message-bubble>Question two</div></div><div data-testid="processing-duration">Processed in 7m 2s</div></div>
            <div class="turn" data-turn-key="a2"><div data-chatgpt-search-unit-key="a2:0:assistant">Second response</div><div data-chatgpt-search-unit-key="a2:1:assistant">Second response continuation</div></div>
            <div class="turn" data-turn-key="q3"><div data-user-message-bubble="true">Question three</div></div>
            <div class="turn" data-turn-key="a3"><h4 data-conversation-role="assistant" class="sr">ChatGPT said</h4><div data-chatgpt-search-message-ids="a3">Third response</div></div>
            <div style="height:200px"></div></div>
            """ : """
            <div style="height:80px"></div>
            <article data-turn="user" data-turn-id="q1">Question one</article>
            <article data-turn="assistant" data-turn-id="a1"><div data-message-author-role="assistant">First response</div></article>
            <article data-turn="user" data-turn-id="q2"><h4 data-message-attribution class="sr">You said:</h4><div data-user-message-bubble>Question two</div><button>Copy</button></article>
            <article data-testid="conversation-turn-4" data-turn-id="a2"><div data-message-author-role="assistant">Second response</div><div data-message-author-role="assistant">Second response continuation</div></article>
            <article data-turn="user" data-turn-id="q3">Question three</article>
            <article data-turn="assistant" data-turn-id="a3">Third response</article>
            <div style="height:200px"></div>
            """
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
            <style>
            html,body{margin:0;height:100%;overflow:hidden;font:18px -apple-system}
            #status{position:fixed;top:0;left:0;right:0;height:44px;line-height:44px;background:white;color:black;z-index:5;text-align:center}
            #transcript{position:absolute;inset:44px 0 0;overflow-y:auto;scroll-behavior:smooth;scroll-padding-top:12px}
            article,.turn{height:850px;padding:0 16px;box-sizing:border-box}
            .timeline-content{flex:none;width:100%}
            .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
            </style></head><body>
            <div id="status">Preparing response fixture</div>
            <main hidden><div data-message-author-role="user">Hidden prompt</div></main>
            <main><div id="transcript">
            \(turns)
            </div></main>
            <script>
            const panel=document.getElementById('transcript');
            const modern=\(modern ? "true" : "false");
            if(modern){
              panel.setAttribute('data-app-action-timeline-scroll','');
              panel.style.display='flex';
              panel.style.flexDirection='column-reverse';
            }
            const report=()=>{
              let status=(modern ? Math.abs(panel.scrollTop)<=3 : panel.scrollHeight-panel.clientHeight-panel.scrollTop<=3)?'At bottom':'Between messages';
              for (const [id,name] of [['q1','First sent message start'],['q2','Second sent message start'],['q3','Third sent message start']]){
                const node=document.querySelector('[data-turn-id="'+id+'"],[data-turn-key="'+id+'"]');
                if(Math.abs(node.getBoundingClientRect().top-panel.getBoundingClientRect().top-12)<=3) status=name;
              }
              document.getElementById('status').textContent=status;
            };
            panel.addEventListener('scroll',report,{passive:true});
            window.addEventListener('load',()=>requestAnimationFrame(()=>{
              panel.scrollTo({top:modern?0:panel.scrollHeight,behavior:'instant'});report()
            }));
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: home)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--downloads-ui-test") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-fixture-\(UUID())", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("Report".utf8).write(to: folder.appendingPathComponent("Report.txt"))
                try Data([0, 1, 2]).write(to: folder.appendingPathComponent("Archive.ipa"))
                downloadsFixtureDirectory = folder
            } catch {
                webView.loadHTMLString("<p>Downloads fixture failed</p>", baseURL: home)
                return
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--navigation-ui-test") {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("navigation-fixture-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let one = folder.appendingPathComponent("one.html")
                let two = folder.appendingPathComponent("two.html")
                let first = """
                <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
                <body style="font:20px -apple-system;padding:16px">
                <p>Page one</p><button onclick="location.href='two.html'">Open page two</button>
                </body></html>
                """
                let second = """
                <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
                <body style="font:20px -apple-system;padding:16px"><p>Page two</p></body></html>
                """
                try first.write(to: one, atomically: true, encoding: .utf8)
                try second.write(to: two, atomically: true, encoding: .utf8)
                navigationFixtureDirectory = folder
                webView.loadFileURL(one, allowingReadAccessTo: folder)
            } catch {
                webView.loadHTMLString("<p>Navigation fixture failed</p>", baseURL: home)
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--chat-links-ui-test") {
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
            <body style="background:#fff;color:#111;font:18px -apple-system;padding:24px">
            <main>
              <p>Chat links ready</p>
              <p><a href="https://docs.swift.org/swift-book/">Swift Documentation</a></p>
              <aside><button type="button"><a href="https://example.com/research-paper">Research Citation</a></button></aside>
              <p><a href="https://example.com/report.pdf" download>Quarterly Report PDF</a></p>
              <p><a href="mailto:support@example.com">Email Support</a></p>
              <nav><a href="https://example.com/nav-excluded">Nav Link</a></nav>
              <p><a href="https://chatgpt.com/c/internal-chat">Internal Chat</a></p>
            </main>
            </body></html>
            """
            webView.loadHTMLString(fixture, baseURL: home)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--quick-camera-ui-test") ||
           ProcessInfo.processInfo.arguments.contains("--quick-camera-denied-ui-test") {
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
            <body style="font:20px -apple-system;padding:16px">
            <div id="prompt-textarea" contenteditable="true" style="min-height:60px">Keep draft</div>
            <p id="camera-result">Waiting for camera</p>
            <p id="camera-zoom-result">Normal zoom</p>
            <button id="new-chat-test">Start new chat</button>
            <input id="upload-photos" type="file" accept="image/*" multiple hidden>
            <script>
            let count=0;
            const receive=async e=>{
              const file=e.target.files[0];
              const bytes=file?new Uint8Array(await file.arrayBuffer()):[];
              if(file?.type==='image/jpeg' && bytes[0]===255 && bytes[1]===216 &&
                 document.querySelector('[contenteditable]:not([hidden])').textContent==='Keep draft'){
                const image=new Image();
                const url=URL.createObjectURL(file);
                image.onload=()=>{
                  if(image.naturalWidth===2560 && image.naturalHeight===1280){
                    document.getElementById('camera-result').textContent='Camera photo attached '+(++count);
                  } else {
                    document.getElementById('camera-result').textContent='Incorrect JPEG dimensions';
                  }
                  URL.revokeObjectURL(url);
                };
                image.onerror=()=>{URL.revokeObjectURL(url);document.getElementById('camera-result').textContent='Invalid JPEG'};
                image.src=url;
              }
            };
            document.getElementById('upload-photos').addEventListener('change',receive);
            document.getElementById('new-chat-test').addEventListener('click',e=>{
                document.getElementById('prompt-textarea').hidden=true;
                document.getElementById('upload-photos').remove();
                const form=document.createElement('form');
                form.innerHTML='<div contenteditable="true" role="textbox" style="min-height:60px">Keep draft</div><button type="button" id="composer-plus-btn">+</button>';
                document.body.append(form);
                form.querySelector('button').addEventListener('click',()=>{
                    const field=form.querySelector('[contenteditable]');
                    field.replaceWith(field.cloneNode(true));
                    setTimeout(()=>{
                        const input=document.createElement('input');
                        input.type='file';input.accept='image/*';input.hidden=true;
                        input.addEventListener('change',receive);
                        document.body.append(input);
                    },150);
                },{once:true});
                e.target.textContent='New chat ready';
            });
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: home)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--clipboard-ui-test") {
            let text = NSItemProvider(object: "Native clipboard text" as NSString)
            let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { ctx in
                UIColor.red.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            }
            let image = Self.fixtureDataProvider(name: "clipboard-photo.png", typeIdentifier: UTType.png.identifier, data: png)
            let file = Self.fixtureDataProvider(name: "clipboard-note.txt", typeIdentifier: UTType.utf8PlainText.identifier, data: Data("clipboard file bytes".utf8))
            let forwardedOnly = ProcessInfo.processInfo.arguments.contains("--clipboard-forwarded-test")
            let imageOnly = forwardedOnly || ProcessInfo.processInfo.arguments.contains("--clipboard-image-alias-test")
            let fileURLOnly = ProcessInfo.processInfo.arguments.contains("--clipboard-file-url-test")
            let textOverLimit = ProcessInfo.processInfo.arguments.contains("--clipboard-text-limit-ui-test")
            if textOverLimit {
                let chunk = String(repeating: "a", count: ClipboardPayload.maxTextBytes / 2) as NSString
                UIPasteboard.general.setItemProviders([NSItemProvider(object: chunk), NSItemProvider(object: chunk)],
                                                      localOnly: true, expirationDate: Date().addingTimeInterval(120))
            } else if fileURLOnly {
                let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-real.txt")
                try? Data("real file contents".utf8).write(to: fileURL, options: .atomic)
                UIPasteboard.general.setItemProviders([NSItemProvider(object: fileURL as NSURL)], localOnly: true,
                                                      expirationDate: Date().addingTimeInterval(120))
            } else if imageOnly {
                // Real pasteboard dictionary: one image with a competing text URL.
                UIPasteboard.general.setItems([[UTType.png.identifier: png,
                    UTType.utf8PlainText.identifier: "https://example.invalid/image.png"]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
            } else {
                UIPasteboard.general.setItemProviders([text, image, file], localOnly: true,
                                                      expirationDate: Date().addingTimeInterval(120))
            }
            let fixture = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
            <body style="font:20px -apple-system;padding:16px">
            <div id="prompt-textarea" contenteditable="true" role="textbox" aria-label="Composer" style="border:1px solid #999;min-height:80px;\(ProcessInfo.processInfo.arguments.contains("--toolbar-layout-ui-test") ? "position:fixed;left:20px;right:20px;bottom:20px" : "")">Draft: </div>
            <p id="text-result">Waiting for text</p><p id="file-result">Waiting for files</p>
            <input id="upload-files" type="file" multiple hidden>
            <input id="upload-photos" type="file" accept="image/*" multiple hidden>
            <input type="file" accept="image/*" capture="environment" hidden>
            <script>
              const editor=document.getElementById('prompt-textarea');
              document.execCommand=()=>false;
              editor.addEventListener('input',()=>{document.getElementById('text-result').textContent=editor.textContent.includes('Native clipboard text')?'Text pasted':'Wrong text'});
              // Simulate an editor which cancels paste but does NOT attach files.
              editor.addEventListener('paste',e=>{if(e.clipboardData.files.length)e.preventDefault()});
              const receive=async e=>{
                const files=Array.from(e.target.files);
                const picture=files.find(f=>f.type==='image/png');
                const note=files.find(f=>f.name==='clipboard-note.txt');
                const result=document.getElementById('file-result');
                const bytes=picture?new Uint8Array(await picture.arrayBuffer()):[];
                const validPNG=bytes[0]===137&&bytes[1]===80&&bytes[2]===78&&bytes[3]===71;
                const realFile=files.find(f=>f.name==='clipboard-real.txt');
                if(realFile && files.length===1 && (await realFile.text())==='real file contents' && e.target.id==='upload-files' && editor.textContent==='Draft: ') {
                  result.textContent='Real file pasted';
                } else if(validPNG && files.length===1 && editor.textContent==='Draft: ' && e.target.id==='upload-photos') {
                  result.textContent='Image pasted without URL';
                } else if(note && files.length===1 && (await note.text())==='clipboard file bytes' && e.target.id==='upload-files') {
                  result.textContent='Selected file pasted';
                } else if(validPNG && note && (await note.text())==='clipboard file bytes' && e.target.id==='upload-files') {
                  result.textContent='Image and file pasted';
                } else result.textContent='Wrong file payload';
              };
              document.getElementById('upload-files').addEventListener('change',receive);
              document.getElementById('upload-photos').addEventListener('change',receive);
              if (\(forwardedOnly ? "true" : "false")) {
                document.querySelectorAll('input[type="file"]').forEach(input=>input.remove());
                editor.addEventListener('paste', async e=>{
                  const files=Array.from(e.clipboardData.files);
                  if (files.length!==1 || files[0].type!=='image/png') return;
                  e.preventDefault();
                  const bytes=new Uint8Array(await files[0].arrayBuffer());
                  if(bytes[0]===137 && bytes[1]===80 && bytes[2]===78 && bytes[3]===71) {
                    document.getElementById('file-result').textContent='Image forwarded silently';
                  }
                });
              }
            </script></body></html>
            """
            webView.loadHTMLString(fixture, baseURL: home)
            return
        }
        let html = """
        <!doctype html>
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
          body { background:#fff; color:#111; font:18px -apple-system; padding:24px; }
          button,input { display:block; width:100%; min-height:52px; margin:18px 0; font-size:18px; }
          #scroll-marker { margin-top:900px; }
        </style></head><body>
          <button id="web-touch-test" onclick="document.getElementById('web-input-test').blur();document.getElementById('web-result').textContent='Web tap received '+(++window.tapCount)">Tap web page</button>
          <p id="web-result">Waiting for web tap</p>
          <script>window.tapCount=0;</script>
          <input id="web-input-test" aria-label="Web input test" placeholder="Type here" onfocus="document.getElementById('focus-state').textContent='Web input focused'" onblur="document.getElementById('focus-state').textContent='Web input blurred'">
          <p id="focus-state">Web input blurred</p>
          <button id="popup-test" onclick="window.open('about:blank','_blank');this.textContent='Popup requested'">Request blank popup</button>
          <p id="scroll-marker">Scroll target</p>
          <script>
            addEventListener('scroll', () => {
              const marker = document.getElementById('scroll-marker');
              if (marker.getBoundingClientRect().bottom <= innerHeight && scrollY > 0) {
                marker.textContent = 'Scroll reached the bottom';
              }
            }, {passive:true});
          </script>
        </body></html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://chatgpt.com/"))
    }
}
#endif
