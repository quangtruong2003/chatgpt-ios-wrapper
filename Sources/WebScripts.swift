import Foundation

enum WebScripts {
    // Hide only the actual composer, not the page footer or chat transcript.
    // Attribute-based styling preserves the live React editor and its draft.
    static let composerVisibility = #"""
    (() => {
      if (location.hostname !== 'chatgpt.com') return;
      let hidden = false, observer = null, scheduled = false;
      const marker = 'data-native-composer-hidden';
      const selector = '#prompt-textarea,textarea[name="prompt"],[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea';
      const fallback = 'form .ProseMirror[contenteditable="true"],form [contenteditable="true"][role="textbox"]';
      const relevantQuery = selector + ',' + fallback + ',[' + marker + ']';
      const hasElementNode = list => {
        if (!list) return false;
        for (const n of list) if (n?.nodeType === 1) return true;
        return false;
      };
      const sync = () => {
        scheduled = false;
        const root = document.documentElement;
        if (!root) return;
        let style = document.getElementById('native-composer-visibility-style');
        if (!style) {
          style = document.createElement('style');
          style.id = 'native-composer-visibility-style';
          style.textContent = '[data-native-composer-hidden="true"]{display:none!important}';
          (document.head || root).appendChild(style);
        }
        const candidates = query => Array.from(document.querySelectorAll(query)).filter(node =>
          !node.closest('[hidden],[inert],[aria-hidden="true"]') &&
          (node.closest('['+marker+']') || node.getClientRects().length));
        const primary = hidden ? candidates(selector) : [];
        const editors = hidden ? (primary.length ? primary : candidates(fallback)) : [];
        const composers = new Set(editors.map(editor => editor.closest('form,[data-testid="composer"]') || editor));
        document.querySelectorAll('['+marker+']').forEach(node => {
          if (!composers.has(node)) node.removeAttribute(marker);
        });
        composers.forEach(composer => {
          if (composer.getAttribute(marker) === 'true') return;
          if (composer.contains(document.activeElement)) document.activeElement.blur();
          composer.setAttribute(marker, 'true');
        });
      };
      // Streaming assistant text can mutate the transcript many times per
      // second. Only composer-related changes can require a rescan.
      const relevant = records => {
        const matches = n => n?.nodeType === 1 &&
          (n.matches(relevantQuery) || !!n.querySelector(relevantQuery));
        for (const r of records) {
          const target = r.target;
          // Plain text changes cannot create or remove a composer.
          if (r.type === 'childList' &&
              !hasElementNode(r.addedNodes) &&
              !hasElementNode(r.removedNodes)) continue;
          if (target?.closest?.('[data-message-author-role],[data-testid^="conversation-turn-"],[data-message-role],[data-message-author],[data-turn],[data-turn-key],[data-content-search-turn-key],[data-content-search-unit-key],[data-chatgpt-search-unit-key],[data-conversation-transcript]') && !target.closest?.('['+marker+']')) continue;
          if (r.type === 'attributes') {
            if (target?.matches?.(relevantQuery) || target?.closest?.('form,[data-testid="composer"]') || matches(target)) return true;
            continue;
          }
          if (target?.closest?.('form,[data-testid="composer"],['+marker+']')) return true;
          for (const n of r.addedNodes) if (matches(n)) return true;
          for (const n of r.removedNodes) if (matches(n)) return true;
        }
        return false;
      };
      const schedule = records => {
        if (!hidden || scheduled || !relevant(records)) return;
        scheduled = true;
        requestAnimationFrame(() => { if (hidden) sync(); else scheduled = false; });
      };
      window.__nativeComposerVisibility = value => {
        hidden = !!value;
        observer?.disconnect();
        observer = null;
        sync();
        if (hidden) {
          observer = new MutationObserver(schedule);
          observer.observe(document, {childList:true,subtree:true,attributes:true,attributeFilter:['id','hidden','aria-hidden','inert','data-testid']});
        }
      };
    })();
    """#

    // Geometry is opt-in only while the toolbar is docked. The observer follows
    // the actual composer across SPA remounts, without observing its transcript.
    // No DOM styles, keyboard focus or editor state are changed here.
    static let dockGeometry = #"""
    (() => {
      if (location.hostname !== 'chatgpt.com') return;
      const selector = '#prompt-textarea,textarea[name="prompt"],[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea';
      const fallback = 'form .ProseMirror[contenteditable="true"],form [contenteditable="true"][role="textbox"]';
      const query = selector + ',' + fallback;
      let active = false, frame = 0, last = '', owner = null, editorNode = null, mutations = null, sizes = null;
      let needsDiscovery = true;
      // A viewport transition owns its own timing. Never feed intermediate
      // keyboard geometry back to UIKit and cause another WebKit resize.
      let viewportTimer = null, viewportChangedAt = -Infinity, viewportKey = '';
      const viewportSettleMs = 100;
      const transcriptSelector = '[data-message-author-role],[data-testid^="conversation-turn-"],[data-message-role],[data-message-author],[data-turn],[data-turn-key],[data-content-search-turn-key],[data-content-search-unit-key],[data-chatgpt-search-unit-key],[data-conversation-transcript]';
      const findOwner = editor => {
        const form = editor.closest('form,[data-testid="composer"]');
        for (let node = editor.parentElement; node; node = node.parentElement) {
          if (node.classList.contains('group/composer') || node.dataset?.testid === 'composer') return node;
          // Some web variants put the visible rounded composer inside a wider form.
          if (form && form.contains(node) && node.querySelector('button') &&
              parseFloat(getComputedStyle(node).borderTopLeftRadius) >= 16) return node;
          if (node === form || node === document.body) break;
        }
        return form || editor;
      };
      const emit = () => {
        frame = 0;
        if (!active || viewportTimer !== null) return;
        const viewport = window.visualViewport;
        if (viewport && (Math.abs(viewport.scale - 1) > 0.02 ||
            Math.abs(viewport.offsetTop) > 1 || Math.abs(viewport.offsetLeft) > 1)) { last = ''; return; }
        const vw = viewport?.width || innerWidth, vh = viewport?.height || innerHeight;
        const measure = candidate => {
          if (!candidate || !candidate.isConnected) return null;
          const r = candidate.getBoundingClientRect();
          if (r.width <= 0 || r.height <= 0 || r.bottom > vh + 1 ||
              r.left < -1 || r.right > vw + 1 || vh - r.bottom > 96) return null;
          return r;
        };
        // Keyboard/viewport/ResizeObserver signals usually change geometry,
        // not editor identity. Reuse the known owner without scanning the DOM.
        let next = owner, nextEditor = editorNode, rect = null;
        if (!needsDiscovery && editorNode?.isConnected && owner?.contains(editorNode) &&
            !editorNode.closest('[hidden],[inert],[aria-hidden="true"],[data-native-composer-hidden]')) {
          rect = measure(owner);
        }
        if (!rect && !needsDiscovery && editorNode?.isConnected && owner?.contains(editorNode) &&
            !editorNode.closest('[hidden],[inert],[aria-hidden="true"],[data-native-composer-hidden]')) {
          // A known owner may be temporarily offscreen during a transition.
          // Wait for its next resize/viewport event instead of scanning.
          last = '';
          return;
        }
        if (!rect) {
          next = null; nextEditor = null;
          const candidates = q => Array.from(document.querySelectorAll(q)).filter(editor =>
            !editor.closest('[hidden],[inert],[aria-hidden="true"],[data-native-composer-hidden],'+transcriptSelector) &&
            editor.getClientRects().length > 0);
          const primary = candidates(selector);
          const editors = primary.length ? primary : candidates(fallback);
          for (const editor of editors) {
            const candidate = findOwner(editor), r = measure(candidate);
            if (r && (!rect || r.bottom > rect.bottom)) { next = candidate; nextEditor = editor; rect = r; }
          }
        }
        needsDiscovery = !rect;
        editorNode = nextEditor;
        if (owner !== next) {
          if (owner) sizes?.unobserve(owner);
          owner = next;
          if (owner) sizes?.observe(owner);
        }
        if (!rect) { last = ''; return; }
        const round = n => Math.round(n * 2) / 2;
        const payload = {type:'composerGeometry',x:round(rect.left),width:round(rect.width),
          viewportWidth:round(vw),viewportHeight:round(vh),trailingSpace:round(Math.max(0,vh-rect.bottom))};
        const key = JSON.stringify(payload);
        if (key === last) return;
        try {
          const handler = window.webkit?.messageHandlers?.chatWrapper;
          if (!handler) return;
          handler.postMessage(payload);
          last = key;
        } catch (_) {}
      };
      const schedule = () => { if (active && !frame && viewportTimer === null) frame = requestAnimationFrame(emit); };
      const readViewportKey = () => {
        const v = window.visualViewport;
        return [innerWidth,innerHeight,v?.width,v?.height,v?.offsetTop,v?.offsetLeft,v?.scale].join('|');
      };
      const settled = () => {
        const remaining = viewportSettleMs - (performance.now()-viewportChangedAt);
        if (remaining > 0) { viewportTimer = setTimeout(settled,remaining); return; }
        viewportTimer = null;
        schedule();
      };
      const viewportEvent = () => {
        if (!active) return;
        const key = readViewportKey();
        if (key === viewportKey) { schedule(); return; }
        viewportKey = key;
        viewportChangedAt = performance.now();
        if (frame) { cancelAnimationFrame(frame); frame = 0; }
        if (viewportTimer === null) viewportTimer = setTimeout(settled,viewportSettleMs);
      };
      const hasElementNode = list => {
        if (!list) return false;
        for (const n of list) if (n?.nodeType === 1) return true;
        return false;
      };
      const matches = n => n?.nodeType === 1 && (n.matches(query) || !!n.querySelector(query));
      const relevant = records => {
        if (owner && (!owner.isConnected || !editorNode?.isConnected)) return true;
        for (const r of records) {
          const t = r.target;
          // ResizeObserver already handles changes in the composer's size.
          // Do not rescan the DOM for text-only typing or streaming updates.
          if (r.type === 'childList' &&
              !hasElementNode(r.addedNodes) &&
              !hasElementNode(r.removedNodes)) continue;
          if (t.closest?.(transcriptSelector)) continue;
          if (owner && owner.contains(t)) {
            // Text editing, formatting, send-button state and attachment chips
            // do not change editor identity. ResizeObserver measures growth.
            // Only changes to the editor/owner or a newly inserted editor
            // invalidate the cache (including a replaced editor in same form).
            if (r.type === 'attributes') {
              if (t === owner || t === editorNode || t.contains(editorNode)) return true;
              if (t.matches?.(query)) return true;
              continue;
            }
            if (editorNode.contains(t)) continue;
            for (const n of r.addedNodes) if (matches(n)) return true;
            continue;
          }
          if (owner && t.contains(owner) && r.type === 'attributes') return true;
          if (r.type === 'attributes') {
            // An ancestor attribute change can affect visibility, but never
            // search its entire subtree while a valid composer is known.
            if (t.matches?.(query) || (!owner && matches(t))) return true;
          } else {
            for (const n of r.addedNodes) if (matches(n)) return true;
            for (const n of r.removedNodes) if (matches(n)) return true;
          }
        }
        return false;
      };
      window.__nativeDockGeometry = enabled => {
        enabled = !!enabled;
        if (enabled === active) { if (enabled) { last = ''; needsDiscovery = true; schedule(); } return; }
        active = enabled;
        if (enabled) {
          sizes = new ResizeObserver(schedule);
          mutations = new MutationObserver(records => {
            if (needsDiscovery && frame) return;
            if (relevant(records)) { needsDiscovery = true; schedule(); }
          });
          mutations.observe(document, {childList:true,subtree:true,attributes:true,
            attributeFilter:['id','hidden','inert','aria-hidden','data-testid','data-native-composer-hidden']});
          viewportKey = readViewportKey();
          addEventListener('resize', viewportEvent, {passive:true});
          window.visualViewport?.addEventListener('resize', viewportEvent, {passive:true});
          window.visualViewport?.addEventListener('scroll', viewportEvent, {passive:true});
          schedule();
        } else {
          if (frame) cancelAnimationFrame(frame);
          if (viewportTimer !== null) clearTimeout(viewportTimer);
          viewportTimer = null; viewportKey = ''; viewportChangedAt = -Infinity;
          frame = 0; last = ''; owner = null; editorNode = null; needsDiscovery = true;
          sizes?.disconnect(); sizes = null;
          mutations?.disconnect(); mutations = null;
          removeEventListener('resize', viewportEvent);
          window.visualViewport?.removeEventListener('resize', viewportEvent);
          window.visualViewport?.removeEventListener('scroll', viewportEvent);
        }
      };
    })();
    """#

    static let page = #"""
    (() => {
      if (location.hostname !== 'chatgpt.com') return;

      // WKWebView does not expose the Web Share API. Bridge it to UIKit so ChatGPT's
      // Share action opens the real iOS activity sheet instead of silently doing nothing.
      const postNative = payload => {
        try {
          const handler = window.webkit?.messageHandlers?.chatWrapper;
          if (!handler || typeof handler.postMessage !== 'function') return false;
          handler.postMessage(payload);
          return true;
        } catch (_) { return false; }
      };

      // Keep functional composer buttons from focusing the text editor on iOS.
      // Preserve normal click dispatch, native file pickers, and deliberate text editing.
      const focusInputSelector = '#prompt-textarea,input,textarea,select,[contenteditable="true"]';
      const actionSelector = 'button,[role="button"],[role="menuitem"],[role="tab"],a[href]';
      const interactiveSelector = actionSelector + ',input,textarea,[contenteditable="true"],select,[role="checkbox"],[role="switch"]';
      const targetElement = event => {
        if (typeof event?.composedPath === 'function') {
          try {
            const path = event.composedPath();
            if (Array.isArray(path)) {
              for (const item of path) {
                if (item && (item.nodeType === 1 || item.nodeType == null) && typeof item.closest === 'function') return item;
              }
            }
          } catch (_) {}
        }
        const node = event?.target;
        return node && typeof node.closest === 'function' ? node : node?.parentElement;
      };
      const composerPromptSelector = '#prompt-textarea,textarea[name="prompt"],[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea';
      const composerEditorForControl = control => {
        // Resolve the local editor once; never search the entire document
        // or interfere with another textbox, modal, or inline message editor.
        for (let parent=control.parentElement, i=0; parent && i<6; i++, parent=parent.parentElement) {
          if (parent.matches('main,body,html,[role="main"]')) break;
          const editor=parent.querySelector(composerPromptSelector);
          if (editor) return editor;
        }
        return null;
      };
      let guardedEditor = null, suppressFocusUntil = 0, pointerDecision = null;
      const clearFocusGuard = () => { guardedEditor=null; suppressFocusUntil=0; pointerDecision=null; };
      const focusGesture = event => {
        if (!event.isTrusted) return;
        const node = targetElement(event);
        if (!node) return;
        if (node.closest(focusInputSelector)) {
          clearFocusGuard();
          return;
        }
        const control=node.closest(actionSelector);
        if (!control) { clearFocusGuard(); return; }
        const now=performance.now();
        let editor;
        if (event.type==='mousedown' && pointerDecision?.control===control &&
            now-pointerDecision.at<600) {
          editor=pointerDecision.editor;
          pointerDecision=null;
        } else {
          editor=composerEditorForControl(control);
          pointerDecision=event.type==='mousedown'?null:{control,editor,at:now};
        }
        if (!editor || document.activeElement===editor || editor.contains(document.activeElement)) {
          guardedEditor=null; suppressFocusUntil=0;
          return;
        }
        guardedEditor=editor;
        suppressFocusUntil=now+1000;
        if (event.type==='mousedown' && event.cancelable) event.preventDefault();
      };
      addEventListener('pointerdown', focusGesture, {capture:true, passive:true});
      if (!('PointerEvent' in window)) addEventListener('touchstart', focusGesture, {capture:true, passive:true});
      addEventListener('mousedown', focusGesture, {capture:true, passive:false});
      // WebKit itself keeps deliberate typing/selection and IME composition.
      // The guard applies only to the specific editor of a recent control tap.
      const blocksFocus = node => node===guardedEditor && performance.now()<suppressFocusUntil;
      try {
        const nativeFocus = HTMLElement.prototype.focus;
        HTMLElement.prototype.focus = function(...args) {
          if (blocksFocus(this)) return;
          return nativeFocus.apply(this,args);
        };
      } catch (_) {}
      addEventListener('focusin', event => {
        if (blocksFocus(targetElement(event))) event.target.blur();
      }, {capture:true});
      addEventListener('click', event => {
        if (!event.isTrusted) return;
        const node = targetElement(event);
        if (node?.closest(interactiveSelector)) postNative({type:'haptic'});
      }, {capture:true, passive:true});

      // Some web UI buttons open a download via window.open after a click instead of
      // creating a conventional link. Forward explicit HTTP(S) file URLs only.
      const isDirectFile = url => {
        if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password) return false;
        const host = url.hostname.toLowerCase(), path = url.pathname.toLowerCase();
        if (host === 'github.com') return path.includes('/releases/download/') || path.includes('/releases/latest/download/');
        if (['release-assets.githubusercontent.com','objects.githubusercontent.com','codeload.github.com'].includes(host)) return true;
        if (host === 'chatgpt.com' && ((path.startsWith('/backend-api/files/') && path.endsWith('/download')) || path === '/backend-api/estuary/content')) return true;
        if (/\.(ipa|apk|zip|rar|7z|tar|gz|xz|dmg|exe|msi|pdf|docx|xlsx|pptx|csv|epub|mobileconfig|deb|pkg)$/i.test(path)) return true;
        try {
          if (url.searchParams && typeof url.searchParams[Symbol.iterator] === 'function') {
            for (const [key, value] of url.searchParams) {
              const k = String(key).toLowerCase();
              if ((k === 'rscd' || k === 'response-content-disposition') &&
                  String(value).trim().toLowerCase().startsWith('attachment')) {
                return true;
              }
            }
          }
        } catch (_) {}
        return false;
      };
      const isOAuthProvider = url => {
        if (url.protocol !== 'https:' || url.username || url.password) return false;
        const host = url.hostname.toLowerCase(), path = url.pathname.toLowerCase();
        const currentPath = (location.pathname || '').toLowerCase();
        const onAuthPage = currentPath.startsWith('/auth') || currentPath.startsWith('/login');
        if (host === 'appleid.apple.com') return path.startsWith('/auth') || onAuthPage;
        if (host === 'login.microsoftonline.com' || host === 'login.live.com' || host.endsWith('.microsoftonline.com'))
          return path.includes('oauth') || path.includes('authorize') || path.includes('login') || onAuthPage;
        if (host === 'accounts.google.com')
          return path.startsWith('/o/oauth2') || path.startsWith('/signin/oauth') || path.startsWith('/v3/signin') || path.startsWith('/accountchooser') || onAuthPage;
        return false;
      };
      const isInternalChatGPT = url => {
        if (url.protocol !== 'https:' || url.username || url.password) return false;
        const host = url.hostname.toLowerCase();
        return host === 'chatgpt.com' || host.endsWith('.chatgpt.com') ||
               host === 'openai.com' || host.endsWith('.openai.com');
      };
      const isExternalWeb = url => {
        if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password) return false;
        if (isOAuthProvider(url)) return false;
        return !isInternalChatGPT(url);
      };
      const isExternalAppScheme = url => {
        if (!['mailto:', 'tel:', 'sms:', 'facetime:', 'facetime-audio:'].includes(url.protocol)) return false;
        if (url.username || url.password) return false;
        if ((url.pathname || '').trim().length > 0 || (url.search || '').length > 1) return true;
        return (url.protocol === 'facetime:' || url.protocol === 'facetime-audio:') && (url.host || '').trim().length > 0;
      };
      const routeURL = url => {
        if (url.username || url.password) return false;
        if (isDirectFile(url)) return postNative({type:'download', url:url.href});
        if (isExternalWeb(url) || isExternalAppScheme(url)) return postNative({type:'openURL', url:url.href});
        return false;
      };
      let lastFileGesture = -Infinity;
      const hasUserGesture = () =>
        !!(navigator.userActivation?.isActive || performance.now() - lastFileGesture < 1500);
      const markFileGesture = event => {
        if (!event?.isTrusted) return;
        if (event.type === 'keydown' && event.key !== 'Enter' && event.key !== ' ' && event.key !== 'Spacebar') return;
        lastFileGesture = performance.now();
      };
      addEventListener('pointerup', markFileGesture, {capture:true, passive:true});
      addEventListener('touchend', markFileGesture, {capture:true, passive:true});
      addEventListener('keydown', markFileGesture, {capture:true, passive:true});
      const isPlaceholderHref = raw => {
        const s = String(raw || '').trim().toLowerCase();
        return !s || s === '#' || s.startsWith('javascript:');
      };
      const readDataHref = el =>
        el.getAttribute?.('data-href') || el.getAttribute?.('data-url') ||
        el.getAttribute?.('data-link') || el.getAttribute?.('data-external-url') || '';
      const readHref = el => {
        if (!el) return '';
        let rawAttr = null;
        try {
          if (typeof el.getAttribute === 'function') {
            rawAttr = el.getAttribute('href');
            if (rawAttr == null || !String(rawAttr).trim()) {
              const xHref = el.getAttribute('xlink:href');
              if (xHref != null && String(xHref).trim()) rawAttr = xHref;
            }
          }
          if ((rawAttr == null || !String(rawAttr).trim()) && typeof el.getAttributeNS === 'function') {
            const nsHref = el.getAttributeNS('http://www.w3.org/1999/xlink', 'href');
            if (nsHref != null && String(nsHref).trim()) rawAttr = nsHref;
          }
        } catch (_) {}
        if (rawAttr != null && isPlaceholderHref(rawAttr)) {
          return String(readDataHref(el)).trim();
        }
        let val = '';
        if (typeof el.href === 'string') val = el.href;
        else if (el.href && typeof el.href.baseVal === 'string') val = el.href.baseVal || rawAttr || '';
        else if (rawAttr != null) val = rawAttr;
        if (isPlaceholderHref(val)) {
          return String(readDataHref(el)).trim();
        }
        return String(val).trim();
      };
      const anchorSelector = 'a[href],a[*|href],a[xlink\\:href]';
      const linkControlSelector = '[role="link"],button[data-href],button[data-url],button[data-link],button[data-external-url],[role="button"][data-href],[role="button"][data-url],[role="button"][data-link],[role="button"][data-external-url]';
      const excludedLinkContainers = 'form,[data-testid="composer"],header,nav,[contenteditable="true"]';
      const resolveUniqueWrappedAnchor = container => {
        if (typeof container?.querySelectorAll !== 'function') return '';
        const inner = container.querySelectorAll(anchorSelector);
        let uniqueHref = null;
        for (const a of inner) {
          if (a.hasAttribute?.('download')) return '';
          const raw = readHref(a);
          if (!raw) continue;
          let href = '';
          try { href = new URL(raw, location.href).href; } catch (_) { return ''; }
          if (uniqueHref === null) uniqueHref = href;
          else if (uniqueHref !== href) return '';
        }
        return uniqueHref || '';
      };
      const resolveLinkTarget = node => {
        if (!node || typeof node.closest !== 'function') return '';
        const anchor = node.closest(anchorSelector);
        if (anchor) {
          if (anchor.hasAttribute?.('download')) return '';
          const href = readHref(anchor);
          if (href) return href;
        }
        const linkControl = node.closest(linkControlSelector);
        if (linkControl && !linkControl.disabled && linkControl.getAttribute?.('aria-disabled') !== 'true') {
          if (linkControl.hasAttribute?.('download')) return '';
          const directHref = readHref(linkControl);
          if (directHref) return directHref;
          if (!linkControl.closest?.(excludedLinkContainers)) {
            const wrappedHref = resolveUniqueWrappedAnchor(linkControl);
            if (wrappedHref) return wrappedHref;
          }
        }
        const btn = node.closest('button,[role="button"]');
        if (btn && !btn.disabled && btn.getAttribute?.('aria-disabled') !== 'true' &&
            !btn.closest?.(excludedLinkContainers)) {
          const wrappedHref = resolveUniqueWrappedAnchor(btn);
          if (wrappedHref) return wrappedHref;
        }
        return '';
      };
      const resolveEventLinkTarget = (event, primaryNode) => {
        const direct = resolveLinkTarget(primaryNode);
        if (direct) return direct;
        if (primaryNode?.closest?.(anchorSelector)?.hasAttribute?.('download')) return '';
        if (typeof event?.composedPath === 'function') {
          try {
            for (const item of event.composedPath()) {
              if (!item || item === primaryNode || (item.nodeType !== 1 && item.nodeType != null) || typeof item.closest !== 'function') continue;
              if (item.matches?.(anchorSelector + ',[role="link"],button,[role="button"]')) {
                if (item.hasAttribute?.('download')) return '';
                const found = resolveLinkTarget(item);
                if (found) return found;
              }
            }
          } catch (_) {}
        }
        return '';
      };
      let imageSequence = 0;
      let imagePending = false;
      let activeImagePreview = null;
      const maxImageBytes = 16 * 1024 * 1024;
      const composerRouteKey = () => location.pathname+'|'+
        (new URLSearchParams(location.search || '').get('temporary-chat') || '');
      const abortStaleImagePreview = () => {
        if (!activeImagePreview) return false;
        if (composerRouteKey() === activeImagePreview.route) return false;
        const stale = activeImagePreview;
        activeImagePreview = null;
        imagePending = false;
        stale.abortedForRoute = true;
        try { stale.controller?.abort(); } catch (_) {}
        return true;
      };
      addEventListener('popstate', abortStaleImagePreview, {passive:true});
      try {
        if (typeof history === 'object' && history) {
          for (const method of ['pushState', 'replaceState']) {
            if (typeof history[method] === 'function') {
              const original = history[method];
              history[method] = function(...args) {
                const result = original.apply(this, args);
                abortStaleImagePreview();
                return result;
              };
            }
          }
        }
      } catch (_) {}
      const readImage = blob => new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => {
          const value = String(reader.result || '');
          const comma = value.indexOf(',');
          if (comma < 0) reject(new Error('Invalid image data'));
          else resolve(value.slice(comma + 1));
        };
        reader.onerror = () => reject(new Error('Image read failed'));
        reader.readAsDataURL(blob);
      });
      const imageCandidate = node => {
        let image = node?.closest('img');
        if (!image) {
          const button = node?.closest('button,[role="button"]');
          const images = button?.querySelectorAll?.('img');
          if (images?.length === 1) image = images[0];
        }
        if (!image || !image.complete || image.naturalWidth < 96 || image.naturalHeight < 96) return null;
        if (!image.closest('[data-message-author-role],[data-testid^="conversation-turn-"],main,[role="main"]')) return null;
        if (image.closest('header,nav,aside,form,[role="dialog"],[contenteditable="true"],' + anchorSelector)) return null;
        const rect = image.getBoundingClientRect();
        if (rect.width < 72 || rect.height < 72) return null;
        try {
          const url = new URL(image.currentSrc || image.src, location.href);
          if (!['https:', 'blob:', 'data:'].includes(url.protocol) || url.username || url.password) return null;
          return {image,url};
        } catch (_) { return null; }
      };
      const previewImage = async ({image,url}, id) => {
        let timer;
        const route = composerRouteKey();
        const controller = url.protocol === 'data:' ? null : new AbortController();
        const previewState = { controller, route, abortedForRoute: false };
        activeImagePreview = previewState;
        try {
          let base64;
          if (url.protocol === 'data:') {
            const raw = url.href;
            const comma = raw.indexOf(',');
            if (comma < 0 || !raw.slice(0, comma).toLowerCase().startsWith('data:image/') ||
                !raw.slice(0, comma).toLowerCase().includes(';base64')) {
              throw new Error('Unsupported data image');
            }
            base64 = raw.slice(comma + 1);
            if (!base64 || base64.length > 22369624) throw new Error('Image too large');
          } else {
            timer = setTimeout(() => controller.abort(), 12000);
            const response = await fetch(url.href, {credentials:'same-origin', referrerPolicy:'no-referrer', signal:controller.signal});
            if (!response.ok || Number(response.headers.get('content-length') || 0) > maxImageBytes) throw new Error('Image unavailable');
            const headerType = (response.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
            if (headerType && !headerType.startsWith('image/')) throw new Error('Unsupported image');
            let blob;
            if (response.body?.getReader) {
              const reader = response.body.getReader();
              const parts = [];
              let size = 0;
              try {
                for (;;) {
                  const {done,value} = await reader.read();
                  if (done) break;
                  size += value.byteLength;
                  if (size > maxImageBytes) {
                    await reader.cancel();
                    throw new Error('Image too large');
                  }
                  parts.push(value);
                }
              } finally { reader.releaseLock(); }
              blob = new Blob(parts,{type:response.headers.get('content-type') || ''});
            } else {
              blob = await response.blob();
            }
            const blobType = (blob.type || '').split(';')[0].trim().toLowerCase();
            if (!blobType.startsWith('image/') || !blob.size || blob.size > maxImageBytes) throw new Error('Unsupported image');
            base64 = await readImage(blob);
          }
          if (previewState.abortedForRoute || composerRouteKey() !== route || !image.isConnected) throw new Error('Page changed');
          if (!postNative({type:'imagePreview',id,base64})) throw new Error('Preview unavailable');
        } catch (_) {
          postNative({type:'imageFailed',id});
          // Restore the website's own preview when native loading is unavailable.
          if (!previewState.abortedForRoute && image.isConnected && composerRouteKey() === route) image.click();
        } finally {
          clearTimeout(timer);
          if (activeImagePreview === previewState) {
            activeImagePreview = null;
            imagePending = false;
          }
        }
      };
      addEventListener('click', e => {
        if (!e.isTrusted) return;
        lastFileGesture = performance.now();
        const node = targetElement(e);
        if (!node || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey || (e.button != null && e.button !== 0)) return;
        const rawHref = resolveEventLinkTarget(e, node);
        if (rawHref) {
          try {
            if (routeURL(new URL(rawHref, location.href))) {
              e.preventDefault();
              e.stopImmediatePropagation();
              return;
            }
          } catch (_) {}
        }
        const candidate = imageCandidate(node);
        if (candidate) {
          abortStaleImagePreview();
          if (imagePending) {
            e.preventDefault();
            e.stopImmediatePropagation();
            return;
          }
          const id = 'image-' + (++imageSequence) + '-' + Math.floor(performance.now());
          if (postNative({type:'imageLoading',id})) {
            imagePending = true;
            e.preventDefault();
            e.stopImmediatePropagation();
            void previewImage(candidate,id);
          }
        }
      }, {capture:true, passive:false});
      const isHiddenAnchor = el => {
        if (!el) return false;
        if (el.closest?.('[hidden],[inert],[aria-hidden="true"]')) return true;
        if (el.style?.display === 'none' || el.style?.visibility === 'hidden') return true;
        if (typeof getComputedStyle === 'function') {
          const st = getComputedStyle(el);
          if (st?.display === 'none' || st?.visibility === 'hidden') return true;
        }
        return typeof el.getClientRects === 'function' && el.getClientRects().length === 0;
      };
      try {
        if (typeof HTMLAnchorElement === 'function' && typeof HTMLAnchorElement.prototype?.click === 'function') {
          const nativeAnchorClick = HTMLAnchorElement.prototype.click;
          HTMLAnchorElement.prototype.click = function(...args) {
            try {
              if (hasUserGesture()) {
                const targetAttr = String(this.target || this.getAttribute?.('target') || '').trim().toLowerCase();
                const opensNewWindow = !!targetAttr && !['_self', '_parent', '_top'].includes(targetAttr);
                if (!this.isConnected || opensNewWindow || !navigator.userActivation?.isActive ||
                    isHiddenAnchor(this) || this.hasAttribute?.('download')) {
                  const raw = readHref(this);
                  if (raw) {
                    const url = new URL(raw, location.href);
                    if (this.hasAttribute?.('download')) {
                      if (['https:', 'http:'].includes(url.protocol) && !url.username && !url.password) {
                        if (postNative({type:'download', url:url.href, explicit:true})) return;
                      }
                    } else if (routeURL(url)) {
                      return;
                    }
                  }
                }
              }
            } catch (_) {}
            return nativeAnchorClick.apply(this, args);
          };
        }
      } catch (_) {}
      const createDeferredPopup = () => {
        const createdAt = performance.now();
        let closed = false;
        let currentHref = 'about:blank';
        const navigate = value => {
          if (closed || performance.now() - createdAt >= 5000) return;
          if (value == null) return;
          const raw = String(value).trim();
          if (!raw || raw.toLowerCase() === 'about:blank') return;
          try {
            const resolved = new URL(raw, location.href);
            if (resolved.username || resolved.password) return;
            if (routeURL(resolved)) {
              currentHref = resolved.href;
              return;
            }
            if (isInternalChatGPT(resolved) || isOAuthProvider(resolved)) {
              currentHref = resolved.href;
              if (typeof location.assign === 'function') location.assign(resolved.href);
              else location.href = resolved.href;
            }
          } catch (_) {}
        };
        const loc = {
          get href() { return currentHref; },
          set href(v) { navigate(v); },
          assign(v) { navigate(v); },
          replace(v) { navigate(v); },
          toString() { return currentHref; }
        };
        return {
          opener: null,
          get closed() { return closed; },
          set closed(_) {},
          focus() {},
          blur() {},
          close() { closed = true; },
          get location() { return loc; },
          set location(v) { navigate(v); }
        };
      };
      try {
        const originalOpen = window.open;
        window.open = function(url, ...args) {
          try {
            if (hasUserGesture()) {
              const isBlank = url == null || !String(url).trim() || String(url).trim().toLowerCase() === 'about:blank';
              if (isBlank) return createDeferredPopup();
              if ((typeof url === 'string' || url instanceof URL) && routeURL(new URL(url, location.href))) return null;
            }
          } catch (_) {}
          return originalOpen.apply(this, [url, ...args]);
        };
      } catch (_) {}

      const writeNativeClipboard = (text, html = '') => {
        const payload = {type:'copy', text:String(text)};
        if (typeof html === 'string' && html.length > 0 && html.length <= 1000000) payload.html = html;
        if (!postNative(payload)) {
          return Promise.reject(new Error('Native clipboard is unavailable.'));
        }
        return Promise.resolve();
      };
      const htmlToPlainText = html => {
        try {
          if (typeof DOMParser === 'function') {
            const doc = new DOMParser().parseFromString(html, 'text/html');
            return String(doc?.body?.textContent || '').trim();
          }
        } catch (_) {}
        return '';
      };
      const writeNativeClipboardItems = async items => {
        const item = Array.from(items || [])[0];
        if (!item) throw new TypeError('No clipboard item.');
        const types = Array.from(item.types || []);
        const imageType = types.find(type=>type.startsWith('image/'));
        if (imageType) {
          // Preserve the image even when ClipboardItem also contains text/URL.
          if (!(navigator.userActivation?.isActive || performance.now()-lastFileGesture<1500)) {
            throw new Error('Image copy requires a user action.');
          }
          const blob = await item.getType(imageType);
          if (!blob.size || blob.size>maxImageBytes) throw new Error('Image is too large.');
          const base64 = await readImage(blob);
          if (!postNative({type:'copyImage',base64})) throw new Error('Native clipboard is unavailable.');
          return;
        }
        const hasPlain = types.includes('text/plain');
        const hasHTML = types.includes('text/html');
        if (!hasPlain && !hasHTML) throw new TypeError('Unsupported clipboard type.');
        const html = hasHTML ? await (await item.getType('text/html')).text() : '';
        const text = hasPlain ? await (await item.getType('text/plain')).text() : htmlToPlainText(html);
        if (!text) throw new TypeError('Empty clipboard text.');
        return writeNativeClipboard(text, html);
      };

      try {
        const originalClipboard = navigator.clipboard;
        const clipboardBridge = new Proxy(originalClipboard || {}, {
          get(target, property) {
            if (property === 'writeText') return text => writeNativeClipboard(text);
            if (property === 'write') return writeNativeClipboardItems;
            const value = Reflect.get(target, property, target);
            return typeof value === 'function' ? value.bind(target) : value;
          }
        });
        Object.defineProperty(navigator, 'clipboard', {
          configurable: true,
          get: () => clipboardBridge
        });
      } catch (_) {
        try {
          Object.defineProperty(navigator.clipboard, 'writeText', {
            configurable: true,
            value: text => writeNativeClipboard(text)
          });
        } catch (_) {}
      }

      const canShareFiles = files => {
        if (!files) return false;
        const list = Array.from(files);
        if (!list.length || list.length > 4) return false;
        let total = 0;
        for (const file of list) {
          if (!file || typeof file.size !== 'number' || file.size <= 0) return false;
          total += file.size;
          if (total > maxImageBytes) return false;
        }
        return true;
      };
      const canShareNative = data => {
        if (!data) return false;
        const hasFiles = data.files != null;
        if (hasFiles && !canShareFiles(data.files)) return false;
        return hasFiles || !!(data.text || data.url || data.title);
      };
      const shareNative = async data => {
        const payload = {
          type: 'share',
          title: typeof data?.title === 'string' ? data.title : '',
          text: typeof data?.text === 'string' ? data.text : '',
          url: typeof data?.url === 'string' ? data.url : ''
        };
        if (data?.files != null) {
          if (!(navigator.userActivation?.isActive || performance.now()-lastFileGesture<1500)) {
            throw new Error('File sharing requires a user action.');
          }
          if (!canShareFiles(data.files)) {
            throw new TypeError('Unsupported share files.');
          }
          const serialized = [];
          for (const file of Array.from(data.files)) {
            const base64 = await readImage(file);
            serialized.push({
              name: typeof file.name === 'string' && file.name ? file.name : 'Shared',
              mime: typeof file.type === 'string' && file.type ? file.type : 'application/octet-stream',
              base64
            });
          }
          payload.files = serialized;
        }
        if (!payload.text && !payload.url && !payload.files && payload.title) payload.text = payload.title;
        if (!payload.text && !payload.url && !payload.files) {
          throw new TypeError('Share data must contain text, a URL, or files.');
        }
        if (!postNative(payload)) throw new Error('Native sharing is unavailable.');
      };

      // Older web code may still call execCommand('copy') instead of the Clipboard API.
      try {
        const originalExecCommand = document.execCommand.bind(document);
        document.execCommand = (command, ...args) => {
          if (String(command).toLowerCase() === 'copy') {
            const active = document.activeElement;
            const selected = active && typeof active.value === 'string'
              ? active.value.slice(active.selectionStart || 0, active.selectionEnd || active.value.length)
              : String(window.getSelection?.() || '');
            if (selected && postNative({type:'copy', text:selected})) return true;
          }
          return originalExecCommand(command, ...args);
        };
      } catch (_) {}

      try {
        Object.defineProperty(navigator, 'share', {
          configurable: true, writable: true, value: shareNative
        });
        Object.defineProperty(navigator, 'canShare', {
          configurable: true,
          writable: true,
          value: canShareNative
        });
      } catch (_) {
        try { navigator.share = shareNative; } catch (_) {}
        try { navigator.canShare = canShareNative; } catch (_) {}
      }

      // Only actual conversations own a persisted transcript offset.
      // Settings, app directories, project lists and other SPA pages retain
      // their own native/WebKit scrolling and history restoration.
      const isConversationPath = path => {
        const parts=path.split('/').filter(Boolean);
        return (parts.length===2 && parts[0]==='c') ||
          (parts.length===4 && parts[0]==='g' && parts[2]==='c');
      };
      let scroller = null, touchedPath = null, scrollPath = location.pathname, pendingScrollRestore = null;
      let responseJump = null;
      const touch = () => {
        responseJump = null;
        touchedPath = location.pathname;
        if (pendingScrollRestore?.path === touchedPath) pendingScrollRestore = null;
      };
      addEventListener('pointerdown', touch, {passive:true, capture:true});
      if (!('PointerEvent' in window)) addEventListener('touchstart', touch, {passive:true, capture:true});
      addEventListener('wheel', touch, {passive:true, capture:true});

      // One passive listener, one pending timer. Avoid cancel/recreate and
      // repeated ancestor walks on every frame during a long scroll.
      let scrollSaveTimer = null, lastScrollAt = 0, lastSavedPath = '', lastSavedY = NaN;
      let lastScrollTarget = null, pageScrollTarget = null;
      let persistScroll = isConversationPath(scrollPath);
      const scrollPosition = () => !isConversationPath(location.pathname) ||
        pendingScrollRestore?.path === location.pathname ? null : (find()?.scrollTop ?? window.scrollY);
      const scrollSnapshot = () => ({
        path: location.pathname, y: scrollPosition(), sampledAt: performance.timeOrigin + performance.now()
      });
      const saveScrollWhenIdle = () => {
        const remaining = 500 - (performance.now() - lastScrollAt);
        if (remaining > 0) {
          scrollSaveTimer = setTimeout(saveScrollWhenIdle, remaining);
          return;
        }
        scrollSaveTimer = null;
        if (!isConversationPath(location.pathname) || scrollPath !== location.pathname || pendingScrollRestore?.path === scrollPath) return;
        const snapshot = scrollSnapshot();
        const y = snapshot.y;
        if (lastSavedPath === scrollPath && lastSavedY === y) return;
        lastSavedPath = scrollPath;
        lastSavedY = y;
        postNative({type:'scroll', ...snapshot});
      };
      addEventListener('scroll', e => {
        const t = e.target;
        if (scrollPath !== location.pathname) {
          scroller = null; lastScrollTarget = null; pageScrollTarget = null; scrollPath = location.pathname;
          persistScroll = isConversationPath(scrollPath);
          lastSavedPath = ''; lastSavedY = NaN;
          if (pendingScrollRestore?.path !== location.pathname) pendingScrollRestore = null;
        }
        lastScrollAt = performance.now();
        const isElement = t && (t.nodeType === 1 || (t.nodeType == null && typeof Element === 'function' && t instanceof Element));
        if (!persistScroll) {
          // Only remember the target; never measure or mutate it while panning.
          if (isElement) pageScrollTarget = t;
          return;
        }
        if (t !== lastScrollTarget) {
          lastScrollTarget = t;
          if (isElement && t.closest('main,[role=main]') &&
              !t.closest('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"],textarea,[contenteditable="true"]')) scroller = t;
        }
        if (scrollSaveTimer === null) scrollSaveTimer = setTimeout(saveScrollWhenIdle,500);
      }, {passive:true, capture:true});
      const find = () => {
        if (scrollPath === location.pathname && scroller?.isConnected &&
            !scroller.closest?.('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"]') &&
            scroller.scrollHeight > scroller.clientHeight + 1) return scroller;
        const timeline = Array.from(document.querySelectorAll('[data-app-action-timeline-scroll],[data-swipable-detail-body]')).find(n =>
          n.clientHeight > 80 && n.scrollHeight > n.clientHeight+1 &&
          !n.closest('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"]') &&
          /^(auto|scroll|overlay)$/.test(getComputedStyle(n).overflowY));
        if (timeline) { scroller=timeline; scrollPath=location.pathname; return timeline; }
        const root = document.querySelector('main,[role=main]');
        if (!root) return document.scrollingElement;
        if (root.scrollHeight > root.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(root).overflowY)) return root;
        const nodes = root.querySelectorAll('[class*="overflow-y"],[data-testid*="scroll"]');
        let best = null;
        for (const n of nodes) {
          if (n.clientHeight > 100 && n.scrollHeight > n.clientHeight + 1 &&
              !n.closest('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"],textarea,[contenteditable="true"]') &&
              /auto|scroll/.test(getComputedStyle(n).overflowY) &&
              (!best || n.clientHeight > best.clientHeight)) best = n;
        }
        return best || document.scrollingElement;
      };
      // Native clipboard payloads are delivered only after a user presses Paste.
      // Never access the actual system clipboard from page JavaScript.
      // ChatGPT is a SPA: new, existing and temporary chats can use different
      // composer layouts. Resolve the current visible editor, never cache a DOM node.
      const editorSelectors = [
        '#prompt-textarea[contenteditable="true"],#prompt-textarea textarea,textarea#prompt-textarea,#prompt-textarea [contenteditable="true"]',
        '#prompt-textarea,textarea[name="prompt"]',
        '[data-testid="composer"] [contenteditable="true"],[data-testid="composer"] textarea,form .ProseMirror[contenteditable="true"]',
        'form [contenteditable="true"][role="textbox"],form textarea',
        'main [contenteditable="true"][role="textbox"],main .ProseMirror[contenteditable="true"]'
      ];
      const visible = element => !!element && element.isConnected !== false &&
        !element.closest?.('[hidden],[inert],[aria-hidden="true"]') &&
        (!element.getClientRects || element.getClientRects().length>0) &&
        (!window.getComputedStyle || window.getComputedStyle(element).visibility==='visible');
      const isPasteEditor = candidate => visible(candidate) && !candidate.disabled && !candidate.readOnly &&
        candidate.getAttribute('aria-disabled')!=='true' &&
        (candidate.isContentEditable || candidate.tagName==='TEXTAREA');
      const getPasteEditor = () => {
        const active = document.activeElement;
        if (active) {
          for (const selector of editorSelectors) {
            const candidates = Array.from(document.querySelectorAll(selector)).filter(isPasteEditor);
            const focused = candidates.find(node=>node===active || node.contains(active));
            if (focused) return focused;
          }
        }
        for (const selector of editorSelectors) {
          const candidates = Array.from(document.querySelectorAll(selector)).filter(isPasteEditor);
          if (!candidates.length) continue;
          if (candidates.length===1) return candidates[0];
          // Never pick the hidden or inactive composer simply because it is first.
          // Multiple visible candidates without a focused editor are ambiguous.
          return null;
        }
        return null;
      };
      const waitForPasteEditor = async route => {
        for (let attempt=0; attempt<40; attempt++) {
          if (composerRouteKey()!==route) return null;
          const editor = getPasteEditor();
          if (editor) return editor;
          await new Promise(resolve=>setTimeout(resolve,60));
        }
        return null;
      };
      const focusPasteEditor = editor => {
        suppressFocusUntil = 0;
        if (editor.isContentEditable) {
          const selection = window.getSelection();
          if (!selection) return false;
          const inside = () => selection.rangeCount > 0 &&
            editor.contains(selection.getRangeAt(0).startContainer) &&
            editor.contains(selection.getRangeAt(0).endContainer);
          const retained = inside() ? selection.getRangeAt(0).cloneRange?.() : null;
          editor.focus({preventScroll:true});
          if (!inside()) {
            const range = retained || document.createRange();
            if (!retained) { range.selectNodeContents(editor); range.collapse(false); }
            selection.removeAllRanges();
            selection.addRange(range);
          }
        } else {
          const start = editor.selectionStart ?? editor.value.length;
          const end = editor.selectionEnd ?? start;
          editor.focus({preventScroll:true});
          editor.setSelectionRange(start,end);
        }
        return true;
      };
      const dispatchPaste = (editor, transfer) => {
        const event = new ClipboardEvent('paste', {bubbles:true,cancelable:true,composed:true,clipboardData:transfer});
        if (!event.clipboardData) return false;
        return !editor.dispatchEvent(event);
      };
      const pasteText = text => {
        if (location.protocol && location.protocol !== 'https:') return false;
        if (typeof text !== 'string' || !text.length || text.length > 1000000) return false;
        const editor = getPasteEditor();
        if (!editor) return false;
        try {
          if (!focusPasteEditor(editor)) return false;
          // Rich editors such as ProseMirror can consume the paste event directly.
          try {
            const transfer = new DataTransfer();
            transfer.setData('text/plain',text);
            if (dispatchPaste(editor,transfer)) return true;
          } catch (_) {}
          if (document.execCommand('insertText',false,text)) return true;
          // On iOS a native button -> JS call need not have editing activation.
          // Fall back to a literal insertion + input event, never HTML or submission.
          const before = new InputEvent('beforeinput',{bubbles:true,cancelable:true,inputType:'insertText',data:text});
          if (!editor.dispatchEvent(before)) return true;
          if (editor.tagName === 'TEXTAREA') {
            editor.setRangeText(text,editor.selectionStart,editor.selectionEnd,'end');
          } else {
            const selection = window.getSelection();
            if (!selection?.rangeCount) return false;
            const range = selection.getRangeAt(0);
            if (!editor.contains(range.startContainer) || !editor.contains(range.endContainer)) return false;
            const node = document.createTextNode(text);
            range.deleteContents();
            range.insertNode(node);
            range.setStartAfter(node);
            range.collapse(true);
            selection.removeAllRanges();
            selection.addRange(range);
          }
          editor.dispatchEvent(new InputEvent('input',{bubbles:true,inputType:'insertText',data:text}));
          return true;
        } catch (_) { return false; }
      };
      // Remember portal ownership only for the same connected composer and
      // route, not its transient editable child. Weak keys avoid retaining old DOM.
      const portalOwners = new WeakMap();
      const pasteFiles = async (files, route) => {
        if (!Array.isArray(files) || !files.length || files.length>12) return false;
        try {
          const transfer = new DataTransfer();
          let size = 0;
          for (const item of files) {
            if (typeof item.base64!=='string' || typeof item.name!=='string' || typeof item.mime!=='string') return false;
            // Bound encoded input before decoding. Prefer WebKit's native C++
            // Uint8Array.fromBase64 when available; fall back to chunked typed arrays.
            if(item.base64.length>Math.ceil((16*1024*1024-size)/3)*4) return false;
            let bytes;
            if (typeof Uint8Array.fromBase64 === 'function') {
              bytes = Uint8Array.fromBase64(item.base64);
              size += bytes.byteLength;
              if (size>16*1024*1024) return false;
              if (bytes.byteLength>512*1024) {
                await new Promise(resolve=>setTimeout(resolve,0));
                if(composerRouteKey()!==route) return false;
              }
            } else {
              const raw = atob(item.base64);
              size += raw.length;
              if (size>16*1024*1024) return false;
              bytes = new Uint8Array(raw.length);
              const chunk = 512*1024;
              for(let offset=0;offset<raw.length;offset+=chunk) {
                const end=Math.min(offset+chunk,raw.length);
                for(let i=offset;i<end;i++) bytes[i]=raw.charCodeAt(i);
                // Yield between large chunks so scrolling and web input stay
                // responsive, and never attach after the user switches chats.
                if(end<raw.length) {
                  await new Promise(resolve=>setTimeout(resolve,0));
                  if(composerRouteKey()!==route) return false;
                }
              }
            }
            transfer.items.add(new File([bytes],item.name,{type:item.mime}));
          }
          if (transfer.files.length!==files.length) return false;
          const allImages = files.every(file=>file.mime.startsWith('image/'));
          const compatible = input => {
            if (!input || !input.isConnected || input.disabled || input.hasAttribute('capture') ||
                input.closest('[inert],[aria-hidden="true"]') ||
                input.parentElement?.closest('[hidden]') ||
                (files.length>1 && !input.multiple)) return false;
            const accepted = (input.accept || '').toLowerCase().split(',').map(x=>x.trim()).filter(Boolean);
            return !accepted.length || files.every(file=>accepted.some(a=>a==='*/*' ||
              (a.startsWith('.') ? file.name.toLowerCase().endsWith(a) :
              a.endsWith('/*') ? file.mime.toLowerCase().startsWith(a.slice(0,-1)) : file.mime.toLowerCase()===a)));
          };
          const ancestors = editor => {
            const scopes=[];
            for(let parent=editor.parentElement;parent && scopes.length<10;parent=parent.parentElement) {
              if(parent.matches('main,body,html,[role="main"]')) break;
              scopes.push(parent);
            }
            return scopes;
          };
          const rankInput = candidates => {
            const known = allImages ? ['upload-photos','upload-files'] : ['upload-files'];
            for (const id of known) {
              const matches=candidates.filter(input=>input.id===id);
              if(matches.length===1) return matches[0];
              if(matches.length>1) return null;
            }
            const general=candidates.filter(input=>!input.accept.trim());
            const photo=candidates.filter(input=>input.accept.trim().toLowerCase()==='image/*');
            if(allImages && photo.length===1) return photo[0];
            if(general.length===1) return general[0];
            return candidates.length===1 ? candidates[0] : null;
          };
          const uploadInputs = root => Array.from(root.querySelectorAll('input[type="file"]')).filter(compatible);
          const findUploadInput = (editor, beforeMenu) => {
            for(const scope of ancestors(editor)) {
              const candidates=uploadInputs(scope);
              if(candidates.length) return rankInput(candidates);
            }
            // Inputs can be rendered in a portal outside the composer.
            // Only known upload controls, or controls mounted by our menu action.
            const global=uploadInputs(document);
            const known=global.filter(input=>input.id==='upload-photos' || input.id==='upload-files');
            if(known.length) return rankInput(known);
            const owner = editor.closest('form,[data-testid="composer"]') || editor.parentElement;
            const owned = global.filter(input=>{
              const match=portalOwners.get(input);
              return match && match.route===route && match.owner===owner;
            });
            if(owned.length) return rankInput(owned);
            if(beforeMenu) {
              const mounted=rankInput(global.filter(input=>!beforeMenu.has(input)));
              if(mounted && owner) portalOwners.set(mounted,{route,owner});
              return mounted;
            }
            return null;
          };
          const findAttachmentMenu = editor => {
            const exact='#composer-plus-btn,button[data-testid="composer-plus-btn"],button[data-testid="composer-attachment-button"],button[data-testid="attach-file-button"]';
            for(const scope of ancestors(editor)) {
              const buttons=Array.from(scope.querySelectorAll(exact)).filter(button=>visible(button)&&!button.disabled);
              if(buttons.length===1) return buttons[0];
              if(buttons.length>1) return null;
            }
            const global=Array.from(document.querySelectorAll(exact)).filter(button=>visible(button)&&!button.disabled);
            return global.length===1 ? global[0] : null;
          };
          let editor=await waitForPasteEditor(route);
          if(!editor) return false;
          let chosen=findUploadInput(editor,null);
          let beforeMenu=null, openedMenu=false;
          // Home/new-chat layouts often mount the upload controls only after
          // opening +, and React may replace the composer during that operation.
          if(!chosen) {
            const menu=findAttachmentMenu(editor);
            if(menu && menu.getAttribute('aria-expanded')!=='true' && menu.getAttribute('data-state')!=='open') {
              beforeMenu=new Set(document.querySelectorAll('input[type="file"]'));
              menu.click();
              openedMenu=true;
            }
            // Also wait if an already-open menu is still mounting its controls.
            const attempts=menu ? 30 : 6;
            for(let attempt=0;attempt<attempts && !chosen;attempt++) {
              await new Promise(resolve=>setTimeout(resolve,60));
              if(composerRouteKey()!==route) return false;
              editor=getPasteEditor();
              if(editor) chosen=findUploadInput(editor,beforeMenu);
            }
          }
          if(composerRouteKey()!==route) return false;
          editor=getPasteEditor();
          if(!editor) return false;
          chosen=findUploadInput(editor,beforeMenu);
          const closeOpenedMenu = () => {
            if(!openedMenu) return;
            const currentEditor=getPasteEditor() || editor;
            const menu=currentEditor ? findAttachmentMenu(currentEditor) : null;
            if(menu && (menu.getAttribute('aria-expanded')==='true' || menu.getAttribute('data-state')==='open')) menu.click();
          };
          if(chosen && compatible(chosen)) {
            chosen.files=transfer.files;
            if(chosen.files.length!==files.length) { closeOpenedMenu(); return false; }
            chosen.dispatchEvent(new Event('input',{bubbles:true}));
            chosen.dispatchEvent(new Event('change',{bubbles:true}));
            if(openedMenu) {
              const deferClose=typeof requestAnimationFrame==='function' ? requestAnimationFrame : fn=>setTimeout(fn,0);
              deferClose(closeOpenedMenu);
            }
            return true;
          }
          // Do not retry by a second dispatch once a handler has claimed data:
          // that would risk duplicate attachments. Close only a menu we opened.
          if(openedMenu) {
            closeOpenedMenu();
            editor=getPasteEditor();
          }
          if(composerRouteKey()!==route || !editor) return false;
          if(focusPasteEditor(editor) && dispatchPaste(editor,transfer)) return 'forwarded';
          // Some layouts only handle drag/drop. No duplicate when paste was claimed.
          const drop=new DragEvent('drop',{bubbles:true,cancelable:true,composed:true,dataTransfer:transfer});
          if(drop.dataTransfer && !editor.dispatchEvent(drop)) return 'forwarded';
          return false;
        } catch (_) { return false; }
      };
      const pasteClipboard = async (text, files) => {
        if (location.protocol && location.protocol !== 'https:') return 'page-changed';
        const route=composerRouteKey();
        const hasText=typeof text==='string' && text.length>0;
        const hasFiles=Array.isArray(files) && files.length>0;
        if(!hasText && !hasFiles) return 'empty';
        if(!await waitForPasteEditor(route)) return composerRouteKey()===route ? 'no-editor' : 'page-changed';
        const textOK=!hasText || pasteText(text);
        const fileOK=!hasFiles || await pasteFiles(files,route);
        if(composerRouteKey()!==route) return 'page-changed';
        if(fileOK==='forwarded') return textOK ? 'files-forwarded' : 'partial';
        if(textOK && fileOK) return 'ok';
        if((hasText && textOK) || (hasFiles && fileOK)) return 'partial';
        return hasFiles ? 'files-rejected' : 'no-editor';
      };
      // ChatGPT has both conventional and reversed timeline containers.
      // In column-reverse, scrollTop is zero at the bottom and negative above.
      const responseScrollBounds = el => {
        const extent = Math.max(0, el.scrollHeight-el.clientHeight);
        const reversed = getComputedStyle(el).flexDirection === 'column-reverse';
        return {min:reversed ? -extent : 0,max:reversed ? 0 : extent};
      };
      // On demand only. Shared transcript discovery for user-sent messages and assistant replies.
      const userMessageSelector = '[data-message-author-role="user"],[data-turn="user"],[data-message-role="user"],[data-message-author="user"],[data-content-search-unit-key$=":user"],[data-chatgpt-search-unit-key$=":user"],[data-conversation-role="user"],[data-user-message-bubble]';
      const assistantSelector = '[data-message-author-role="assistant"],[data-turn="assistant"],[data-message-role="assistant"],[data-message-author="assistant"],[data-content-search-unit-key$=":assistant"],[data-chatgpt-search-unit-key$=":assistant"],[data-conversation-role="assistant"],[data-assistant-markdown],[data-markdown-text-style="assistant-message"]';
      const wrapperSelector = '[data-testid="conversation-turn"],[data-testid^="conversation-turn-"],[data-turn-id]';
      const sentBodySelector = '[data-user-message-bubble],[data-markdown-text-style="user-message"],[data-message-content],.whitespace-pre-wrap';
      const assistantBodySelector = '[data-assistant-markdown],[data-markdown-text-style="assistant-message"],.markdown,[data-message-content]';
      const messageChromeAttrs = '[hidden],[inert],[aria-hidden="true"],.sr-only,.visually-hidden,[data-message-attribution],h1[data-conversation-role],h2[data-conversation-role],h3[data-conversation-role],h4[data-conversation-role],h5[data-conversation-role],h6[data-conversation-role],[role="button"],[role="status"],[role="toolbar"],[data-testid*="duration"],[data-testid*="status"],[data-testid*="action"],[data-testid*="processing"]';
      const messageChrome = messageChromeAttrs + ',button,script,style,svg';
      const chromeSkipTags = new Set(['SCRIPT', 'STYLE', 'SVG', 'BUTTON']);
      const attachmentMediaTags = new Set(['IMG', 'VIDEO', 'AUDIO']);
      const attachmentAttrSelector = '[data-attachment-id],[data-file-id],[data-testid*="attachment"],[data-testid*="file-preview"]';
      const blockTags = new Set(['DIV','P','LI','PRE','BLOCKQUOTE','H1','H2','H3','H4','H5','H6','TR','SECTION','ARTICLE','HR','UL','OL']);
      const inlineSpaceTags = new Set(['DIV','P','LI','BR','PRE','BLOCKQUOTE','TD','TH']);
      const isVisibleMessage = node => node.isConnected !== false &&
        !node.closest('[hidden],[inert],[aria-hidden="true"]') &&
        node.getClientRects().length > 0 && getComputedStyle(node).visibility !== 'hidden';
      const messageScrollParent = (node, root) => {
        let hiddenFallback = null;
        for (let parent=node.parentElement; parent && parent!==root; parent=parent.parentElement) {
          if (parent === document.body || parent.clientHeight <= 80 || parent.scrollHeight <= parent.clientHeight+1) continue;
          const overflow = getComputedStyle(parent).overflowY;
          if (/^(auto|scroll|overlay)$/.test(overflow)) return parent;
          if (!hiddenFallback && overflow === 'hidden') hiddenFallback = parent;
        }
        return hiddenFallback || root;
      };
      const transcriptGroupScore = ([el,items]) => {
        // Transcript wins over a sidebar/small panel, including when
        // content is mounted outside the first main in the document.
        const primary = items.some(item=>item.node.closest('main,[role="main"]'));
        const timeline = el.getAttribute?.('data-app-action-timeline-scroll') != null ||
          el.getAttribute?.('data-swipable-detail-body') != null;
        return (timeline ? 2000000 : 0) + (primary ? 1000000 : 0) + items.length*1000 + Math.min(el.clientHeight,999);
      };
      const resolveTranscriptGroup = anchors => {
        if (!anchors.length) return {error:'not-found'};
        const root = document.scrollingElement;
        // Group by actual scroll ancestor. A secondary pane/hidden duplicate
        // must not force the entire conversation onto document.scrollingElement.
        const groups = new Map();
        for (const item of anchors) {
          const el=messageScrollParent(item.node,root);
          if (!el) continue;
          if (!groups.has(el)) groups.set(el,[]);
          groups.get(el).push(item);
        }
        if (!groups.size) return {error:'not-found'};
        const [el,items] = Array.from(groups).sort((a,b)=>transcriptGroupScore(b)-transcriptGroupScore(a))[0];
        const isRoot=el===root;
        const current=el.scrollTop;
        const bounds=responseScrollBounds(el);
        const viewportTop=isRoot ? 0 : el.getBoundingClientRect().top+(el.clientTop||0);
        const inset=Math.max(12,parseFloat(getComputedStyle(el).scrollPaddingTop)||0);
        const candidates=items.map(item=>({...item,y:current+item.node.getBoundingClientRect().top-viewportTop-inset}))
          .filter(item=>Number.isFinite(item.y)).sort((a,b)=>{
            if (a.y !== b.y) return a.y - b.y;
            if (typeof a.node?.compareDocumentPosition === 'function' && b.node) {
              const pos = a.node.compareDocumentPosition(b.node);
              if (pos & 4) return -1;
              if (pos & 2) return 1;
            }
            return 0;
          });
        if (!candidates.length) return {error:'not-found'};
        return {route:composerRouteKey(),el,isRoot,current,bounds,inset,candidates};
      };
      const collectUserAnchors = () => {
        const roleSelector = '[data-message-author-role="user"]';
        const turnSelector = '[data-turn="user"]';
        const unitSelector = '[data-content-search-unit-key$=":user"],[data-chatgpt-search-unit-key$=":user"]';
        const messageSelector = '[data-message-role="user"],[data-message-author="user"]';
        const headingSelector = '[data-conversation-role="user"]';
        const bodySelector = '[data-user-message-bubble]';
        const markerSelector = [turnSelector,roleSelector,unitSelector,messageSelector,headingSelector,bodySelector].join(',');
        const anchors = [];
        const seen = new Set();
        for (const marker of document.querySelectorAll(markerSelector)) {
          if (marker.closest('[hidden],[inert],[aria-hidden="true"]') || marker.closest(assistantSelector)) continue;
          const unit = marker.closest(unitSelector);
          const modernTurn = marker.closest('[data-content-search-turn-key]') || marker.closest('[data-turn-key]');
          // A mixed-role turn may contain the answer below the prompt.
          // Only promote to a wrapper when it contains no assistant marker.
          const legacyTurn = marker.closest(wrapperSelector);
          const userOnly = node => node && !node.querySelector?.(assistantSelector);
          const semantic = marker.closest(turnSelector) || marker.closest(messageSelector);
          const role = marker.closest(roleSelector);
          const bubble = marker.closest(bodySelector);
          const anchor = (userOnly(semantic) ? semantic : null) ||
            (userOnly(modernTurn) ? modernTurn : null) ||
            (userOnly(legacyTurn) ? legacyTurn : null) || unit || role || bubble ||
            (marker.getAttribute?.('data-conversation-role') === 'user' ? marker.parentElement : marker);
          if (!anchor || !userOnly(anchor) || seen.has(anchor) || !isVisibleMessage(anchor)) continue;
          // If a message body or heading also matched inside an already
          // recognized sent message, retain only its enclosing message anchor.
          let nested = false;
          for (let parent=anchor.parentElement; parent; parent=parent.parentElement) {
            if (seen.has(parent)) { nested=true; break; }
          }
          if (nested) continue;
          seen.add(anchor);
          const id = anchor.getAttribute?.('data-turn-id') || anchor.getAttribute?.('data-turn-key') ||
            anchor.getAttribute?.('data-content-search-turn-key') ||
            anchor.getAttribute?.('data-content-search-unit-key') || anchor.getAttribute?.('data-chatgpt-search-unit-key') ||
            marker.getAttribute?.('data-message-id') || anchor.getAttribute?.('data-message-id') ||
            anchor.getAttribute?.('id') ||
            (anchor.getAttribute?.('data-testid') !== 'conversation-turn' ? anchor.getAttribute?.('data-testid') : null) || null;
          anchors.push({node:anchor,id,role:'user'});
        }
        return anchors;
      };
      const collectAssistantAnchors = () => {
        const assistantOnly = node => node && !node.querySelector?.(userMessageSelector);
        const anchors = [];
        const seen = new Set();
        for (const marker of document.querySelectorAll(assistantSelector)) {
          if (marker.closest('[hidden],[inert],[aria-hidden="true"]') || marker.closest(userMessageSelector)) continue;
          const unit = marker.closest('[data-content-search-unit-key$=":assistant"],[data-chatgpt-search-unit-key$=":assistant"]');
          const modernTurn = marker.closest('[data-content-search-turn-key]') || marker.closest('[data-turn-key]');
          const legacyTurn = marker.closest(wrapperSelector);
          const semantic = marker.closest('[data-turn="assistant"],[data-message-role="assistant"],[data-message-author="assistant"]');
          const role = marker.closest('[data-message-author-role="assistant"]');
          const anchor = (assistantOnly(semantic) ? semantic : null) ||
            (assistantOnly(modernTurn) ? modernTurn : null) ||
            (assistantOnly(legacyTurn) ? legacyTurn : null) || unit || role ||
            (marker.getAttribute?.('data-conversation-role') === 'assistant' ? marker.parentElement : marker);
          if (!anchor || !assistantOnly(anchor) || seen.has(anchor) || !isVisibleMessage(anchor)) continue;
          let nested = false;
          for (let parent=anchor.parentElement; parent; parent=parent.parentElement) {
            if (seen.has(parent)) { nested=true; break; }
          }
          if (nested) continue;
          seen.add(anchor);
          anchors.push({node:anchor,id:null,role:'assistant'});
        }
        return anchors;
      };
      // On demand only. Resolve user-sent messages across supported transcript variants.
      const resolveResponses = () => resolveTranscriptGroup(collectUserAnchors());
      const sameResponse=(a,b)=>a&&b&&(a.node===b.node || (a.id&&a.id===b.id));
      let responseListSnapshot=null, responseListGeneration=0;
      const trimUTF8 = (str, maxBytes) => {
        if (!str) return '';
        if (str.length * 3 <= maxBytes) return str;
        let bytes = 0, end = 0;
        for (let i = 0; i < str.length; ) {
          const cp = str.codePointAt(i);
          const step = cp > 0xFFFF ? 2 : 1;
          const add = cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
          if (bytes + add > maxBytes) break;
          bytes += add;
          i += step;
          end = i;
        }
        return str.slice(0, end);
      };
      const isCodeBlockHeader = el => {
        if (!el || el.nodeType !== 1) return false;
        const tag = typeof el.tagName === 'string' ? el.tagName.toUpperCase() : '';
        if (tag ? tag === 'CODE' : !!el.matches?.('code')) return false;
        return !el.querySelector?.('code') && !!el.querySelector?.('button,[role="button"]');
      };
      const isSiblingCodeHeader = el => {
        if (!el || el.nodeType !== 1 || !isCodeBlockHeader(el)) return false;
        const next = el.nextElementSibling;
        if (!next) return false;
        const nextIsCodeContainer = next.matches?.('pre') ||
          (!!next.querySelector?.('pre') && !next.querySelector?.('p,table,ul,ol,h1,h2,h3,h4,h5,h6,blockquote'));
        if (!nextIsCodeContainer) return false;
        if (el.matches?.('p,h1,h2,h3,h4,h5,h6,li,blockquote,table,pre,code')) return false;
        if (el.querySelector?.('p,pre,code,table,ul,ol,h1,h2,h3,h4,h5,h6,blockquote')) return false;
        return (el.textContent || '').trim().length <= 80;
      };
      const extractCodeHeaderLang = el => {
        if (!el) return '';
        const tokens = [];
        const collect = node => {
          if (!node) return;
          if (node.nodeType === 3) {
            if (node.nodeValue) tokens.push(node.nodeValue);
            return;
          }
          if (node.nodeType !== 1) return;
          if (node.matches?.(messageChrome)) return;
          const st = typeof getComputedStyle === 'function' ? getComputedStyle(node) : null;
          if (st?.display === 'none' || st?.visibility === 'hidden') return;
          if (node.childNodes) {
            for (const child of node.childNodes) collect(child);
          } else if (node.textContent) {
            tokens.push(node.textContent);
          }
        };
        collect(el);
        const candidate = tokens.join(' ').trim();
        return /^[a-z0-9_+#.-]{1,24}$/i.test(candidate) ? candidate : '';
      };
      // Keep broad scroll anchors, but read only clean message content without UI chrome.
      const extractMessageContent = (node, bodySelector, preserveBreaks, includeHTML = false, asMarkdown = false) => {
        const attachments = 'img,video,audio,[data-attachment-id],[data-file-id],[data-testid*="attachment"],[data-testid*="file-preview"]';
        const isVisibleRoot = n => {
          if (!n || (n.nodeType != null && n.nodeType !== 1)) return false;
          if (n.closest?.('[hidden],[inert],[aria-hidden="true"]')) return false;
          const st = typeof getComputedStyle === 'function' ? getComputedStyle(n) : null;
          if (st?.display === 'none' || st?.visibility === 'hidden') return false;
          return typeof n.getClientRects !== 'function' || n.getClientRects().length > 0;
        };
        const rawPrimary = node.matches?.(bodySelector) ? [node] : Array.from(node.querySelectorAll?.(bodySelector)||[]);
        const primary = rawPrimary.filter(isVisibleRoot);
        const roots = primary.length ? primary.filter(n=>!primary.some(p=>p!==n && p.contains(n))) : [node];
        const parts=[];
        let hasAttachment=false;
        const listStack=[];
        const rowCellStack=[];
        let atListItemStart=false;
        let pendingSiblingCode=null;
        let activePreState=null;
        const blockTag='div,p,li,pre,blockquote,h1,h2,h3,h4,h5,h6,tr,section,article,hr,ul,ol';
        const longestBacktickRun = str => {
          let max = 0;
          const runs = str.match(/`+/g);
          if (runs) {
            for (const run of runs) {
              if (run.length > max) max = run.length;
            }
          }
          return max;
        };
        const visit = (n, inPre, inPreContainer) => {
          if(n.nodeType===3){
            let value=n.nodeValue||'';
            if(!inPre && preserveBreaks){
              value=value.replace(/\s+/g,' ');
              const tail=parts.length ? parts[parts.length-1] : '';
              if(!tail || tail.endsWith('\n') || tail.endsWith('\t') || tail.endsWith(' ')) value=value.replace(/^ +/,'');
              if(!value)return;
            }
            if(value) {
              atListItemStart=false;
              if(listStack.length) listStack[listStack.length-1].hasContent=true;
            }
            parts.push(value);
            return;
          }
          const tag = typeof n.tagName === 'string' ? n.tagName.toUpperCase() : '';
          if(tag ? (attachmentMediaTags.has(tag) || !!n.matches?.(attachmentAttrSelector)) : !!n.matches?.(attachments)){hasAttachment=true;return;}
          if(tag ? (chromeSkipTags.has(tag) || !!n.matches?.(messageChromeAttrs)) : !!n.matches?.(messageChrome))return;
          const style=(n.nodeType===1 && typeof getComputedStyle==='function') ? getComputedStyle(n) : null;
          if(style?.display==='none' || style?.visibility==='hidden')return;
          if(preserveBreaks && (tag ? tag==='BR' : !!n.matches?.('br'))){
            atListItemStart=false;
            if(listStack.length) listStack[listStack.length-1].hasContent=true;
            parts.push('\n');
            return;
          }
          if(!inPre) {
            if(inPreContainer && isCodeBlockHeader(n)) {
              if(asMarkdown && activePreState && !activePreState.lang) {
                activePreState.lang = extractCodeHeaderLang(n);
              }
              return;
            }
            if(!inPreContainer && isSiblingCodeHeader(n)) {
              if(asMarkdown) {
                pendingSiblingCode = {target: n.nextElementSibling, lang: extractCodeHeaderLang(n)};
              }
              return;
            }
            if(n.classList ? n.classList.contains('katex') : !!n.matches?.('.katex')){
              const tex=n.querySelector?.('annotation[encoding="application/x-tex"]')?.textContent?.trim();
              if(tex){
                atListItemStart=false;
                if(listStack.length) listStack[listStack.length-1].hasContent=true;
                parts.push(tex);
                return;
              }
            }
            if(preserveBreaks && (tag ? tag==='HR' : !!n.matches?.('hr'))){
              if(parts.length && !parts[parts.length-1].endsWith('\n')) parts.push('\n');
              parts.push('---\n');
              atListItemStart=false;
              return;
            }
          }
          const isPreEl=!inPre && (tag ? tag==='PRE' : !!n.matches?.('pre'));
          const nextPreContainer=inPreContainer || isPreEl;
          const isCodeInPre=!inPre && inPreContainer && (tag ? tag==='CODE' : !!n.matches?.('code'));
          if(asMarkdown && isCodeInPre && activePreState && !activePreState.lang) {
            const rawClass=typeof n.className==='string' ? n.className : (n.getAttribute?.('class') || '');
            const langMatch=/(?:^|\s)(?:language|lang)-([a-z0-9][a-z0-9_+#.-]{0,23})(?=$|\s)/i.exec(rawClass);
            if(langMatch) activePreState.lang=langMatch[1];
          }
          const nextPre=inPre || (isPreEl ? !n.querySelector?.('code') : isCodeInPre) ||
            (n.classList ? n.classList.contains('whitespace-pre-wrap') : !!n.matches?.('.whitespace-pre-wrap')) ||
            (!isPreEl && !inPreContainer && !!(style?.whiteSpace && style.whiteSpace.startsWith('pre')));
          if(n.childNodes) {
            const isRow=preserveBreaks && !inPre && (tag ? tag==='TR' : !!n.matches?.('tr'));
            const isCell=preserveBreaks && !inPre && (tag ? (tag==='TD' || tag==='TH') : !!n.matches?.('td,th'));
            const isList=preserveBreaks && !inPre && (tag ? (tag==='UL' || tag==='OL') : !!n.matches?.('ul,ol'));
            const isListItem=preserveBreaks && !inPre && (tag ? tag==='LI' : !!n.matches?.('li')) && listStack.length>0;
            const isBlock=preserveBreaks && !inPre && (tag ? blockTags.has(tag) : !!n.matches?.(blockTag));
            const isFencedPre=asMarkdown && preserveBreaks && !inPre && isPreEl;
            const isBlockquote=asMarkdown && preserveBreaks && !inPre && (tag ? tag==='BLOCKQUOTE' : !!n.matches?.('blockquote'));
            const isInlineCode=asMarkdown && !inPre && !inPreContainer && (tag ? tag==='CODE' : !!n.matches?.('code'));
            let headingLevel=0;
            if(asMarkdown && preserveBreaks && !inPre) {
              if(tag) {
                if(tag.length===2 && tag[0]==='H' && tag[1]>='1' && tag[1]<='6') headingLevel=Number(tag[1]);
              } else {
                for(let lvl=1; lvl<=6; lvl++) {
                  if(n.matches?.('h'+lvl)) { headingLevel=lvl; break; }
                }
              }
            }
            if((isListItem || (isBlock && !atListItemStart)) && parts.length && !parts[parts.length-1].endsWith('\n')) parts.push('\n');
            if(isRow) rowCellStack.push(0);
            if(isCell) {
              const depth=rowCellStack.length-1;
              const count=depth>=0 ? rowCellStack[depth] : 0;
              if(count>0) {
                if(parts.length && !parts[parts.length-1].endsWith('\n') && !parts[parts.length-1].endsWith('\t')) {
                  parts[parts.length-1]=parts[parts.length-1].replace(/ +$/,'');
                }
                parts.push('\t');
                atListItemStart=false;
              }
              if(depth>=0) rowCellStack[depth]=count+1;
            }
            if(isList) {
              const ordered=tag ? tag==='OL' : !!n.matches?.('ol');
              const parsedStart=ordered ? parseInt(n.getAttribute?.('start'),10) : 1;
              listStack.push({ordered,index:Number.isFinite(parsedStart) ? parsedStart : 1,hasContent:false});
            }
            let markerIndex=-1, prevIndex=1;
            if(isListItem) {
              const top=listStack[listStack.length-1];
              prevIndex=top.index;
              if(top.ordered) {
                const rawVal=n.getAttribute?.('value');
                if(rawVal!=null && rawVal!=='') {
                  const parsedVal=parseInt(rawVal,10);
                  if(Number.isFinite(parsedVal)) top.index=parsedVal;
                }
              }
              const indent='  '.repeat(Math.max(0,listStack.length-1));
              markerIndex=parts.length;
              parts.push(indent+(top.ordered ? (top.index++)+'. ' : '- '));
              top.hasContent=false;
              atListItemStart=true;
            }
            let headingMarkerIndex=-1;
            if(headingLevel>0) {
              headingMarkerIndex=parts.length;
              parts.push('#'.repeat(headingLevel)+' ');
            }
            const prevPreState=activePreState;
            if(isFencedPre) {
              let initialLang='';
              if(pendingSiblingCode && (pendingSiblingCode.target===n || pendingSiblingCode.target?.contains?.(n))) {
                initialLang=pendingSiblingCode.lang;
                pendingSiblingCode=null;
              }
              activePreState={lang:initialLang};
            }
            const contentStart=parts.length;
            for(const child of n.childNodes)visit(child,nextPre,nextPreContainer);
            if(isFencedPre) {
              const lang=activePreState?.lang || '';
              activePreState=prevPreState;
              const codeBody=parts.splice(contentStart).join('').replace(/^\n+|\n+$/g,'');
              if(codeBody) {
                const fence='`'.repeat(Math.max(3, longestBacktickRun(codeBody)+1));
                parts.push(fence+lang+'\n'+codeBody+'\n'+fence+'\n');
                atListItemStart=false;
                if(listStack.length) listStack[listStack.length-1].hasContent=true;
              }
            } else if(isBlockquote) {
              const bqText=parts.splice(contentStart).join('').replace(/[ \t]+\n/g,'\n').replace(/^\n+|\n+$/g,'');
              if(bqText) {
                parts.push(bqText.split('\n').map(line=>line ? '> '+line : '>').join('\n')+'\n');
                atListItemStart=false;
                if(listStack.length) listStack[listStack.length-1].hasContent=true;
              }
            } else if(isInlineCode) {
              const inlineCode=parts.splice(contentStart).join('');
              if(inlineCode) {
                const tick='`'.repeat(longestBacktickRun(inlineCode)+1);
                const pad=inlineCode.startsWith('`') || inlineCode.endsWith('`') ? ' ' : '';
                parts.push(tick+pad+inlineCode+pad+tick);
                atListItemStart=false;
                if(listStack.length) listStack[listStack.length-1].hasContent=true;
              }
            }
            if(headingLevel>0 && parts.length===headingMarkerIndex+1) {
              parts.pop();
            }
            if(isRow) rowCellStack.pop();
            if(isListItem) {
              const top=listStack[listStack.length-1];
              if(!top.hasContent) {
                if(parts.length===markerIndex+1) {
                  parts.pop();
                  if(top.ordered) top.index=prevIndex;
                } else if(parts[markerIndex+1]==='\n') {
                  parts.splice(markerIndex,2);
                  if(top.ordered) top.index=prevIndex;
                }
                atListItemStart=false;
              }
            }
            if(isList) listStack.pop();
            if(preserveBreaks) {
              if(isBlock && parts.length>contentStart && !parts[parts.length-1].endsWith('\n')) {
                parts.push('\n');
                atListItemStart=false;
              }
            } else if(tag ? inlineSpaceTags.has(tag) : !!n.matches?.('div,p,li,br,pre,blockquote,td,th')) {
              parts.push(' ');
            }
          } else if(n.textContent) {
            atListItemStart=false;
            if(listStack.length) listStack[listStack.length-1].hasContent=true;
            if(asMarkdown && preserveBreaks && !inPre && isPreEl) {
              const codeBody=String(n.textContent).replace(/^\n+|\n+$/g,'');
              if(codeBody) {
                let lang='';
                if(pendingSiblingCode && (pendingSiblingCode.target===n || pendingSiblingCode.target?.contains?.(n))) {
                  lang=pendingSiblingCode.lang;
                  pendingSiblingCode=null;
                }
                const fence='`'.repeat(Math.max(3, longestBacktickRun(codeBody)+1));
                if(parts.length && !parts[parts.length-1].endsWith('\n')) parts.push('\n');
                parts.push(fence+lang+'\n'+codeBody+'\n'+fence+'\n');
              }
            } else if(asMarkdown && !inPre && !inPreContainer && (tag ? tag==='CODE' : !!n.matches?.('code'))) {
              const inlineCode=String(n.textContent);
              const tick='`'.repeat(longestBacktickRun(inlineCode)+1);
              const pad=inlineCode.startsWith('`') || inlineCode.endsWith('`') ? ' ' : '';
              parts.push(tick+pad+inlineCode+pad+tick);
            } else {
              parts.push(n.textContent);
            }
          }
        };
        for(let i=0;i<roots.length;i++){
          if(preserveBreaks && i>0 && parts.length && !parts[parts.length-1].endsWith('\n')) parts.push('\n\n');
          visit(roots[i],false,false);
        }
        hasAttachment=hasAttachment || !!node.querySelector?.(attachments);
        const text=preserveBreaks
          ? parts.join('').replace(/[ \t]+\n/g,'\n').replace(/\n{3,}/g,'\n\n').replace(/^\n+|\n+$/g,'').replace(/[ \t]+$/,'')
          : parts.join('').trim().replace(/\s+/g,' ');
        let html='';
        if(includeHTML && text){
          const pruneHidden = (live, copy) => {
            const liveKids = live.childNodes || [], copyKids = copy.childNodes || [];
            for (let i = Math.min(liveKids.length, copyKids.length) - 1; i >= 0; i--) {
              const l = liveKids[i], c = copyKids[i];
              if (l.nodeType !== 1 || c.nodeType !== 1) continue;
              const st = getComputedStyle(l);
              if (st?.display === 'none' || st?.visibility === 'hidden') {
                c.remove();
              } else if (l.matches?.('.katex')) {
                const tex = l.querySelector?.('annotation[encoding="application/x-tex"]')?.textContent?.trim();
                if (tex) c.textContent = tex;
                else pruneHidden(l, c);
              } else {
                pruneHidden(l, c);
              }
            }
          };
          const htmlParts=[];
          for(const root of roots){
            if(typeof root.cloneNode!=='function')continue;
            const clone=root.cloneNode(true);
            if(root.matches?.('.katex')){
              const tex=root.querySelector?.('annotation[encoding="application/x-tex"]')?.textContent?.trim();
              if(tex) clone.textContent=tex;
              else pruneHidden(root,clone);
            } else {
              pruneHidden(root,clone);
            }
            for(const el of Array.from(clone.querySelectorAll?.('div,header')||[])){
              if(clone.contains(el) && isSiblingCodeHeader(el)) el.remove();
            }
            const pres=clone.matches?.('pre') ? [clone] : Array.from(clone.querySelectorAll?.('pre')||[]);
            for(const pre of pres){
              for(const el of Array.from(pre.querySelectorAll?.('div,header')||[])){
                if(pre.contains(el) && isCodeBlockHeader(el)) el.remove();
              }
            }
            clone.querySelectorAll?.(messageChrome).forEach(el=>el.remove());
            const serialized=(clone.innerHTML||'').trim();
            if(serialized) htmlParts.push(serialized);
          }
          const combined=htmlParts.join('\n');
          if(combined.length>0 && trimUTF8(combined,1000000).length===combined.length) html=combined;
        }
        return {text,hasAttachment,html};
      };
      const sentMessagePreview = node => {
        const {text,hasAttachment} = extractMessageContent(node, sentBodySelector, false);
        const chars=Array.from(text);
        return {preview:chars.slice(0,240).join('')+(chars.length>240?'…':''),hasAttachment};
      };
      const activeResponseIndex = resolved => {
        const {route,el,current,bounds,candidates}=resolved;
        const clamp=y=>Math.max(bounds.min,Math.min(bounds.max,y));
        const newest=candidates[candidates.length-1];
        if (responseJump && responseJump.route===route && responseJump.el===el && sameResponse(responseJump.newest,newest)) {
          const last=candidates.findIndex(item=>sameResponse(item,responseJump.target));
          if (last>=0 && Math.abs(current-clamp(candidates[last].y))<=24) return last;
        }
        if (bounds.max-current<=24) return candidates.length-1;
        for (let k=candidates.length-1;k>=0;k--) {
          if (candidates[k].y<=current+24) return k;
        }
        return 0;
      };
      const responseList = () => {
        const resolved=resolveResponses();
        if (resolved.error) { responseListSnapshot=null; return {ticket:'',activeIndex:-1,items:[]}; }
        const {route,el,candidates}=resolved;
        const ticket=String(++responseListGeneration);
        // Only DOM identity and short plain-text previews, scoped to this page.
        responseListSnapshot={ticket,route,el,items:candidates};
        return {ticket,activeIndex:activeResponseIndex(resolved),items:candidates.map((item,index)=>{
          return {index,...sentMessagePreview(item.node)};
        }).reverse()};
      };
      const responseText = (ticket,index) => {
        const snapshot=responseListSnapshot;
        if (!snapshot || snapshot.ticket!==ticket || snapshot.route!==composerRouteKey() ||
            !Number.isInteger(index) || !snapshot.items[index]) return {status:'not-found'};
        const target=snapshot.items[index];
        let node=target.node;
        if (!node || node.isConnected===false) {
          const resolved=resolveResponses();
          if (resolved.error || resolved.el!==snapshot.el) return {status:'not-found'};
          node=resolved.candidates.find(item=>sameResponse(item,target))?.node || null;
        }
        if (!node) return {status:'not-found'};
        const {text}=extractMessageContent(node, sentBodySelector, true);
        if (!text) return {status:'empty'};
        return {status:'ok',text:trimUTF8(text,1000000)};
      };
      const copyLatestResponse = () => {
        const resolved = resolveTranscriptGroup(collectAssistantAnchors());
        if (resolved.error) return {status:'not-found'};
        for (let i=resolved.candidates.length-1; i>=0; i--) {
          const {text,html} = extractMessageContent(resolved.candidates[i].node, assistantBodySelector, true, true);
          if (text) {
            const trimmed = trimUTF8(text, 1000000);
            return {status:'ok', text:trimmed, html:trimmed.length === text.length ? html : ''};
          }
        }
        return {status:'not-found'};
      };
      const exportConversation = (userLabel = 'You', assistantLabel = 'ChatGPT') => {
        const combined = [];
        const seenNodes = new Set();
        for (const item of collectUserAnchors()) {
          if (seenNodes.has(item.node)) continue;
          seenNodes.add(item.node);
          combined.push(item);
        }
        for (const item of collectAssistantAnchors()) {
          if (seenNodes.has(item.node)) continue;
          seenNodes.add(item.node);
          combined.push(item);
        }
        const resolved = resolveTranscriptGroup(combined);
        if (resolved.error) return {status:'not-found'};
        const safeUserLabel = typeof userLabel === 'string' && userLabel.trim() ? userLabel.trim() : 'You';
        const safeAssistantLabel = typeof assistantLabel === 'string' && assistantLabel.trim() ? assistantLabel.trim() : 'ChatGPT';
        const turns = [];
        let firstPrompt = '';
        for (const candidate of resolved.candidates) {
          const isUser = candidate.role === 'user';
          const bodySelector = isUser ? sentBodySelector : assistantBodySelector;
          const {text, hasAttachment} = extractMessageContent(candidate.node, bodySelector, true, false, true);
          if (isUser && text && !firstPrompt) firstPrompt = text;
          const body = text || (hasAttachment ? '[Attachment]' : '');
          if (!body) continue;
          const heading = isUser ? safeUserLabel : safeAssistantLabel;
          turns.push('## ' + heading + '\n\n' + body);
        }
        if (!turns.length) return {status:'not-found'};
        const rawTitle = String(document.title || '')
          .replace(/\s*[|–—-]\s*ChatGPT$/i, '')
          .replace(/^ChatGPT\s*[|–—-]\s*/i, '')
          .replace(/^ChatGPT$/i, '')
          .replace(/\s+/g, ' ')
          .trim();
        const promptSnippet = firstPrompt
          ? Array.from(firstPrompt.replace(/\s+/g, ' ').trim()).slice(0, 80).join('').trim()
          : '';
        const title = rawTitle || promptSnippet || 'ChatGPT Conversation';
        const markdown = trimUTF8(turns.join('\n\n---\n\n'), 4000000);
        return {status:'ok', title, markdown, turnCount:turns.length};
      };
      const clearResponseList = ticket => {
        if (responseListSnapshot?.ticket===ticket) responseListSnapshot=null;
        return true;
      };
      const selectResponse = (ticket,index) => {
        const snapshot=responseListSnapshot;
        if (!snapshot || snapshot.ticket!==ticket || snapshot.route!==composerRouteKey() ||
            !Number.isInteger(index) || !snapshot.items[index]) return 'not-found';
        responseListSnapshot=null;
        const resolved=resolveResponses();
        if (resolved.error || resolved.el!==snapshot.el) return 'not-found';
        const target=resolved.candidates.find(item=>sameResponse(item,snapshot.items[index]));
        return target ? jumpToResponse(resolved,target) : 'not-found';
      };
      const previousResponse = () => {
        const resolved=resolveResponses();
        if (resolved.error) { responseJump=null; return resolved.error; }
        const {route,el,current,bounds,candidates}=resolved;
        const clamp=y=>Math.max(bounds.min,Math.min(bounds.max,y));
        const newest=candidates[candidates.length-1];
        const previous=responseJump;
        let index=-1;
        if (previous && previous.route===route && previous.el===el && sameResponse(previous.newest,newest)) {
          const last=candidates.findIndex(item=>sameResponse(item,previous.target));
          if (last>=0 && Math.abs(current-clamp(candidates[last].y))<=24) {
            index=last-1;
            if (index<0) return 'at-start';
          }
        }
        if (index<0) {
          // From the bottom, read the latest sent message, even if its start
          // is already on screen. From a manual position, move strictly up.
          if (bounds.max-current<=24) index=candidates.length-1;
          else {
            for (let k=candidates.length-1;k>=0;k--) {
              if (candidates[k].y<current-2) { index=k; break; }
            }
          }
        }
        if (index<0) { responseJump=null; return 'at-start'; }
        return jumpToResponse(resolved,candidates[index]);
      };
      const jumpToResponse = (resolved,target) => {
        const {route,el,isRoot,bounds,inset,candidates}=resolved;
        const newest=candidates[candidates.length-1];
        const top=Math.max(bounds.min,Math.min(bounds.max,target.y));
        touchedPath=location.pathname;
        pendingScrollRestore=null;
        const jump={route,el,newest,target};
        responseJump=jump;
        // Keep the ordinary edge-navigation and persistence bridge pointed
        // at this same transcript, even when it is not the first main.
        scroller=el;
        scrollPath=location.pathname;

        // Always jump immediately, including pages that set scroll-behavior:
        // smooth. Use a direct assignment with a temporary CSS override if
        // WebKit does not accept/execute the instant option.
        const move=position=>{
          try { el.scrollTo({top:position,behavior:'instant'}); } catch (_) {}
          if (Math.abs(el.scrollTop-position)<=2) return;
          const style=el.style;
          const old=style?.getPropertyValue('scroll-behavior')||'';
          const priority=style?.getPropertyPriority('scroll-behavior')||'';
          try {
            style?.setProperty('scroll-behavior','auto','important');
            el.scrollTop=position;
          } finally {
            if (old) style?.setProperty('scroll-behavior',old,priority);
            else style?.removeProperty('scroll-behavior');
          }
        };
        move(top);
        if (Math.abs(el.scrollTop-top)>3) {
          responseJump=null;
          return 'blocked';
        }
        // Correct a single immediate layout/scroll-anchor adjustment by the
        // host SPA. Never start a timer loop or fight a subsequent user tap.
        if (typeof requestAnimationFrame==='function') requestAnimationFrame(()=>{
          if (responseJump!==jump || composerRouteKey()!==route || !el.isConnected ||
              !target.node.isConnected) return;
          const start=isRoot ? 0 : el.getBoundingClientRect().top+(el.clientTop||0);
          const limits=responseScrollBounds(el);
          const updated=Math.max(limits.min,Math.min(limits.max,
            el.scrollTop+target.node.getBoundingClientRect().top-start-inset));
          if (Math.abs(el.scrollTop-updated)>3) move(updated);
        });
        return 'jumped';
      };

      const chatLinksExcluded = excludedLinkContainers + ',[hidden],[inert],[aria-hidden="true"]';
      const collapseLinkText = s => String(s || '').replace(/\s+/g, ' ').trim();
      const truncateLinkText = (s, max = 160) => {
        const chars = Array.from(String(s || ''));
        return chars.length > max ? chars.slice(0, max - 1).join('').trimEnd() + '…' : String(s || '');
      };
      const isDescriptiveLinkLabel = (label, url, host) => {
        if (!label) return false;
        const lower = label.toLowerCase();
        if (lower === url.href.toLowerCase() || lower === url.href.replace(/\/+$/, '').toLowerCase()) return false;
        if (host && lower === host.toLowerCase()) return false;
        if (url.hostname && lower === url.hostname.toLowerCase()) return false;
        if (/^(https?:\/\/|mailto:|tel:|sms:|facetime(?:-audio)?:)/i.test(label) && !/\s/.test(label)) return false;
        return true;
      };
      const readLinkLabel = el => {
        const own = collapseLinkText(el.getAttribute?.('aria-label')) ||
          collapseLinkText(el.getAttribute?.('title')) ||
          collapseLinkText(el.textContent);
        if (own) return own;
        const btn = el.closest?.('button,[role="button"]');
        if (btn && btn !== el) {
          return collapseLinkText(btn.getAttribute?.('aria-label')) ||
            collapseLinkText(btn.getAttribute?.('title')) ||
            collapseLinkText(btn.textContent);
        }
        return '';
      };
      const chatLinks = () => {
        const root = document.body || document;
        if (!root || typeof root.querySelectorAll !== 'function') return {items: []};
        const items = [];
        const byHref = new Map();
        const candidates = root.querySelectorAll(anchorSelector + ',' + linkControlSelector);
        for (const el of candidates) {
          if (!el || el.disabled || el.getAttribute?.('aria-disabled') === 'true') continue;
          if (el.closest?.(chatLinksExcluded)) continue;
          if (el.style?.display === 'none' || el.style?.visibility === 'hidden') continue;
          if (typeof getComputedStyle === 'function') {
            const st = getComputedStyle(el);
            if (st?.display === 'none' || st?.visibility === 'hidden') continue;
          }
          let raw = readHref(el);
          if (!raw && !el.matches?.(anchorSelector)) raw = resolveUniqueWrappedAnchor(el);
          if (!raw) continue;
          let url;
          try { url = new URL(raw, location.href); } catch (_) { continue; }
          if (url.username || url.password) continue;
          const isAppScheme = isExternalAppScheme(url);
          const isDownload = !isAppScheme && (isDirectFile(url) ||
            (!!el.hasAttribute?.('download') && ['https:', 'http:'].includes(url.protocol) && !isOAuthProvider(url)));
          if (!isDownload && !isAppScheme && !isExternalWeb(url)) continue;
          const canonical = url.href;
          let host = '';
          if (isAppScheme) {
            const scheme = url.protocol.replace(/:$/, '');
            const target = (url.hostname || url.pathname || '').replace(/^\/+/, '').trim();
            host = truncateLinkText(target ? scheme + ':' + target : scheme, 120);
          } else {
            host = (url.hostname || '').replace(/^www\./i, '');
          }
          const rawLabel = readLinkLabel(el);
          const descriptive = isDescriptiveLinkLabel(rawLabel, url, host);
          const existing = byHref.get(canonical);
          if (existing) {
            if (!existing.hasDescriptiveTitle && descriptive) {
              existing.title = truncateLinkText(rawLabel, 160);
              existing.hasDescriptiveTitle = true;
            }
            continue;
          }
          if (items.length >= 200) continue;
          const title = truncateLinkText(rawLabel || host || canonical, 160);
          const entry = {url: canonical, title, host, isDownload, isAppScheme, hasDescriptiveTitle: descriptive};
          byHref.set(canonical, entry);
          items.push(entry);
        }
        return {
          items: items.map(({url, title, host, isDownload, isAppScheme}) => ({url, title, host, isDownload, isAppScheme}))
        };
      };

      window.__chatWrapper = {
        pasteText,
        previousResponse,
        responseList,
        responseText,
        copyLatestResponse,
        exportConversation,
        chatLinks,
        selectResponse,
        clearResponseList,
        pasteClipboard,
        position: scrollPosition,
        scrollSnapshot,
        scrollToEdge: edge => {
          responseJump = null;
          pendingScrollRestore = null;
          // Explicit edge commands may target the most recently scrolled
          // pane outside a chat, including a settings dialog.
          const pageTarget = !isConversationPath(location.pathname) &&
            scrollPath === location.pathname && pageScrollTarget?.isConnected &&
            !pageScrollTarget.closest?.('[hidden],[inert],[aria-hidden="true"]') &&
            pageScrollTarget.scrollHeight > pageScrollTarget.clientHeight + 1 ? pageScrollTarget : null;
          const el = pageTarget || find();
          if (!el) return false;
          const bounds = responseScrollBounds(el);
          const top = edge === 'top' ? bounds.min : bounds.max;
          let reduced = false;
          try { reduced = typeof window.matchMedia === 'function' && !!window.matchMedia('(prefers-reduced-motion: reduce)')?.matches; } catch (_) {}
          if (reduced) {
            if (typeof el.scrollTo === 'function') {
              try { el.scrollTo({top, behavior: 'instant'}); } catch (_) {}
            }
            if (Math.abs(el.scrollTop - top) > 2) el.scrollTop = top;
            return true;
          }
          if (typeof el.scrollTo === 'function') {
            try { el.scrollTo({top, behavior: 'smooth'}); return true; } catch (_) {}
          }
          el.scrollTop = top;
          return true;
        },
        restore: (path, y) => {
          if (!isConversationPath(path) || path !== location.pathname || path === touchedPath || !Number.isFinite(y) || Math.abs(y) <= 0.5) return;
          const restore = {path};
          pendingScrollRestore = restore;
          let attempts = 0;
          const apply = () => {
            if (pendingScrollRestore !== restore) return;
            if (path !== location.pathname || attempts++ >= 8) {
              pendingScrollRestore = null;
              return;
            }
            const el = find();
            if (el && !el.closest?.('[hidden],[inert],[aria-hidden="true"],[role="dialog"],[role="menu"]')) {
              const bounds = responseScrollBounds(el);
              if ((y > 0 && bounds.min < 0) || (y < 0 && bounds.max > 0)) {
                pendingScrollRestore = null;
                return;
              }
              const fits = y < 0 ? (bounds.min <= y + 2) : (bounds.max >= y - 2);
              if (fits) {
                try { el.scrollTo?.({top: y, behavior: 'instant'}); } catch (_) {}
                if (Math.abs(el.scrollTop - y) > 2) el.scrollTop = y;
                pendingScrollRestore = null;
                return;
              }
            }
            setTimeout(apply, 300);
          };
          apply();
        }
      };

      // Inspect only newly added nodes containing the actual App Store listing.
      // Avoid full-page querySelectorAll + layout reads on each streaming token.
      const selector = 'a[href*="apps.apple.com"][href*="6448311069"],a[href^="itms-apps:"][href*="6448311069"]';
      const hide = a => {
        let n = a;
        for (let i=0;i<5 && n && n!==document.body;i++,n=n.parentElement) {
          const p = getComputedStyle(n).position;
          if (p !== 'fixed' && p !== 'sticky' && n.getAttribute('role') !== 'banner') continue;
          const r = n.getBoundingClientRect();
          if (r.height > 0 && r.height < 180 && r.width > innerWidth*.5) {
            n.style.setProperty('display','none','important'); break;
          }
        }
      };
      const boot = () => {
        if (!document.body) return;
        document.body.querySelectorAll(selector).forEach(hide);
        const pending = new Set();
        let timer = null, queuedAt = 0;
        const transcript = '[data-message-author-role],[data-testid^="conversation-turn-"],[data-message-role],[data-message-author],[data-turn],[data-turn-key],[data-content-search-turn-key],[data-content-search-unit-key],[data-chatgpt-search-unit-key],[data-conversation-transcript]';
        const flush = () => {
          const now = performance.now();
          // Give active scroll gestures priority, but bound banner delay.
          if (now-lastScrollAt < 250 && now-queuedAt < 1800) {
            timer = setTimeout(flush,300); return;
          }
          timer = null;
          const roots = Array.from(pending);
          pending.clear();
          for (const n of roots) {
            if (!n.isConnected || n.closest?.(transcript)) continue;
            if (n.matches?.(selector)) hide(n);
            else if (n.childElementCount) {
              for (const a of n.querySelectorAll?.(selector) || []) if (!a.closest?.(transcript)) hide(a);
            }
          }
        };
        new MutationObserver(records => {
          if (pending.has(document.body)) return;
          for (const r of records) {
            if (r.target?.closest?.(transcript)) continue;
            for (const n of r.addedNodes) {
              if (!n || n.nodeType !== 1) continue;
              if ((!n.childElementCount && !n.matches?.(selector)) || n.closest?.(transcript)) continue;
              if (pending.size >= 32) { pending.clear(); pending.add(document.body); break; }
              pending.add(n);
            }
            if (pending.has(document.body)) break;
          }
          if (!pending.size || timer !== null) return;
          queuedAt = performance.now();
          timer = setTimeout(flush,400);
        }).observe(document.body, {childList:true, subtree:true});
      };
      if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot, {once:true});
      else boot();
    })();
    """#
}
