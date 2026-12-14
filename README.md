# Sổ Kỷ Niệm

Web tiếng Việt lưu ảnh và ghi chú theo ngày. Mỗi cuốn sổ thuộc một tài khoản. Người nhận mã thấy tên sổ, người mời và quyền truy cập trước khi quyết định. Khi chấp nhận, sổ xuất hiện trong mục **Sổ tham gia** của họ.

## Chạy trên máy

Cần Node.js 22 LTS trở lên và npm. Mở PowerShell trong thư mục dự án.

    npm ci
    npm run dev -- --hostname 127.0.0.1 --port 3107

Mở http://127.0.0.1:3107. Khi chưa đặt biến môi trường Supabase, web tự mở bản minh họa. Có thể tạo sổ, thêm ghi chú và thử **Nhập mã mời** bằng mã **MINHAN26**. Bản minh họa lưu dữ liệu vào IndexedDB của trình duyệt hiện tại. Các sổ tạo tại đây không tự đồng bộ sang tài khoản Supabase.

Chọn biểu tượng bút ở cạnh ngày để sửa ghi chú, thêm ảnh hoặc gỡ ảnh khỏi trang. Khi gỡ ảnh, bản gốc vẫn nằm trong Drive hoặc kho cũ.

## Công nghệ

- Next.js App Router, React và TypeScript cùng bộ phiên bản với web Hồ sơ năng lực. Giao diện dùng CSS để dựng cuốn sổ và hiệu ứng lật.
- Supabase Auth cho tài khoản, PostgreSQL với chính sách theo từng dòng cho sổ và thành viên, Edge Function drive kiểm tra quyền trước khi chuyển ảnh từ Drive cho người xem. Ảnh cũ vẫn được đọc từ Storage hoặc IndexedDB.
- Khi build, Next.js xuất web tĩnh vào thư mục out. Có thể đưa thư mục đó lên Cloudflare Pages. Đặt các biến NEXT_PUBLIC trong môi trường build.

## Kết nối Google Drive trên máy

1. Trong https://console.cloud.google.com/ tạo dự án riêng, dùng Standard miễn phí, bỏ qua thiết lập thanh toán. Bật Google Drive API và Google Picker API.
2. Vào Google Auth Platform, cấu hình tên ứng dụng, email hỗ trợ và Audience. Khi thử nghiệm External, thêm tài khoản thử vào Test users. Trong Data Access chọn https://www.googleapis.com/auth/drive.file.
3. Tạo OAuth client loại Web application, thêm http://127.0.0.1:3107 vào Authorized JavaScript origins. Tạo API key trong cùng dự án, giới hạn Websites là http://127.0.0.1:3107/* và API là Google Picker API.
4. Sao chép .env.example thành .env.local nếu chưa có. Nhập OAuth Client ID vào NEXT_PUBLIC_GOOGLE_CLIENT_ID và API key vào NEXT_PUBLIC_GOOGLE_PICKER_KEY. Bản trên máy chỉ cần hai giá trị này. Khởi động lại npm run dev theo lệnh trên.
5. Mở Thêm kỷ niệm hoặc Sửa ngày này, kết nối Google, chọn thư mục rồi chọn ảnh trong đó hoặc tải tệp từ máy. Tệp mới được đưa nguyên bản vào thư mục đã chọn khi bấm lưu. Mỗi lần tối đa 12 ảnh, mỗi tệp từ máy tối đa 25 MB. Khi thử lại sau lỗi, giữ nguyên tệp đã chọn để dùng lại ID tải lên. Nếu đóng cửa sổ khi tải dở, có thể chọn lại các ảnh đã lên Drive qua Picker.

Bản trên máy ghi nhớ thư mục theo sổ trong trình duyệt. Sau khi tải lại trang cần kết nối lại để đọc ảnh riêng tư. Người dùng có quyền chỉnh sửa liên kết thư mục của mình trên thiết bị hiện tại. Mỗi người giữ quyền sở hữu ảnh đã thêm. Tệp di chuyển vào thùng rác hoặc bị thu hồi quyền sẽ không hiển thị được. Có thể thu hồi quyền ứng dụng tại https://myaccount.google.com/connections.

## Kết nối tài khoản thật

1. Tạo một dự án Supabase riêng cho Sổ Kỷ Niệm. Trong SQL Editor, chạy nội dung các tệp trong supabase/migrations theo thứ tự tên trên dự án mới.
2. Trong .env.local, bổ sung URL và publishable key từ dự án mới. Khởi động lại dev server sau khi đặt biến.
3. Trong Authentication, đặt Site URL và danh sách Redirect URLs cho localhost và địa chỉ deploy. SMTP mặc định chỉ gửi email cho địa chỉ thuộc nhóm Supabase. Để đăng ký bằng email ngoài nhóm, cấu hình SMTP riêng.
4. Đặt secrets trên Supabase Edge Functions gồm APP_ORIGIN (địa chỉ web đúng cả cổng, không có dấu / cuối), GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET và DRIVE_KEY (32 byte ngẫu nhiên mã hóa base64, giữ ổn định vì dùng để mã hóa refresh token). Tạo khóa bằng node -e "console.log(require('node:crypto').randomBytes(32).toString('base64'))" trên máy quản trị. Chỉ đặt secret phía máy chủ. Triển khai bằng supabase functions deploy drive --project-ref PROJECT_REF --no-verify-jwt. Hàm tự xác thực JWT qua auth.getUser và kiểm tra quyền đọc ảnh bằng RLS của người gọi. Khi chuyển sang tên miền thật, cập nhật origin Google, giới hạn website của API key và APP_ORIGIN tương ứng.
5. Chạy npm run build để tạo thư mục out. Khi dùng Cloudflare Pages, đặt lệnh build là npm run build và thư mục đầu ra là out. Khai báo bốn biến môi trường công khai trên môi trường build.
6. Đăng nhập bằng hai tài khoản, tạo sổ, tải thử ảnh và thử cả hai quyền. Kiểm tra luồng chấp nhận hoặc từ chối từ tài khoản nhận trước khi dùng với ảnh cá nhân.

Mã mời áp dụng cho một sổ và một quyền cụ thể. Mã trên Supabase hết hạn sau 7 ngày và có thể dùng cho nhiều người. Trang sổ hiện tối đa ba ảnh, các ảnh còn lại có thể xem trong cửa sổ bộ ảnh. Ngày được chọn khi lưu, mặc định là hôm nay theo thiết bị.

Bản đầu dùng ảnh minh họa từ Unsplash. Ở chế độ Google OAuth External Testing, có thể phải cấp lại quyền sau 7 ngày. Bản chạy chung cần theo dõi hạn mức egress và số lần gọi Edge Functions của Supabase Free.
