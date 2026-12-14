import type { Metadata } from "next";
import Link from "next/link";

export const metadata: Metadata = { title: "Quyền riêng tư | Sổ Kỷ Niệm" };

export default function PrivacyPage() {
  return (
    <main className="privacy-page">
      <Link href="/">← Về Sổ Kỷ Niệm</Link>
      <h1>Quyền riêng tư</h1>
      <p>Sổ Kỷ Niệm giúp bạn lưu ảnh, ngày tháng và ghi chú trong sổ cá nhân, rồi mời người khác cùng xem hoặc chỉnh sửa.</p>

      <h2>Dữ liệu tài khoản và sổ</h2>
      <p>Khi bạn đăng nhập bằng Google, Supabase Auth nhận thông tin hồ sơ cơ bản để xác thực tài khoản. Supabase lưu sổ, ghi chú, quyền thành viên, lời mời và mã định danh ảnh trên Drive. Trình duyệt ghi nhớ thư mục bạn đã chọn.</p>

      <h2>Quyền Google Drive</h2>
      <p>Kết nối Drive là tùy chọn. Sổ Kỷ Niệm dùng quyền drive.file để đọc tệp bạn chọn và tạo ảnh bạn tải lên. Ảnh gốc được lưu trong Google Drive. Sổ Kỷ Niệm lưu thông tin cấp quyền dưới dạng mã hóa trên máy chủ để tải lại ảnh khi bạn hoặc thành viên có quyền mở sổ.</p>

      <h2>Ai có thể xem ảnh</h2>
      <p>Máy chủ kiểm tra quyền của người xem trước khi lấy ảnh từ Drive. Khi mời người khác vào sổ, bạn cấp cho họ quyền xem nội dung của sổ, kể cả ảnh Drive được thêm vào đó và ảnh bìa. Nếu bạn chọn ảnh bìa, Sổ Kỷ Niệm lưu một bản thu nhỏ trong vùng lưu trữ riêng tư của Supabase để hiển thị trên giá sách. Quyền trên Drive của thư mục và các tệp gốc do bạn quản lý trong Google Drive.</p>

      <h2>Gỡ ảnh và thu hồi quyền</h2>
      <p>Bạn có thể gỡ ảnh khỏi sổ bằng mục Sửa ngày này. Tệp gốc vẫn nằm trong Drive và bạn có thể xóa tệp tại đó. Bạn có thể thu hồi quyền của Sổ Kỷ Niệm tại <a href="https://myaccount.google.com/connections">trang kết nối tài khoản Google</a>. Sau khi Google thu hồi quyền, máy chủ không thể tiếp tục lấy ảnh bằng quyền đó.</p>

      <p>Việc sử dụng thông tin nhận được từ Google tuân thủ <a href="https://developers.google.com/terms/api-services-user-data-policy">Chính sách dữ liệu người dùng của Dịch vụ API Google</a>, bao gồm các yêu cầu về Sử dụng có giới hạn.</p>
      <p>Ảnh minh họa trong sổ mẫu và phòng đọc lấy từ <a href="https://unsplash.com/license">Unsplash</a>.</p>
    </main>
  );
}
