import type { Metadata } from "next";
import { AuthPage } from "../../components/auth-page";

export const metadata: Metadata = { title: "Đăng nhập · Sổ Kỷ Niệm" };

export default function SignInPage() {
  return <AuthPage mode="login" />;
}
