# Sổ Kỷ Niệm — Flutter

Ứng dụng Flutter cho Android và iOS, ưu tiên camera để chụp nhanh vào cuốn sổ đã chọn.

## Chạy app

Cần Flutter stable, Dart SDK đi kèm Flutter và Android Studio/Android SDK để chạy Android. Sao chép `secrets.example.json` thành `secrets.json`, rồi điền URL Supabase và publishable key. Chạy:

```powershell
flutter pub get
flutter run --dart-define-from-file=secrets.json
```

Đăng nhập sử dụng Google OAuth qua Supabase với deep link `sokyniem://auth/callback`. App tải sổ và quyền thành viên từ Supabase, cho nhập mã hoặc quét QR lời mời. Có thể tạo sổ mới ngay trên điện thoại. Cần chọn sổ trước khi chụp; ảnh được gắn với ngày chụp tại thời điểm hiện tại. Sổ chỉ có quyền xem không thể nhận ảnh mới.

Mục **Cài đặt** hiển thị tài khoản, phiên bản ứng dụng, cho kiểm tra bản cập nhật và đăng xuất. Trên Android, bản mới được tải ngay trong app rồi chuyển sang trình cài đặt của hệ thống; Android vẫn yêu cầu xác nhận cài đặt và có thể yêu cầu bật quyền cài ứng dụng từ nguồn này.

## Ảnh và Google Drive

Chủ sổ đặt thư mục trên web tại **Tùy chọn sổ → Thư mục lưu ảnh**. Trên Android, chụp hoặc chọn ảnh từ thư viện rồi chọn sổ. App lưu ảnh vào thư mục Drive của chủ sổ và thêm vào trang của ngày hiện tại theo giờ điện thoại. Thành viên có quyền sửa không cần kết nối Drive riêng. Ảnh gửi lỗi vẫn ở hàng đợi trên thiết bị để thử lại.

## GitHub Release APK

Workflow `.github/workflows/flutter-apk-release.yml` tạo GitHub Release và đính kèm APK Android khi push tag có dạng `android-vX.Y.Z`. Các Actions variables `SUPABASE_URL` và `SUPABASE_PUBLISHABLE_KEY` đã được cấu hình trong repository. Khi mở app, app tự kiểm tra GitHub Releases; nếu có phiên bản mới sẽ hiện nút tải APK.

APK dùng debug signing để cài thử qua sideload. Trước khi phát hành công khai/Play Store, cần tạo và lưu keystore ký release ổn định trong GitHub Actions secrets.

Flutter phát hành binary mới thay vì JavaScript OTA. Khi có release Android mới, app có thể thông báo và mở trang tải APK; người dùng xác nhận cài đặt Android.

## iPhone

`ios/Runner.xcworkspace` là dự án iOS. Build iOS cần macOS/Xcode hoặc dịch vụ build cloud. Cài cho mục đích cá nhân có thể dùng Apple Account miễn phí trong Xcode (profile thiết bị hết hạn sau 7 ngày); TestFlight/App Store cần Apple Developer Program.
