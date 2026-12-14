# Sổ Kỷ Niệm — Flutter

Ứng dụng Flutter cho Android và iOS, ưu tiên camera để chụp nhanh, chọn cuốn sổ, và giữ ảnh trong hàng đợi riêng trên điện thoại.

## Chạy app

Cần Flutter stable, Dart SDK đi kèm Flutter và Android Studio/Android SDK để chạy Android. Sao chép `secrets.example.json` thành `secrets.json`, rồi điền URL Supabase và publishable key. Chạy:

```powershell
flutter pub get
flutter run --dart-define-from-file=secrets.json
```

Đăng nhập sử dụng Google OAuth qua Supabase với deep link `sokyniem://auth/callback`. App tải sổ và quyền thành viên từ Supabase, cho nhập mã hoặc quét QR lời mời.

## Ảnh và Google Drive

Ảnh chụp hoặc chọn từ thư viện hiện được sao chép vào vùng lưu trữ riêng của app và gắn với sổ/ngày chụp. **Bản Flutter chưa liên kết Drive và chưa tải ảnh lên Drive**; luồng OAuth và chọn thư mục Google Drive trên mobile cần được tích hợp riêng.

## GitHub Release APK

Workflow `.github/workflows/flutter-apk-release.yml` tạo APK Android rồi đính kèm vào GitHub Release khi release được publish. Trong GitHub repository, thêm Actions variables `SUPABASE_URL` và `SUPABASE_PUBLISHABLE_KEY`. Sau đó publish một GitHub Release để workflow chạy. Khi mở app, app tự kiểm tra GitHub Releases; nếu có phiên bản mới sẽ hiện nút tải APK.

APK dùng debug signing để cài thử qua sideload. Trước khi phát hành công khai/Play Store, cần tạo và lưu keystore ký release ổn định trong GitHub Actions secrets.

Flutter phát hành binary mới thay vì JavaScript OTA. Khi có release Android mới, app có thể thông báo và mở trang tải APK; người dùng xác nhận cài đặt Android.

## iPhone

`ios/Runner.xcworkspace` là dự án iOS. Build iOS cần macOS/Xcode hoặc dịch vụ build cloud. Cài cho mục đích cá nhân có thể dùng Apple Account miễn phí trong Xcode (profile thiết bị hết hạn sau 7 ngày); TestFlight/App Store cần Apple Developer Program.
