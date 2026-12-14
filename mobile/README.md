# Sổ Kỷ Niệm Mobile

Ứng dụng Expo cho Android và iOS, ưu tiên mở camera, chụp nhanh và chọn cuốn sổ cần lưu ảnh.

## Chạy trên điện thoại

1. Cài Node.js 22 trở lên và Expo Go trên điện thoại.
2. Sao chép `.env.example` thành `.env.local`, điền URL Supabase và publishable key của dự án. Thêm `sokyniem://auth/callback` vào danh sách redirect URL của Supabase Auth.
3. Trong thư mục `mobile`, chạy `npm ci` rồi `npx expo start`.
4. Quét QR trong terminal bằng Expo Go. Camera và quét lời mời cần thử trên điện thoại thật.

Đăng nhập dùng Google OAuth của Supabase. Các sổ và quyền thành viên được tải từ Supabase. Lời mời có thể nhập mã hoặc quét QR.

## Ảnh và Google Drive

Ảnh chụp hiện được sao chép vào bộ nhớ riêng của app và giữ trong hàng đợi cục bộ cùng cuốn sổ/ngày chụp. **Bản mobile hiện chưa liên kết thư mục Drive và chưa tải ảnh lên Drive**; phần kết nối Drive của website dùng Google Picker và lưu thư mục trong trình duyệt, nên cần một luồng OAuth/chọn thư mục riêng cho native app trước khi có thể đồng bộ an toàn. Nút camera hiển thị ảnh đang chờ đồng bộ để không nhầm là ảnh đã tải lên.

## Cập nhật từ GitHub Release

Khi GitHub Release được publish, `/.github/workflows/mobile-apk-release.yml` tạo APK Android và đính kèm vào Release; `/.github/workflows/mobile-release-update.yml` phát hành JavaScript update lên Expo EAS. Trước khi dùng:

1. Tạo project EAS trong `mobile` bằng `npx eas-cli init` và tạo build Android/iOS có channel `production` (`npx eas-cli build --profile production --platform all`).
2. Trong GitHub repository, thêm Actions secret `EAS_ACCESS_TOKEN` và repository variables `EXPO_PUBLIC_EAS_PROJECT_ID`, `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`.
3. Tạo GitHub Release sau khi cập nhật mã. Workflow sẽ đính kèm APK; điện thoại đã cài app sẽ nhận OTA update tương thích khi mở app có internet.

OTA chỉ áp dụng thay đổi JavaScript/assets tương thích với binary đã cài. Khi đổi native permissions, plugin hoặc thư viện native, cần tạo và cài build mới.
