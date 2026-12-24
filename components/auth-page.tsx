"use client";

import { ArrowLeft, Eye, EyeOff, Mail } from "lucide-react";
import { useState, useSyncExternalStore, type FormEvent } from "react";
import { cloud, signInWithGoogle } from "../lib/cloud";
import { iphoneLoginReturn } from "../lib/auth-navigation";
import "./auth-page.css";

const subscribe = () => () => {};
const useIphoneOrigin = () => useSyncExternalStore(subscribe, () =>
  new URLSearchParams(location.search).get("from") === "iphone" ||
    matchMedia("(display-mode: standalone)").matches ||
    Boolean((navigator as Navigator & { standalone?: boolean }).standalone),
() => false);

function authMessage(error: unknown, registering: boolean) {
  const code = error && typeof error === "object" && "code" in error ? error.code : "";
  switch (code) {
    case "invalid_credentials": return "Email hoặc mật khẩu chưa đúng.";
    case "email_not_confirmed": return "Hãy xác nhận địa chỉ email trước khi đăng nhập.";
    case "over_email_send_rate_limit":
    case "over_request_rate_limit": return "Bạn vừa gửi nhiều yêu cầu. Hãy đợi một chút rồi thử lại.";
    case "weak_password": return "Hãy chọn mật khẩu dài và khó đoán hơn.";
    case "email_address_not_authorized": return "Chưa gửi được email xác nhận tới địa chỉ này. Bạn có thể tiếp tục bằng Google.";
    default: return registering ? "Chưa đăng ký được. Hãy thử lại hoặc tiếp tục bằng Google." : "Chưa đăng nhập được. Hãy thử lại.";
  }
}

export function AuthPage({ mode }: { mode: "login" | "register" }) {
  const iphone = useIphoneOrigin();
  const registering = mode === "register";
  const home = iphone ? "/iphone" : "/";
  const originQuery = iphone ? "?from=iphone" : "";
  const [visible, setVisible] = useState(false);
  const [pending, setPending] = useState<"email" | "google">();
  const [error, setError] = useState("");
  const [confirmEmail, setConfirmEmail] = useState("");

  async function google() {
    if (pending) return;
    setError("");
    setPending("google");
    try {
      if (iphone) sessionStorage.setItem(iphoneLoginReturn, "1");
      else sessionStorage.removeItem(iphoneLoginReturn);
      await signInWithGoogle(!iphone);
    } catch {
      setError("Chưa mở được đăng nhập Google. Hãy thử lại.");
      setPending(undefined);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;
    if (!cloud) {
      setError("Chưa kết nối được dịch vụ tài khoản.");
      return;
    }
    const form = new FormData(event.currentTarget);
    const email = String(form.get("email") ?? "").trim();
    const password = String(form.get("password") ?? "");
    setError("");
    setPending("email");
    try {
      if (registering) {
        const { data, error: failure } = await cloud.auth.signUp({
          email, password, options: { emailRedirectTo: location.origin },
        });
        if (failure) throw failure;
        if (!data.session) {
          setConfirmEmail(email);
          return;
        }
      } else {
        const { error: failure } = await cloud.auth.signInWithPassword({ email, password });
        if (failure) throw failure;
      }
      location.replace(home);
    } catch (failure) {
      setError(authMessage(failure, registering));
    } finally {
      setPending(undefined);
    }
  }

  return <main className="skn-auth">
    <a className="skn-auth-back" href={home}><ArrowLeft size={18} aria-hidden="true" /> Quay lại</a>
    <section className="skn-auth-card" aria-labelledby="skn-auth-title">
      <img className="skn-auth-icon" src="/iphone/icon-180.png" width="60" height="60" alt="Sổ Kỷ Niệm" />
      <h1 id="skn-auth-title">{confirmEmail ? "Kiểm tra email" : registering ? "Tạo tài khoản" : "Chào bạn trở lại"}</h1>
      {confirmEmail ? <div className="skn-auth-confirm" role="status">
        <Mail size={22} aria-hidden="true" />
        <p>Nếu yêu cầu hợp lệ, liên kết xác nhận sẽ được gửi đến <strong>{confirmEmail}</strong>. Xác nhận xong, bạn có thể đăng nhập.</p>
        <a className="skn-auth-primary" href={"/dang-nhap" + originQuery}>Đến trang đăng nhập</a>
      </div> : <>
        <button type="button" className="skn-auth-google" disabled={!!pending} onClick={() => void google()}>
          <span className="skn-auth-g" aria-hidden="true">G</span>
          {pending === "google" ? "Đang mở Google…" : "Tiếp tục với Google"}
        </button>
        <div className="skn-auth-divider"><span>hoặc</span></div>
        <form onSubmit={submit}>
          <label htmlFor="skn-auth-email">Email</label>
          <input id="skn-auth-email" name="email" type="email" autoComplete="email" placeholder="ban@example.com" maxLength={254} disabled={!!pending} required />
          <label htmlFor="skn-auth-password">Mật khẩu</label>
          <div className="skn-auth-password">
            <input id="skn-auth-password" name="password" type={visible ? "text" : "password"}
              autoComplete={registering ? "new-password" : "current-password"}
              placeholder={registering ? "Ít nhất 8 ký tự" : "Nhập mật khẩu"} minLength={registering ? 8 : undefined}
              disabled={!!pending} required />
            <button type="button" onClick={() => setVisible(value => !value)} aria-label={visible ? "Ẩn mật khẩu" : "Hiện mật khẩu"}>
              {visible ? <EyeOff size={19} /> : <Eye size={19} />}
            </button>
          </div>
          {error && <p className="skn-auth-error" role="alert">{error}</p>}
          <button type="submit" className="skn-auth-primary" disabled={!!pending}>
            {pending === "email" ? "Đang xử lý…" : registering ? "Đăng ký" : "Đăng nhập"}
          </button>
        </form>
        <p className="skn-auth-switch">{registering ? "Đã có tài khoản?" : "Chưa có tài khoản?"}{" "}
          <a href={(registering ? "/dang-nhap" : "/dang-ky") + originQuery}>{registering ? "Đăng nhập" : "Đăng ký"}</a>
        </p>
      </>}
      <a className="skn-auth-privacy" href="/quyen-rieng-tu">Quyền riêng tư</a>
    </section>
  </main>;
}
