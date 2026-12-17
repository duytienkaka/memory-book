# Sổ Kỷ Niệm — Flutter

Ứng dụng Flutter cho Android và iOS, ưu tiên camera để chụp nhanh vào cuốn sổ đã chọn.

## Chạy app

Cần Flutter stable, Dart SDK đi kèm Flutter và Android Studio/Android SDK để chạy Android. Sao chép `secrets.example.json` thành `secrets.json`, rồi điền URL Supabase và publishable key. Chạy:

```powershell
flutter pub get
flutter run --dart-define-from-file=secrets.json
```

Đăng nhập sử dụng Google OAuth qua Supabase với deep link `sokyniem://auth/callback`. App mở thẳng camera, hỗ trợ tạo sổ, nhập mã và quét QR lời mời. Sau khi chụp, chọn sổ để lưu vào ngày chụp. App đưa sổ dùng gần nhất lên đầu và tiếp tục cho chụp trong lúc gửi ảnh. Sổ chỉ có quyền xem không thể nhận ảnh mới.

Mục **Cài đặt** hiển thị tài khoản, phiên bản ứng dụng, cho kiểm tra bản cập nhật và đăng xuất. Trên Android, bản mới được tải ngay trong app rồi chuyển sang trình cài đặt của hệ thống; Android vẫn yêu cầu xác nhận cài đặt và có thể yêu cầu bật quyền cài ứng dụng từ nguồn này.

## Ảnh và Google Drive

Sau khi đăng nhập Google và cấp quyền Drive, app tự tạo thư mục **Sổ Kỷ Niệm**. Cuốn sổ mới có thư mục con mang tên do chủ sổ đặt. Có thể cấp lại quyền trong **Cài đặt → Cấp quyền Google Drive**. App giữ nguyên thư mục đã liên kết và ảnh cũ. Thành viên có quyền sửa vẫn góp ảnh vào Drive của chủ sổ mà không cần cấp quyền Drive riêng. Ảnh gửi lỗi ở lại hàng đợi trên thiết bị để thử lại.

## GitHub Release APK

Workflow `.github/workflows/flutter-apk-release.yml` tạo GitHub Release và đính kèm APK Android khi push tag có dạng `android-vX.Y.Z`. Các Actions variables `SUPABASE_URL` và `SUPABASE_PUBLISHABLE_KEY` đã được cấu hình trong repository. Khi mở app, app tự kiểm tra GitHub Releases; nếu có phiên bản mới sẽ hiện nút tải APK.

Các APK phát hành từ v1.0.5 dùng cùng khóa ký qua GitHub Actions secrets `ANDROID_RELEASE_KEYSTORE_BASE64` và `ANDROID_RELEASE_KEYSTORE_PASSWORD`. APK từ v1.0.4 trở về trước dùng khóa tạm, nên Android không cài đè v1.0.5 lên các bản đó. Gỡ app sẽ xóa ảnh còn trong hàng đợi trên thiết bị.

Flutter phát hành binary mới thay vì JavaScript OTA. Khi có release Android mới, app có thể thông báo và mở trang tải APK; người dùng xác nhận cài đặt Android.

## iPhone

`ios/Runner.xcworkspace` là dự án iOS. Build iOS cần macOS/Xcode hoặc dịch vụ build cloud. Cài cho mục đích cá nhân có thể dùng Apple Account miễn phí trong Xcode (profile thiết bị hết hạn sau 7 ngày); TestFlight/App Store cần Apple Developer Program.
