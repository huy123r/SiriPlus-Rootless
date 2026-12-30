# SiriPlus (Rootless) — Reconstructed & Upgraded Free AI Edition (v1.2)

Dự án mã nguồn hoàn chỉnh được dịch ngược 100% từ gói `vn.bvn.siriplus_1.1_iphoneos-arm64.deb` (tác giả gốc: **Uckermark**) và nâng cấp hỗ trợ đầy đủ các **API AI miễn phí 2026** không cần thẻ thanh toán.

## 1. Kiến trúc dự án (Theos Orion + Comet Rootless)

- **`Sources/SiriPlus/`** (`SiriPlus.dylib` — hook `com.apple.springboard`):
  - `Tweak.x.swift`: Hook 4 phương thức `AFConnection` (`_tellSpeechDelegateSpeechRecognized:`, `_handleCommand:reply:`, `_invokeRequestTimeoutForReason:`, `startRequestWithText:`), chèn phản hồi AI qua `SAUIAddViews` + `SAUIAssistantUtteranceView` và hỗ trợ gọi 6 công cụ thiết bị.
  - `Gemini.swift`: Client Google Gemini API (`v1beta`), hỗ trợ chọn model động, lọc phần `thought` của Gemini 2.5/3.x, tự cắt ngữ cảnh theo `contextLength` và xử lý schema tool không tham số (`sys_info`).
  - `ChatGPT.swift`: Client chuẩn OpenAI-compatible hợp nhất cho **Groq**, **OpenRouter**, **OpenAI ChatGPT**, và **Custom Base URL** (Cerebras, Mistral, DeepSeek, Ollama...), tự ước lượng token nếu provider bỏ trống `usage` và xoá sạch `chat` + `tokens` khi reset.
  - `Managed.swift`: Giữ nguyên 100% client `ManagedAPI` gốc (`siriplus.uckermark.dev`).
  - `Functions.swift`: Đầy đủ 6 công cụ gốc (`send_mail`, `sys_info`, `add_calendar` tương thích cả iOS 14–16 và iOS 17+, `get_contacts` dùng Jaro-Winkler > 0.85, `call`, `open_maps`).
- **`SiriPlusPrefs/`** (`SiriPlusPrefs.bundle` — Comet SwiftUI, tương thích iOS 14.0+):
  - Giao diện Settings giữ nguyên thiết kế card gốc + bổ sung chọn Provider miễn phí, menu Presets, ô nhập trực tiếp `Model ID` (để tự đổi tên model mới về sau mà không cần build lại tweak) và `Custom Base URL`.
- **`SiriPlusCC/`** (`SiriPlusCC.bundle` — Control Center toggle):
  - Bật/tắt nhanh `SiriPlus` ngay trong Trung tâm điều khiển với icon `brain.head.profile`.

## 2. Các Model AI Miễn Phí (2026) được tích hợp sẵn

| Provider | Lấy API Key miễn phí | Model mặc định | Ghi chú |
| :--- | :--- | :--- | :--- |
| **Gemini (Free)** | https://aistudio.google.com/apikey | `gemini-3.5-flash-lite` | Không cần thẻ; còn có `gemini-3.6-flash`, `gemini-3.8-flash`, `gemini-helium`, `gemini-4-hydrogen` |
| **Groq (Free)** | https://console.groq.com/keys | `llama-3.3-70b-versatile` | Phản hồi cực nhanh; còn có `llama-3.1-8b-instant`, `openai/gpt-oss-120b`, `openai/gpt-oss-20b`, `qwen/qwen3.8-27b` |
| **OpenRouter (Free)** | https://openrouter.ai/keys | `openrouter/free` | Tự động định tuyến tới model free đang sống — **không bao giờ bị lỗi 404 khi model free đổi tên** |
| **Custom OpenAI API** | Tuỳ provider | Tự nhập | Dùng được Cerebras (`https://api.cerebras.ai/v1`), Mistral, DeepSeek, GitHub Models, Ollama... |
| **ChatGPT (OpenAI)** | https://platform.openai.com | `gpt-4o-mini` | Trả phí; còn có `gpt-4.1-mini`, `gpt-4.1-nano`, `gpt-4o` |

> **Mẹo chống lỗi model về lâu dài:** Ngay dưới nút **Presets** luôn có ô text **Model ID** cho phép gõ/dán bất kỳ tên model mới nào trực tiếp trong Cài đặt iPhone mà không phải biên dịch lại `.deb`.

## 3. Cách build ra file `.deb` (Rootless)

### Cách 1: Build tự động miễn phí bằng GitHub Actions (không cần máy Mac)
1. Tạo 1 repository mới trên GitHub và đẩy toàn bộ thư mục `SiriPlus/` này lên nhánh `main`.
2. Mở tab **Actions** → chạy workflow **Build SiriPlus (Rootless)**.
3. Sau ~3–5 phút, tải file `.deb` trong mục **Artifacts** (`SiriPlus-Rootless-deb`) và cài qua Sileo / Zebra / Filza (cần cài sẵn `Orion Runtime` và `Comet` từ Chariz/Havoc).

### Cách 2: Build trực tiếp trên macOS có Theos + Orion + Comet
```bash
cd SiriPlus
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
```
File `.deb` đầu ra nằm trong `packages/`.
