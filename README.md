# ChatGPT iOS Wrapper — Native WebView for iPhone & iPad

An unofficial, lightweight iOS wrapper for [ChatGPT](https://chatgpt.com/) built with SwiftUI and WKWebView. Use the ChatGPT website in a standalone native window without Safari's address bar or toolbar, with safe-area layout and persistent website storage.

[![Download latest IPA](https://img.shields.io/github/v/release/quangtruong2003/chatgpt-ios-wrapper?label=Download%20IPA&color=24292f)](https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/latest)
[![iOS](https://img.shields.io/badge/iOS-16%2B-blue)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange)](#architecture)
[![Build](https://github.com/quangtruong2003/chatgpt-ios-wrapper/actions/workflows/build.yml/badge.svg)](https://github.com/quangtruong2003/chatgpt-ios-wrapper/actions/workflows/build.yml)

> Independent community project. Not affiliated with, endorsed by, or distributed by OpenAI. This is a web wrapper, not the official ChatGPT application.

## Download ChatGPT Web IPA for iOS

- [Download the latest unsigned IPA](https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/latest/download/ChatGPTWeb-unsigned.ipa)
- [Release notes and all versions](https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases)
- [Official ChatGPT app](https://apps.apple.com/app/chatgpt/id6448311069)

The IPA must be signed with a compatible installation tool before use. No jailbreak is required for normal developer signing.

## Features

- **Standalone web app:** opens chatgpt.com without Safari browser chrome.
- **Asymmetric safe area:** preserves the top inset for the status bar/notch while extending the WebView to the bottom edge, removing the blank Home Indicator gap. Keyboard avoidance remains enabled.
- **Persistent WKWebView:** retains the same WebView during normal app switching; the wrapper does not intentionally reload on foreground transitions.
- **Persistent website data:** uses WebKit's default data store to retain cookies and website storage.
- **Session restoration:** remembers the last ChatGPT route and bounded per-conversation scroll offsets across recent chats following a WebKit process termination or cold launch, without saving chat text.
- **App promotion filtering:** attempts to hide banners linking to the ChatGPT App Store listing, without blocking other website content.
- **Native gestures:** back/forward navigation and interactive keyboard dismissal.
- **Responsive loading:** a delayed, unobtrusive top-edge progress strip for real page navigation; no loading overlay during normal chat streaming.
- **Optimized page integration:** passive scroll tracking and bounded, incremental promotion-banner inspection instead of a full DOM scan on each content update.
- **Recovery UI & auto-reconnect:** native retry and home actions after a navigation failure, automatic retry from the failure view once connectivity returns, and bounded automatic recovery after repeated WebKit process termination.
- **Native downloads:** direct file links (including GitHub release assets) use WKDownload. A top banner shows progress, cancellation and actions to open or share the finished file. Find completed files in Files → On My iPhone → ChatGPT Web → Downloads or in the toolbar's searchable Downloads list. Tap a file to preview it in Quick Look or share it through the iOS share sheet.
- **Native in-app link browser & SSO continuity:** ordinary external HTTP/HTTPS links open in Apple's `SFSafariViewController` bottom sheet, while HTTPS OAuth/SSO sign-in flows (Apple, Microsoft, Google) stay inside `WKWebView` so authentication cookies return to the active session.
- **Native external links:** trusted taps on external HTTP/HTTPS anchors and user-initiated `window.open` requests are routed to `SFSafariViewController`; file links keep native download routing.
- **Native image preview:** eligible conversation images (including inline `data:` images) open in Apple's Quick Look viewer, preserving available image bytes and native zoom/share UI. Images that cannot be fetched safely fall back to the site's preview when available.
- **Native sharing and rich clipboard:** the ChatGPT Web Share API (text, URLs, and user-initiated files) is bridged to `UIActivityViewController` with source-anchored popovers on iPad and `Save Image` support (`NSPhotoLibraryAddUsageDescription`). Clipboard writes preserve both rich HTML and plain text when available, and validate copied images off the main thread.
- **External navigation & hardened JS dialogs:** `mailto:` and `tel:` links use their native iOS handlers; JavaScript `alert`, `confirm`, and `prompt` panels verify trusted origins and guarantee completion safety.
- **Reload:** explicit toolbar action; native root pull-to-refresh is disabled to avoid competing with nested WebKit scrolling.
- **Network awareness:** a compact offline banner with a retry action.
- **Non-modal status banners:** operational warnings and errors appear in an auto-dismissing top banner with VoiceOver announcements, never stealing editor focus or dismissing the keyboard with modal alerts.
- **Voice permissions:** reuse iOS authorization for trusted HTTPS ChatGPT/OpenAI media capture, with microphone and camera access requested on demand and preserved across system permission sheets. File/photo pickers stay under iOS control.
- **Composer focus protection:** taps on nearby composer action buttons suppress unintended editor focus, while intentional text editing and focused inline message editors are preserved.
- **Haptic feedback:** light native feedback on trusted interactive web taps and tactile glyph spring feedback on toolbar controls.
- **Floating toolbar:** six compact vertical actions (reload, paste, screenshot, back, forward, quick camera), plus a dedicated expand/collapse button. Native UIKit buttons use touch-up activation and a cancelling pan recognizer. A single UIKit container holds the persistent WKWebView and the capsule as sibling views, with direct touch routing outside the capsule and no separate full-screen SwiftUI overlay. Position and expansion persist. Paste reads the iOS item providers only on demand, prioritizes any focused inline editor, preserves web-ready images byte-for-byte, and normalizes non-web formats (such as HEIC/TIFF) or oversized screenshots into web-compatible attachments. Limits: 16 MiB output files, 1 MB text, 12 items. No automatic submission. While pasting, the toolbar disables repeat taps and displays an hourglass. Screenshot captures visible WebView content then presents native sharing.
- **Toolbar layouts, quick actions & keyboard shortcuts:** press and hold the expand/collapse control to switch between Floating and Docked layouts or open **Find on page**, **Downloads**, and **New chat**. The dock reserves native space below the WebView, respects the keyboard and safe area, and replaces collapse with a composer visibility toggle. Hardware keyboards on iPad/iPhone expose discoverable `⌘R`, `⌘[`, `⌘]`, `⌘F`, `⇧⌘S`, `⇧⌘D`, `⇧⌘H`, and `⇧⌘K` shortcuts.
- **Toolbar layout & customization (v1.10.0):** Floating uses the full native viewport; Docked aligns to the measured web composer and reclaims bounded trailing space once per viewport, with configurable composer-to-toolbar spacing (0–28 pt, default 5 pt) and opacity. Open **Toolbar settings** from the toggle hold menu (`⌘,`) to freely add, remove, and reorder toolbar buttons—including **Choose photos** (native bottom-up `PHPickerViewController` gallery that automatically attaches selected photos into the composer without requiring full Photo Library permission), **Temporary chat**, **Scroll to top/bottom**, **Previous sent message**, **Toggle composer**, **Copy chat link**, **Find on page**, **Downloads**, and **New chat**—toggle haptics or 1080p fast camera startup, and run **Check for updates** with native iOS update alerts and one-tap IPA download.
- **Instant Multi-lens Quick Camera (v1.10.0):** pre-warms the stopped rear virtual camera graph once authorized, reuses a persistent `AVCaptureVideoPreviewLayer`, uses a direct warmed startup path and event-driven first-frame readiness, and parks the lens at 1× wide between holds for near-instant preview (1080p fast-start default; optional 4K mode in Settings). Hardware-managed optical switching uses native focal-length detents with stateful reverse hysteresis without rebuilding the capture graph. Restricted switching and an empty supported fallback subset prevent opportunistic digital crop when a longer optical lens is available; very close subjects or dim scenes may require zooming back. The preview has no status text, an accessible X control and a delayed loading indicator for cold starts; sliding sideways arms cancellation, sliding back disarms it, and release commits the action. The latest fresh preview frame is frozen on release and rendered in sRGB. The GPU encoding context exists only during capture.
- **Power-aware rendering & storage hygiene:** a static toolbar material avoids continuous backdrop blur over scrolling content. The preview hides only the WebView compositing layer, not its live page or responder state. Composer and promotion-banner observers filter unrelated streaming mutations; duplicate touch processing and unnecessary scroll-position writes are reduced; orphaned temporary staging folders are swept asynchronously on launch.
- **Previous sent message (v1.10.8):** Tap the existing arrow button to jump instantly to the beginning of the latest user-sent message, then tap again for earlier user messages. Long press opens a native, scrollable newest-first list of only your sent messages, with compact adaptive native rows, Dynamic Type, optional search of previews for longer lists, and clean prompt-only text previews (excluding attribution, processing status and controls). Attachment-only messages have a localized placeholder. Assistant answers are excluded, including in mixed-role wrappers. Supports legacy and modern transcript markers, normal/reversed scroll containers, manual scroll re-anchoring and route-scoped one-shot selection. Keeps the existing saved toolbar action identifier so customized layouts migrate without resetting. No polling, network access or persistent preview cache.
- **Media energy policy (v1.10.2):** Photos is created only on explicit tap; no hidden picker or automatic camera graph is prepared on app launch, navigation, or resume. Camera can prepare its stopped graph on touch-down only at nominal temperature outside Low Power Mode. After a hold, retain the stopped graph for at most 12 seconds for rapid consecutive captures; discard immediately on thermal elevation, Low Power Mode, inactive/background or memory pressure. A shared serial capture queue prevents hardware startup/shutdown overlap across graph instances. The sensor stops before optional lens parking. Existing adaptive camera resolution/frame-rate policy, optical zoom, 80 ms hold threshold and first-fresh-frame gate are preserved. DOM bridge observers ignore text-only mutations and skip banner scanning within transcript turns. No web conversation, media permission or streaming behavior is intentionally suspended. Native picker/camera first open can be slower than eager warmup; OSLog timing and on-device energy/thermal profiling remain necessary to measure the impact.
- **Accessible native interactions:** toolbar actions expose stable VoiceOver labels and custom actions for clipboard selection, quick actions, and camera preview/capture/zoom. Picker sizing follows Dynamic Type, high-contrast borders track system accessibility settings live, interactive targets meet the 44 pt expectation where the viewport permits, and transient panels use reduced-motion alternatives.
- **Localized native UI:** Vietnamese and English UI and system permission strings follow the device language with zero unused string entries.
- **Privacy manifest:** declares the app's `UserDefaults` (`CA92.1`), `FileTimestamp` (`C617.1`), and `SystemBootTime` (`35F9.1`) required-reason APIs and no app-level tracking or collected data.
- **Direct connection:** no custom proxy, API key, credential capture or third-party analytics added by the wrapper.

## Requirements

| Item | Requirement |
| --- | --- |
| Target OS | iOS / iPadOS 16.0 or newer |
| Architecture | ARM64 |
| Internet | Required to use ChatGPT |
| Installation | Compatible IPA signing / sideloading tool |
| Account | Sign in through the ChatGPT website |

The deployment target is not a guarantee of runtime compatibility on every device or OS version. Xcode compilation and IPA packaging have succeeded; real-device behavior still requires testing.

## Installation without a Mac

1. Download the unsigned IPA from [GitHub Releases](https://github.com/quangtruong2003/chatgpt-ios-wrapper/releases/latest).
2. Sign and install it using an installation tool compatible with your device and iOS version, such as [Sideloadly](https://sideloadly.io/).
3. Launch **ChatGPT Web** and sign in on the website.

Standard TrollStore does not support iOS 18; see the [official TrollStore compatibility list](https://github.com/opa334/TrollStore). Apple ID signing may require periodic renewal. The project does not provide signing certificates or a signing service.

## Architecture

The app uses SwiftUI for its native container and WKWebView to display ChatGPT. A long-lived observable browser model owns the WebView, tracks navigation and recovers when WebKit reports that its content process has terminated.

```text
SwiftUI app
  └── Persistent WKWebView
       ├── Native safe-area layout
       ├── WebKit website data store
       ├── Local route / scroll restoration
       └── HTTPS → chatgpt.com
```

## Build from source

The project uses XcodeGen and Xcode. On macOS, install XcodeGen, generate the project and compile for a physical iOS device:

```bash
brew install xcodegen
sips -z 1024 1024 artwork/icon.png --out Assets.xcassets/AppIcon.appiconset/AppIcon.png
xcodegen generate
xcodebuild -project ChatGPTNativeWrapper.xcodeproj -scheme ChatGPTNativeWrapper \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

Alternatively, run the **Build iOS IPA** workflow in [GitHub Actions](https://github.com/quangtruong2003/chatgpt-ios-wrapper/actions/workflows/build.yml). The workflow builds, packages and checks an unsigned IPA on a macOS runner. The iOS Simulator starts before independent checks and simulator compilation, so boot can overlap that work. Simulator tests are built once and run with `test-without-building`. Native Swift, simulator SDK, and device SDK module caches are independently restored across runs, keyed by OS image, architecture, and Xcode/SDK metadata. Native and simulator caches are saved before the full UI suite, so a failed UI assertion does not discard useful compiler caches. Device Release compilation runs after the simulator suite passes, avoiding wasted release compilation on UI failures. No packaged apps, simulator user data or test results are cached; every test still runs. Cache service errors are non-fatal. Every run still executes all regression tests and the iOS UI test before uploading the IPA. Compare step durations and cache-hit logs in subsequent runs to measure the actual improvement.

### Release gate

Runner selection defaults to `auto`: the trusted default-branch fallback workflow observes the ARM64 job for up to three minutes of queue time, checks that no runner is assigned, cancels the original run, waits for confirmed cancellation, and dispatches the Intel runner for the same branch, commit and publish setting. Explicit `runner=macos-15` and `runner=macos-15-intel` never switch. If the branch advances, the fallback will not silently build another commit. Neither runner can guarantee immediate capacity, and GitHub does not expose an atomic queue-state-and-cancel API; the final recheck minimizes the assignment race.

For release changes, dispatch `gh workflow run build.yml --ref main -f publish=true`, then watch the exact run to completion with `gh run watch RUN_ID --exit-status`. If auto mode cancels a queued run, check the **iOS runner fallback** workflow log for the replacement run URL and watch that run instead. If CI fails, inspect the failed logs and diagnostics, fix the underlying error, run local regressions, push and dispatch again. Never remove a failing functional assertion to get a green build. The publish job runs only after all checks succeed, verifies the artifact digest, publishes a new immutable version and verifies the public IPA download. Do not report the release as finished until the entire workflow succeeds and the download is verified. Normal test-only dispatches do not publish.

## Privacy and limitations

The wrapper connects directly to ChatGPT and does not add its own analytics or remote storage. WebKit handles website session data locally. ChatGPT's own data processing is governed by OpenAI's policies.

iOS can terminate suspended apps or WebKit content processes. The wrapper cannot guarantee that RAM, drafts, exact scroll positions or ongoing requests survive termination. Banner filtering is best-effort and can stop working when the website changes. Login, voice, uploads and other website features may differ from Safari or the official app.

The source is publicly viewable. No software license has been selected yet. ChatGPT and related marks belong to their respective owners; this repository does not grant trademark rights.

## Tiếng Việt

ChatGPT iOS Wrapper là ứng dụng WebView không chính thức cho iPhone/iPad, giúp mở ChatGPT toàn màn hình không có thanh công cụ Safari. Bản **v1.11.0** tối ưu toàn diện hiệu năng, độ tin cậy và chuyển động gốc chuẩn Apple: khôi phục vị trí cuộn chính xác trên cả giao diện dòng thời gian đảo chiều mới (`column-reverse`) của ChatGPT; thanh công cụ tự động cuộn mượt khi bật nhiều chức năng để mọi nút luôn giữ chuẩn chạm `>= 44 pt` cùng nút mở rộng/ẩn bàn phím ghim cố định; nâng cấp hệ thống chuyển động lò xo không nảy (mở rộng/thu gọn, chuyển đổi Nổi ↔ Cố định, menu bật ra từ đúng tâm nút bấm, kéo thả đàn hồi ở mép màn hình và vuốt lên để đóng thông báo); quản lý **Tệp đã tải** bổ sung biểu tượng theo định dạng, vuốt xóa/chia sẻ trực tiếp và sửa lỗi mở tệp khi đang gõ thanh tìm kiếm; Quick Camera xuất thẳng JPEG qua `CIContext` không qua bitmap trung gian và giải mã tệp đính kèm bằng `Uint8Array.fromBase64` tốc độ cao; tự đóng lại menu `+` sau khi đính kèm qua portal; chuẩn hóa gói ngôn ngữ Anh–Việt trong XcodeGen và biên dịch song song các bộ kiểm thử trên CI.

## Feedback

Report reproducible bugs, including the iOS version, device model and reproduction steps, via [GitHub Issues](https://github.com/quangtruong2003/chatgpt-ios-wrapper/issues). Do not include credentials, cookies, session tokens or private conversations.

### Web interaction performance (v1.10.9)

The dock bridge reuses a connected composer owner and only rediscovers it after structural/visibility changes or invalid geometry. Both legacy and modern transcript markers are excluded from wrapper observer work; installation-banner subtree searches are batched and deferred during scrolling (bounded delay). Native hit testing rejects touches outside the toolbar rectangle before allocating a rounded path. No forced refresh-rate limit, global animation suppression, content removal, network blocking or private WebKit API is used. WebKit regression tests verify no document-wide composer scans during modern transcript updates and viewport events. Actual frame pacing, CPU and energy consumption require device profiling; ChatGPT page internals are not controlled by this wrapper.

### Composer interaction performance (v1.10.10)

The dock observer distinguishes editor identity changes from text/formatting edits; ordinary editing does not trigger a document-wide rediscovery. Geometry corrections wait for a 100 ms quiet viewport after genuine keyboard/resize changes, while WebKit's normal keyboard animation and typing remain immediate. Intermediate viewport measurements are not sent to native, preventing extra reserve-driven resize cycles. The focus guard is scoped to the editor of a specific composer-control tap, reuses the pointer decision for a following mouse event, and clears on unrelated or intentional editor touches. Other editors retain normal focus. No global CSS animation disabling, input throttling, keyboard replacement or forced refresh-rate limit. Actual input frame timing and energy gains need profiling on a physical iPhone.

### Scroll isolation (v1.10.11)

Restore and save transcript offsets only on /c/<id> and /g/<id>/c/<id> conversation routes. Other pages retain WebKit's scrolling and do not create session scroll-save timers. Removed the root UIRefreshControl and forced vertical bounce, retaining explicit toolbar reload, native keyboard scrolling and navigation gestures. Scoped focus interception to known composer selectors. Regression coverage includes non-chat route restoration, project chat persistence and actual simulator swipes in a nested directory/settings fixture. Physical-device testing of the live ChatGPT SPA remains necessary.

### Fluid motion, overflow-safe toolbar & reversed-timeline restoration (v1.11.0)

Session scroll persistence and restoration now support negative `scrollTop` coordinates used by ChatGPT's modern `column-reverse` timeline containers while immediately discarding mismatched legacy sign offsets. Toolbar action buttons scroll inside an overflow-aware container whenever custom configurations exceed 44 pt per control, keeping the mode/expand toggle pinned at the end. Native interactions—capsule expand/collapse, Floating ↔ Docked transitions, origin-anchored quick/clipboard popovers, rubber-banded edge dragging with velocity handoff, contextual icon cross-fades, and swipe-dismissible status banners—use critically damped springs with Reduced Motion and Reduced Transparency fallbacks. Downloads adds file-type iconography, swipe/context-menu deletion, and active-search presentation routing. Quick Camera encodes sRGB JPEG directly through a reusable `CIContext`, attachment bridges prefer native `Uint8Array.fromBase64` and auto-close opened portal menus, OAuth `onAuthPage` routing stays unified across JS and Swift, and XcodeGen bundles `en`/`vi` localizations directly.
