import type { Metadata } from "next";
import { AuthPage } from "../../components/auth-page";

export const metadata: Metadata = { title: "Đăng ký · Sổ Kỷ Niệm" };

export default function SignUpPage() {
  return <AuthPage mode="register" />;
}
