# 📔 Sổ Kỷ Niệm

<p align="center">
  <img alt="Next.js" src="https://img.shields.io/badge/Next.js-16.4.6-111111?logo=next.js&logoColor=white">
  <img alt="React" src="https://img.shields.io/badge/React-19.3-149eca?logo=react&logoColor=white">
  <img alt="TypeScript" src="https://img.shields.io/badge/TypeScript-5-3178c6?logo=typescript&logoColor=white">
  <img alt="Supabase" src="https://img.shields.io/badge/Supabase-Auth%20%26%20Database-3ecf8e?logo=supabase&logoColor=white">
  <img alt="Google Drive" src="https://img.shields.io/badge/Google%20Drive-API%20%26%20Picker-4285f4?logo=googledrive&logoColor=white">
  <img alt="Cloudflare Pages" src="https://img.shields.io/badge/Cloudflare-Pages-f38020?logo=cloudflare&logoColor=white">
</p>

Lưu ảnh và ghi chú theo ngày trong những cuốn sổ riêng tư, rồi mời người khác cùng xem hoặc viết thêm kỷ niệm.

## 📚 Mục lục

- [Giới thiệu](#giới-thiệu)
- [Tính năng](#tính-năng)
- [Công nghệ](#công-nghệ)
- [Chạy dự án trên máy](#chạy-dự-án-trên-máy)
- [Cấu hình Google Drive](#cấu-hình-google-drive)
- [Cấu hình Supabase](#cấu-hình-supabase)
- [Thiết kế và ảnh minh họa](#thiết-kế-và-ảnh-minh-họa)
- [Thách thức và hướng phát triển](#thách-thức-và-hướng-phát-triển)
- [Đóng góp](#đóng-góp)
- [Tham khảo](#tham-khảo)
- [Giấy phép](#giấy-phép)

## 💡 Giới thiệu

Sổ Kỷ Niệm là ứng dụng web tiếng Việt để ghi lại những ngày đáng nhớ bằng ảnh, ghi chú và sticker. Mỗi cuốn sổ thuộc về một chủ sở hữu. Chủ sổ có thể mời người khác tham gia bằng mã mời và cấp quyền chỉ xem hoặc chỉnh sửa. Người được mời chọn chấp nhận hoặc từ chối. Những cuốn sổ đã tham gia xuất hiện riêng trên giá sách của họ.

Giao diện lấy cảm hứng từ sổ lưu niệm. Người dùng mở một cuốn sổ, lật theo ngày, trang trí từng trang và xem ảnh lớn trong album. Ảnh có thể được chọn từ Google Drive hoặc tải từ thiết bị vào thư mục Drive đã liên kết.

## ✨ Tính năng

- 📔 Tạo nhiều sổ, sửa tên và mô tả, chọn bìa và xóa sổ.
- 📝 Thêm, sửa hoặc xóa ngày kỷ niệm cùng ghi chú và ảnh.
- 🧸 Chọn chủ đề, sticker, vị trí, kích thước và góc xoay cho từng ngày.
- 🖼️ Liên kết thư mục Google Drive, chọn ảnh trong đó hoặc tải ảnh từ thiết bị lên Drive.
- 👥 Mời thành viên bằng mã, chấp nhận hoặc từ chối lời mời, đổi quyền, gỡ thành viên hoặc rời sổ.
- 📖 Lật trang bằng điều khiển, thao tác chạm hoặc vuốt. Ảnh trong album giữ nguyên tỉ lệ để xem đầy đủ theo chiều dọc hoặc ngang.
- 🧪 Mở bản minh họa trên máy khi chưa cấu hình Supabase. Dữ liệu minh họa được lưu trong IndexedDB của trình duyệt đó và không đồng bộ với tài khoản trực tuyến.

## 🧰 Công nghệ

- **Next.js App Router**, **React** và **TypeScript** xây dựng ứng dụng web.
- **CSS** dựng giao diện quyển sổ, chuyển động lật trang và bố cục thích ứng với điện thoại.
- **Supabase Auth** xử lý tài khoản. **PostgreSQL** lưu sổ, thành viên và các ngày kỷ niệm. Chính sách bảo mật theo từng dòng giới hạn quyền truy cập.
- **Supabase Edge Function** kiểm tra quyền khi chuyển ảnh Google Drive đến người xem.
- **Google Drive API** và **Google Picker API** cho phép chọn thư mục, chọn ảnh và tải ảnh lên.
- **Cloudflare Pages** có thể lưu trữ bản web tĩnh được tạo trong thư mục `out`.

Các công nghệ này cho phép xây dựng trải nghiệm web tương tác, lưu dữ liệu trực tuyến có kiểm soát quyền và dùng Google Drive cho tệp ảnh.

## 🚀 Chạy dự án trên máy

### 📋 Yêu cầu

- Node.js 22 trở lên
- npm

### ⚙️ Cài đặt và khởi chạy

1. Sao chép kho mã về máy và mở terminal tại thư mục dự án.

   ```bash
   git clone https://github.com/duytienkaka/memory-book.git
   cd memory-book
   ```

2. Cài các gói phụ thuộc.

   ```bash
   npm ci
   ```

3. Khởi chạy máy chủ phát triển.

   ```bash
   npm run dev -- --hostname 127.0.0.1 --port 3107
   ```

4. Mở [http://127.0.0.1:3107](http://127.0.0.1:3107).

Khi chưa khai báo cấu hình Supabase, ứng dụng mở chế độ minh họa. Chế độ này hỗ trợ tạo sổ, ghi chú và thử lời mời bằng mã mẫu `MINHAN26`. Dữ liệu chỉ nằm trong trình duyệt hiện tại.

Kiểm tra kiểu TypeScript và tạo bản build bằng các lệnh sau.

```bash
npm run typecheck
npm run build
```

### 🔐 Biến môi trường

Sao chép `.env.example` thành `.env.local` khi cần cấu hình Google Drive hoặc Supabase.

```dotenv
NEXT_PUBLIC_GOOGLE_CLIENT_ID=
NEXT_PUBLIC_GOOGLE_PICKER_KEY=
NEXT_PUBLIC_SUPABASE_URL=
NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=
```

Không đưa khóa bí mật phía máy chủ vào biến `NEXT_PUBLIC_*` hoặc commit tệp `.env.local`.

## ☁️ Cấu hình Google Drive

Để dùng Google Drive trong bản chạy trên máy:

1. Tạo dự án trên [Google Cloud Console](https://console.cloud.google.com/), bật Google Drive API và Google Picker API.
2. Cấu hình Google Auth Platform. Khi ứng dụng ở chế độ thử nghiệm External, thêm tài khoản Google cần thử vào danh sách người thử nghiệm. Phạm vi Drive dùng trong ứng dụng là `https://www.googleapis.com/auth/drive.file`.
3. Tạo OAuth Client ID loại Web application, thêm `http://127.0.0.1:3107` vào JavaScript origins.
4. Tạo API key cho Picker API và giới hạn website ở `http://127.0.0.1:3107/*`.
5. Điền Client ID vào `NEXT_PUBLIC_GOOGLE_CLIENT_ID` và API key vào `NEXT_PUBLIC_GOOGLE_PICKER_KEY`, rồi khởi động lại máy chủ phát triển.

Trong bản trực tuyến, chủ sổ mở **Tùy chọn sổ → Thư mục lưu ảnh**, kết nối Google Drive rồi chọn hoặc tạo một thư mục thuộc Drive của mình. Ảnh mới từ web và Android được lưu ở đó. Thành viên có quyền sửa có thể tải ảnh từ máy mà không cần kết nối Drive riêng. Nếu nhập ảnh có sẵn từ Drive trên web, ảnh được sao chép vào thư mục của sổ. Ảnh cũ vẫn dùng kết nối Drive ban đầu. Mỗi lần chọn trên web tối đa 12 ảnh, mỗi ảnh tối đa 25 MB. Bản dùng thử trên máy lưu lựa chọn thư mục trong trình duyệt.

## 🗄️ Cấu hình Supabase

Để chạy dịch vụ trực tuyến với tài khoản thật:

1. Tạo dự án Supabase và chạy các tệp trong `supabase/migrations` theo thứ tự tên.
2. Thêm URL dự án và publishable key vào `.env.local`:
   - `NEXT_PUBLIC_SUPABASE_URL`
   - `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`
3. Trong Authentication, đặt Site URL và Redirect URLs cho địa chỉ phát triển và địa chỉ triển khai.
4. Cấu hình secrets cho Edge Function `drive`: `APP_ORIGIN`, `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` và `DRIVE_KEY`. Giữ ổn định `DRIVE_KEY`, vì khóa này dùng mã hóa refresh token. Không ghi các giá trị bí mật vào README hoặc kho mã.
5. Triển khai Edge Function bằng Supabase CLI:

   ```bash
   supabase functions deploy drive --project-ref PROJECT_REF --no-verify-jwt
   ```

6. Chạy `npm run build`. Khi triển khai bản tĩnh lên Cloudflare Pages, dùng thư mục đầu ra `out` và khai báo các biến môi trường công khai trong phần cấu hình build.

Sau khi cấu hình, thử đăng nhập, tạo sổ, thêm ảnh và kiểm tra quyền xem/chỉnh sửa bằng các tài khoản riêng. SMTP mặc định của Supabase có giới hạn gửi email cho một số địa chỉ. Cần cấu hình SMTP riêng nếu muốn gửi thư xác thực rộng hơn.

## 🎨 Thiết kế và ảnh minh họa

Trang chính mô phỏng phòng đọc hoạt hình với tủ sách và sổ có thể kéo ra mở. Bên trong là trang giấy ghi chú, ảnh, sticker và chuyển động lật trang. Các tệp ảnh minh họa ban đầu được lưu trong `public/demo`. Phong cảnh phòng đọc được lưu ở `public/reading-landscape.webp`; hình nền sticker nằm trong `public/wallpaper`.

## 🧭 Thách thức và hướng phát triển

Một thách thức chính là giữ trải nghiệm album và hiệu ứng lật trang mượt trên màn hình nhỏ trong khi ảnh có nhiều tỷ lệ khác nhau. Ứng dụng xử lý ảnh theo khung hiển thị, giữ nguyên tỷ lệ trong album và hỗ trợ chạm, vuốt cùng điều khiển bàn phím.

Hướng phát triển tiếp theo có thể gồm ứng dụng di động, chụp ảnh trực tiếp vào dòng thời gian, tùy chọn xuất hoặc sao lưu sổ, và thêm kiểm thử tự động cho luồng Google Drive cùng quyền thành viên.

## 🤝 Đóng góp

Hiện kho mã chưa có quy trình đóng góp riêng. Nếu muốn đề xuất thay đổi, hãy mở issue để mô tả mục tiêu và phạm vi, sau đó gửi pull request kèm hướng dẫn kiểm tra. Không gửi thông tin đăng nhập, khóa API hoặc dữ liệu riêng tư trong issue hay pull request.

## 🔗 Tham khảo

- [Next.js](https://nextjs.org/docs)
- [Supabase](https://supabase.com/docs)
- [Google Drive API](https://developers.google.com/drive/api/guides/about-sdk)
- [Google Picker API](https://developers.google.com/picker)
- [Cloudflare Pages](https://developers.cloudflare.com/pages/)

## 📄 Giấy phép

Kho mã hiện chưa có tệp giấy phép. Vui lòng liên hệ chủ dự án trước khi sử dụng lại hoặc phân phối mã nguồn.
