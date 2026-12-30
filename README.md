# Ameano — Real-Time Transcription (Cohere Transcribe 2.0 Nano)

[![Build & Test Ameano](https://github.com/chiraitori/cohere_rt_transcript/actions/workflows/build.yml/badge.svg)](https://github.com/chiraitori/cohere_rt_transcript/actions/workflows/build.yml)

Ứng dụng di động **Flutter (Android + iOS)** chuyển giọng nói thành văn bản theo thời gian thực với mô hình **Cohere Transcribe 2.0 Nano** (`cohere-transcribe-2.0-nano`, 450M tham số, Apache 2.0, hỗ trợ 14 ngôn ngữ bao gồm Tiếng Việt).

## Kiến trúc Hybrid

Vì `cohere-transcribe-2.0-nano` gốc là mô hình offline ASR (giới hạn ~35 s mỗi lượt), Ameano mô phỏng streaming thời gian thực bằng:
- Thu âm PCM 16 kHz mono qua `record`
- **Adaptive Energy VAD + Pre-roll 300 ms + Sliding Window** (`lib/core/audio/vad_segmenter.dart`)
- **LocalAgreement-2** ổn định từ ngữ theo thời gian thực (`lib/core/audio/local_agreement.dart`) — phần chữ đã xác nhận đứng yên, phần nháp cuối in nghiêng cho đến khi chốt câu
- **3 backend linh hoạt**:
  1. **On-device offline (`sherpa_onnx: ^2.0.4`)**: chạy trong **worker Isolate** riêng để không khựng UI; hỗ trợ chọn và tải độc lập **2 gói model** có resume HTTP Range & kiểm tra **SHA-256** (streamed, không tốn RAM):
     - **Nano 2.0 (int4 compact, mặc định)**: `douinc/cohere-transcribe-2.0-nano-sherpa-onnx-compact` (~458 MiB, 5 tệp, ghim commit `ce314e84b6375d25219ad377a70b16bfa87210be`, ~0.9 GB RAM).
     - **Full 2.0 (int8 · 2B)**: `sakurasui/cohere-transcribe-2.0-sherpa-onnx-int8` (2.00 GiB / 2.15 GB, 5 tệp, ghim commit `547f4f99834883cb3ce964a83d538ea476f5ccfb`, ~2.5 GB RAM — hợp máy flagship như **POCO F8 Pro / Snapdragon 8 Elite, RAM 12 GB+**).
  2. **Cohere API v2**: `POST https://api.cohere.com/v2/audio/transcriptions` (lưu API key mã hóa trong Keystore/Keychain via `flutter_secure_storage`, tự giữ khoảng hop >= 3.2 s để tránh chạm giới hạn 20 RPM của trial key).
  3. **Self-hosted OpenAI-compatible**: kết nối vLLM (`CohereLabs/cohere-transcribe-2.0-nano-vllm`), SGLang-Omni hoặc FastAPI wrapper qua `/audio/transcriptions` kèm nút **Kiểm tra kết nối**.

## Tính năng chính

- **Vừa ghi âm vừa transcribe & nghe lại ngay**: stream PCM 16 kHz mono thẳng ra tệp `.wav` (~1.9 MB/phút) song song với VAD/ASR, hiện **trình phát âm thanh ngay trên màn hình ghi âm** sau khi dừng (tua, chỉnh tốc độ `1×`–`2×`, nút **Xuất** `.wav`/`.txt`/`.srt`) và tự lưu kèm trong SQLite v2.
- **Cuộn tự do khi đang ghi âm**: đồng hồ chạy bằng `ValueNotifier` riêng (không rebuild danh sách 5 lần/giây); tự ngắt auto-scroll ngay khi bạn kéo lên đọc lại và hiện nút **Cuộn xuống**.
- **Tối ưu Qualcomm Snapdragon (KleidiAI int4)**: tự nhận diện SoC Qualcomm & topology nhân big.LITTLE / Oryon để chọn số luồng chỉ trên nhân hiệu năng (tránh nghẽn Barrier trên nhân tiết kiệm điện), sử dụng nhân **Arm KleidiAI NEON DotProd/I8MM** tích hợp sẵn trong `libonnxruntime.so`, kèm adaptive hop và tùy chọn **NNAPI (thử nghiệm)** tự lùi về CPU nếu driver không hỗ trợ.
- **Xiaomi Hyper Island (HyperOS 4 / Android 16–17 Live Updates)**: dùng Foreground Microphone Service + AOSP **Promoted Ongoing Notification** (`setRequestPromotedOngoing` + `setShortCriticalText`), hiển thị trực tiếp đồng hồ, phụ đề mới nhất và nút **Dừng** trên Hyper Island mà **không cần root hay APP_ID whitelist của Xiaomi**.
- **Ghi âm trực tiếp**: chọn nhanh engine, 14 ngôn ngữ + `Auto`, chế độ `Clean` (lọc từ đệm) / `Verbatim`, hiển thị waveform thời gian thực, đồng hồ, số từ, độ trễ (ms) & RTF.
- **Lịch sử cục bộ (SQLite)**: tự động lưu mọi phiên sau khi dừng ghi âm, tìm kiếm theo tiêu đề hoặc nội dung, vuốt xóa có **Hoàn tác** (giữ nguyên tệp `.wav` nếu bấm Hoàn tác).
- **Chi tiết & Xuất tệp**: phát lại ghi âm, đổi tên, sao chép từng đoạn hoặc toàn bộ, chia sẻ tệp `.txt`, `.srt` và `.wav`.
- **Cài đặt**: quản lý tải/xóa model On-device, bật/tắt tự tối ưu luồng CPU & chọn provider (`Tự động` / `CPU` / `NNAPI`), bật/tắt lưu `.wav`, kiểm tra & mở quyền **Hyper Island / Live Updates**, API keys, chỉnh VAD/hop và giao diện Tối / Sáng / Hệ thống.

## Lưu ý

- Trên **On-device (`sherpa-onnx`)**, bản export ONNX hiện yêu cầu mã ngôn ngữ cụ thể (chưa hỗ trợ `auto`). Khi người dùng chọn `Tự động`, app sẽ dùng **ngôn ngữ dự phòng** (mặc định Tiếng Việt `vi`).
- Với **tiếng Trung (`zh`) và tiếng Nhật (`ja`)**, văn bản được giữ ở vùng nháp cho đến khi kết thúc câu vì không phân tách từ bằng khoảng trắng.
- **Qualcomm Hexagon NPU (QNN HTP)**: bản `sherpa_onnx_android_arm64-2.0.4` prebuilt hiện chỉ đóng gói CPU KleidiAI int4 + NNAPI (chưa bật `-DSHERPA_ONNX_ENABLE_QNN=ON` và chưa có context binary QNN `.bin` biên dịch sẵn cho `cohere-transcribe-2.0-nano`).
- Bản build iOS cần chạy `pod install` và biên dịch/ký chứng chỉ bằng **Xcode trên macOS**.

## Chạy & Kiểm thử

```bash
flutter pub get
flutter analyze
flutter test

# Build Android APK (arm64)
flutter build apk --debug --target-platform android-arm64
```

## CI / CD (GitHub Actions & Codemagic)

- **GitHub Actions** ([.github/workflows/build.yml](.github/workflows/build.yml)) — kiểm tra code & build **Android**:
  - **Analyze & Test** (`ubuntu-latest`): `flutter analyze` + `flutter test`
  - **Build Android APK** (`ubuntu-latest`): xuất artifact `ameano-android-arm64-apk` (`Ameano-android-arm64.apk`)
  - **GitHub Release**: push tag dạng `v1.0.0` để tự động phát hành APK vào trang Releases.
- **Codemagic** ([codemagic.yaml](codemagic.yaml)) — build **iOS**:
  - Kết nối repo trên [codemagic.io](https://codemagic.io) và chọn project type `Flutter App (via codemagic.yaml)`.
  - Workflow `ios-unsigned` chạy trên `mac_mini_m2` (Flutter `3.50.0`, Xcode mới nhất), xuất artifact `Ameano-ios-unsigned.ipa` (cài qua Sideloadly / AltStore / TrollStore).
  - Nếu có Apple Developer account, thêm App Store Connect API key trong Codemagic để đổi sang `flutter build ipa` ký TestFlight/App Store.
