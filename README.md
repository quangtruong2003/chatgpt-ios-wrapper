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
- **Session restoration:** remembers the last ChatGPT route and attempts to restore scroll position following a WebKit process termination or cold launch.
- **App promotion filtering:** attempts to hide banners linking to the ChatGPT App Store listing, without blocking other website content.
- **Native gestures:** back/forward navigation and interactive keyboard dismissal.
- **Responsive loading:** a delayed, unobtrusive progress strip for real page navigation; no loading overlay during normal chat streaming.
- **Optimized page integration:** passive scroll tracking and bounded, incremental promotion-banner inspection instead of a full DOM scan on each content update.
- **Recovery UI:** native retry and home actions after a navigation failure; bounded automatic recovery after repeated WebKit process termination.
- **Native downloads:** direct file links (including GitHub release assets) use WKDownload rather than Safari Sheet. Download progress and completion appear in a compact banner with an action to cancel active downloads; Open presents the iOS share sheet. Completed files are stored in Files → On My iPhone → ChatGPT Web → Downloads. Unknown links remain normal browser links.
- **Native in-app link browser:** ordinary HTTP/HTTPS links open in Apple's `SFSafariViewController` bottom sheet.
- **Native external links:** trusted taps on external HTTP/HTTPS anchors and user-initiated `window.open` requests are routed to `SFSafariViewController`; file links keep native download routing. Authentication sessions are not used for ordinary browsing.
- **Native image preview:** eligible conversation images open in Apple's Quick Look viewer, preserving available image bytes and native zoom/share UI. Images that cannot be fetched safely (including CORS-restricted or oversized images) fall back to the site's preview when available.
- **Native sharing and clipboard:** the ChatGPT Web Share API is bridged to `UIActivityViewController`; clipboard writes are bridged to `UIPasteboard`. The share sheet uses an iPad popover anchor when needed.
- **External navigation:** `mailto:` and `tel:` links use their native iOS handlers; untrusted embedded frames remain isolated.
- **Pull to refresh:** native refresh control with light haptic feedback.
- **Network awareness:** a compact offline banner with a retry action.
- **Continuous position saving:** a throttled WebKit-to-native bridge stores only the scroll position and route, not chat text.
- **Voice permissions:** request microphone access once on launch if undecided; reuse iOS authorization for trusted HTTPS ChatGPT/OpenAI media capture, with camera access requested only when used. File/photo pickers stay under iOS control.
- **Composer focus protection:** taps on nearby composer action buttons suppress unintended editor focus, while intentional text editing is preserved.
- **Haptic feedback:** light native feedback on trusted interactive web taps.
- **Floating toolbar:** six compact vertical actions (reload, paste, screenshot, back, forward, quick camera), plus a dedicated expand/collapse button. Native UIKit buttons use touch-up activation and a cancelling pan recognizer. A single UIKit container holds the persistent WKWebView and the capsule as sibling views, with direct touch routing outside the capsule and no separate full-screen SwiftUI overlay. Position and expansion persist. Paste reads the iOS item providers only on demand, inserts text via paste/editing events and passes supported file bytes to the composer as File objects. Limits: 16 MiB total files, 1 MB text, 12 items. Unsupported attachments may require the site's attachment menu. No automatic submission. While pasting, the toolbar disables repeat taps and displays an hourglass. Screenshot captures visible WebView content then presents native sharing.
- **Toolbar layouts:** press and hold the expand/collapse control to choose Floating or Docked. The dock reserves native space below the WebView, respects the keyboard and safe area, and replaces collapse with a composer visibility toggle. Press and hold the same control to switch back; the layout is saved. Hiding the composer preserves its DOM and draft; paste or a successful camera capture reveals it for attachment review.
- **Multi-lens Quick Camera (v1.8.0):** starts at 1× using a persistent virtual rear-camera input. Hardware-managed optical switching uses native focal-length detents without rebuilding the capture graph. Restricted switching and an empty supported fallback subset prevent opportunistic digital crop when a longer optical lens is available; very close subjects or dim scenes may require zooming back. The preview has no status text, only an accessible X control; sliding sideways arms cancellation, sliding back disarms it, and release commits the action. The latest fresh preview frame is frozen on release. Normal capture prefers 4K at up to 30 fps; low-power or elevated thermal state favors 1080p, with a supported reduced frame rate selected dynamically. The GPU encoding context exists only during capture.
- **Power-aware rendering:** a static toolbar material avoids continuous backdrop blur over scrolling content. The preview hides only the WebView compositing layer, not its live page or responder state. Composer and promotion-banner observers filter unrelated streaming mutations; duplicate touch processing and unnecessary scroll-position writes are reduced. These optimizations do not block streaming, microphone or network requests.
- **Accessible native interactions:** toolbar actions expose stable VoiceOver labels and custom actions for clipboard selection and camera preview/capture/zoom. Picker sizing follows Dynamic Type, interactive targets meet the 44 pt expectation where the viewport permits, and transient panels use reduced-motion alternatives.
- **Localized native UI:** Vietnamese and English strings follow the device language.
- **Privacy manifest:** declares the app's UserDefaults access reason and no app-level tracking or collected data.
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

Alternatively, run the **Build iOS IPA** workflow in [GitHub Actions](https://github.com/quangtruong2003/chatgpt-ios-wrapper/actions/workflows/build.yml). The workflow builds, packages and checks an unsigned IPA on a macOS runner. The iOS Simulator starts before independent checks and release compilation, so boot can overlap that work. Simulator tests are built once and run with `test-without-building`. Only Xcode SDK module caches are restored across runs, keyed by OS image, architecture and Xcode/SDK versions; no packaged apps, simulator user data or test results are cached. Every run still executes all regression tests and the iOS UI test before uploading the IPA. Compare step durations and cache-hit logs in subsequent runs to measure the actual improvement.

### Release gate

For release changes, dispatch `gh workflow run build.yml --ref main -f publish=true`, then watch the exact run to completion with `gh run watch RUN_ID --exit-status`. If CI fails, inspect the failed logs and diagnostics, fix the underlying error, run local regressions, push and dispatch again. Never remove a failing functional assertion to get a green build. The publish job runs only after all checks succeed, verifies the artifact digest, publishes a new immutable version and verifies the public IPA download. Do not report the release as finished until the entire workflow succeeds and the download is verified. Normal test-only dispatches do not publish.

## Privacy and limitations

The wrapper connects directly to ChatGPT and does not add its own analytics or remote storage. WebKit handles website session data locally. ChatGPT's own data processing is governed by OpenAI's policies.

iOS can terminate suspended apps or WebKit content processes. The wrapper cannot guarantee that RAM, drafts, exact scroll positions or ongoing requests survive termination. Banner filtering is best-effort and can stop working when the website changes. Login, voice, uploads and other website features may differ from Safari or the official app.

The source is publicly viewable. No software license has been selected yet. ChatGPT and related marks belong to their respective owners; this repository does not grant trademark rights.

## Tiếng Việt

ChatGPT iOS Wrapper là ứng dụng WebView không chính thức cho iPhone/iPad, giúp mở ChatGPT toàn màn hình không có thanh công cụ Safari. Bản đang phát triển từ **v1.6.0** hỗ trợ cụm camera sau đa ống kính nếu thiết bị có, khởi đầu tại 1×, thu nhỏ tới góc siêu rộng và phóng tới các mức thiết bị hỗ trợ (zoom số giới hạn 12×, hoặc cao hơn nếu cần tới ống kính vật lý). Hướng vuốt thích ứng theo vị trí toolbar, có nút Hủy hiện rõ và rê ngang để hủy; thả lấy frame mới nhất. Giữ icon đổi chế độ để chọn toolbar nổi hoặc cố định dưới ô nhập. Chế độ cố định có nút ẩn/hiện ô nhập không xóa bản nháp; chế độ toolbar được lưu. Paste hoặc chụp ảnh thành công sẽ hiện lại ô nhập để kiểm tra tệp đính kèm. Nhấn giữ Paste mở danh sách các mục hiện tại của UIPasteboard với preview chữ/thumbnail, rê vào mục rồi thả để dán riêng; thả ngoài menu để hủy. Chạm thường vẫn dán tất cả. Không lưu lịch sử clipboard, không theo dõi ngầm. Kế thừa v1.5.5: tối ưu phản hồi UI: toolbar chỉ cập nhật khi trạng thái đổi, kéo chỉ đổi tọa độ capsule, giảm thông báo tiến độ tải xuống và scroll, giải mã file theo chunk có yield, mã hóa Base64/PNG ngoài main thread, khởi tạo CIContext ngoài main thread, xin quyền microphone khi dùng và giải phóng camera nhàn rỗi khi iOS báo thiếu bộ nhớ. Không giảm chất lượng ảnh hoặc bỏ giới hạn an toàn. Log Performance chỉ ghi thời lượng bridge và snapshot theo ms, không ghi nội dung. Kế thừa v1.5.4: bổ sung Forward và Quick Camera lấy frame video mới nhất ngay khi thả, thay vì yêu cầu phơi sáng mới. Ưu tiên video 4K nếu hỗ trợ, fallback Full HD, JPEG tối đa 2560 px; không giữ lại frame sau khi hủy/chụp. Kế thừa v1.5.3: cải thiện bridge Quick Camera/Paste trên chat mới và chat cũ: nhận diện composer hiển thị, chờ mount, nhận diện nút + theo id/testid, xử lý remount cùng route và portal input, chuẩn hóa route và giữ nguyên draft. Kế thừa v1.5.2: tối ưu thời gian mở camera: tái sử dụng capture session đã cấu hình nhưng đã dừng, gắn preview trước khi startRunning, giảm ngưỡng giữ xuống 100 ms. Không giữ camera hoạt động ngoài thao tác giữ/chụp. Log QuickCamera chỉ ghi thời gian khởi động, không ghi nội dung ảnh. Kế thừa v1.5.1: nâng cấp Quick Camera: chờ preview thật, lấy nét/phơi sáng/cân bằng trắng tự động, JPEG chuẩn hóa hướng và loại bỏ metadata gốc, tối đa 2560 px cạnh dài, xử lý session bị gián đoạn và ngăn chạm xuyên preview. Không ghi ảnh vào thư viện, không sửa clipboard, không tự gửi. Lần đầu cần cấp quyền camera; nếu thả trước khi camera sẵn sàng thì hủy thao tác. Giữ nguyên Silent Paste.

## Feedback

Report reproducible bugs, including the iOS version, device model and reproduction steps, via [GitHub Issues](https://github.com/quangtruong2003/chatgpt-ios-wrapper/issues). Do not include credentials, cookies, session tokens or private conversations.
