"use client";

import { BookOpen, Camera, Check, Cloud, Images, LogIn, RotateCcw } from "lucide-react";
import { useEffect, useRef, useState, type ChangeEvent } from "react";
import type { User } from "@supabase/supabase-js";
import { cloud, cloudBooks, signInWithGoogle } from "../lib/cloud";
import { iphoneLoginReturn } from "../lib/auth-navigation";
import { imageTypes, registerGoogleDrive, uploadBookPhoto } from "../lib/drive";
import { dateLabel, localDay, type Book } from "../lib/model";
import { IphoneAlbum, IphoneBookPicker } from "./iphone-album";
import "./iphone-journal.css";

const fileLimit = 25 * 1024 * 1024;
const jpeg = "image/jpeg";

type Capture = { file: File; day: string; id: string };
type Tab = "capture" | "album";

function stillImage(source: CanvasImageSource, width: number, height: number) {
  const canvas = document.createElement("canvas");
  const scale = Math.min(1, 1600 / Math.max(width, height));
  canvas.width = Math.max(1, Math.round(width * scale));
  canvas.height = Math.max(1, Math.round(height * scale));
  const context = canvas.getContext("2d");
  if (!context || !width || !height) throw new Error("Camera chưa sẵn sàng.");
  context.drawImage(source, 0, 0, canvas.width, canvas.height);
  return new Promise<File>((resolve, reject) => {
    canvas.toBlob(blob => {
      if (!blob) return reject(new Error("Chưa tạo được ảnh. Hãy chụp lại."));
      resolve(new File([blob], "ky-niem.jpg", { type: jpeg }));
    }, jpeg, .9);
  });
}

async function preparePhoto(file: File) {
  if (file.size > 0 && file.size <= fileLimit && imageTypes.split(",").includes(file.type)) {
    return file;
  }
  const url = URL.createObjectURL(file);
  try {
    const image = new Image();
    image.src = url;
    await image.decode();
    return await stillImage(image, image.naturalWidth, image.naturalHeight);
  } catch {
    throw new Error("Không đọc được ảnh này. Hãy thử chụp lại hoặc chọn ảnh JPEG.");
  } finally {
    URL.revokeObjectURL(url);
  }
}

function usePreview(file: File | undefined) {
  const [preview, setPreview] = useState<{ file: File; url: string }>();
  useEffect(() => {
    if (!file) return;
    const url = URL.createObjectURL(file);
    setPreview({ file, url });
    return () => URL.revokeObjectURL(url);
  }, [file]);
  return preview?.file === file ? preview?.url : undefined;
}

function useCamera(active: boolean, video: React.RefObject<HTMLVideoElement | null>) {
  const [state, setState] = useState<"opening" | "ready" | "fallback">("opening");
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (!active) return;
    let current = true;
    let stream: MediaStream | undefined;
    const element = video.current;
    const stop = () => stream?.getTracks().forEach(track => track.stop());

    async function open() {
      setState("opening");
      try {
        if (!element || !navigator.mediaDevices?.getUserMedia) throw new Error("Camera không khả dụng.");
        stream = await navigator.mediaDevices.getUserMedia({
          video: { facingMode: { ideal: "environment" } },
          audio: false,
        });
        if (!current) return stop();
        element.srcObject = stream;
        await element.play();
        if (current) setState("ready");
      } catch {
        stop();
        if (current) setState("fallback");
      }
    }

    void open();
    return () => {
      current = false;
      stop();
      if (element) element.srcObject = null;
    };
  }, [active, attempt, video]);
  return { state, retry: () => setAttempt(value => value + 1) };
}

export function IphoneJournal() {
  const [user, setUser] = useState<User | null>();
  const [authError, setAuthError] = useState("");
  const [authBusy, setAuthBusy] = useState(false);
  const registration = useRef<{ id: string; token: string; done: Promise<void> } | null>(null);
  useEffect(() => {
    if (!cloud) return;
    const { data } = cloud.auth.onAuthStateChange((event, session) => {
      setUser(session?.user ?? null);
      const token = session?.provider_refresh_token;
      if (event === "SIGNED_OUT") {
        sessionStorage.removeItem(iphoneLoginReturn);
        registration.current = null;
      }
      if (session && token && registration.current?.token !== token) {
        registration.current = {
          id: session.user.id, token,
          done: registerGoogleDrive(session).catch(() => {
            if (registration.current?.token === token) {
              setAuthError("Chưa xác nhận được quyền Drive. Bạn có thể cấp lại quyền trong Tài khoản.");
            }
          }),
        };
      }
    });
    return () => data.subscription.unsubscribe();
  }, []);

  async function signIn(withDrive: boolean) {
    setAuthError("");
    setAuthBusy(true);
    try {
      sessionStorage.setItem(iphoneLoginReturn, "1");
      await signInWithGoogle(withDrive, withDrive ? user?.email : undefined);
    } catch {
      sessionStorage.removeItem(iphoneLoginReturn);
      setAuthError("Chưa mở được đăng nhập Google. Hãy thử lại.");
      setAuthBusy(false);
    }
  }

  async function signOut() {
    const result = await cloud?.auth.signOut();
    if (result?.error) setAuthError("Chưa đăng xuất được. Hãy thử lại.");
  }

  return <main className="iphone-app">
    <header className="iphone-header">
      <div className="iphone-brand">
        <img src="/iphone/icon-180.png" width="40" height="40" alt="" />
        <h1>Sổ Kỷ Niệm</h1>
      </div>
      <details className="iphone-account">
        <summary aria-label="Tài khoản và cài đặt"><span>{user?.email?.[0]?.toUpperCase() ?? "?"}</span></summary>
        <div className="iphone-account-panel">
          {user && <>
            <span className="iphone-account-email">{user.email}</span>
            <button type="button" onClick={() => void signIn(true)} disabled={authBusy}>Cấp quyền Drive cho sổ của tôi</button>
            <button type="button" onClick={() => void signOut()}>Đăng xuất</button>
          </>}
          <a href="/?desktop=1">Mở phiên bản web</a>
          <p>Safari → Chia sẻ → Thêm vào Màn hình chính.</p>
        </div>
      </details>
    </header>
    {authError && <p className="iphone-feedback" role="alert">{authError}</p>}
    {!cloud ? <div className="iphone-empty">Chưa cấu hình kết nối Sổ Kỷ Niệm.</div>
      : user === undefined ? <div className="iphone-empty" role="status">Đang mở Sổ Kỷ Niệm…</div>
      : !user ? <section className="iphone-signin">
        <Camera size={37} aria-hidden="true" />
        <h2>Chụp kỷ niệm</h2>
        <p>Dùng tài khoản Google bạn dùng trên web hoặc Android để mở sổ của mình.</p>
        <a href="/dang-nhap?from=iphone" className="iphone-primary">
          <LogIn size={19} aria-hidden="true" /> Đăng nhập
        </a>
        <a href="/dang-ky?from=iphone">Tạo tài khoản</a>
      </section>
      : <IphoneWorkspace key={user.id} user={user} waitForDrive={() => {
        const pending = registration.current;
        return pending?.id === user.id ? pending.done : undefined;
      }} />}
  </main>;
}

function IphoneWorkspace({ user, waitForDrive }: { user: User; waitForDrive: () => Promise<void> | undefined }) {
  const [tab, setTab] = useState<Tab>("capture");
  const [books, setBooks] = useState<Book[]>();
  const [booksError, setBooksError] = useState(false);
  const [booksAttempt, setBooksAttempt] = useState(0);
  const [albumBook, setAlbumBook] = useState("");
  const [destination, setDestination] = useState("");
  const [capture, setCapture] = useState<Capture>();
  const [preparing, setPreparing] = useState(false);
  const [saving, setSaving] = useState(false);
  const [triedSaving, setTriedSaving] = useState(false);
  const [message, setMessage] = useState<{ text: string; error?: true }>();
  const video = useRef<HTMLVideoElement>(null);
  const fileInput = useRef<HTMLInputElement>(null);
  const preview = usePreview(capture?.file);
  const cameraVisible = tab === "capture" && !capture;
  const camera = useCamera(cameraVisible, video);
  const writable = books?.filter(book => book.role === "owner" || book.role === "editor") ?? [];
  const selectedAlbum = books?.find(book => book.id === albumBook) ?? books?.[0];
  const selectedDestination = writable.find(book => book.id === destination) ?? writable[0];

  useEffect(() => {
    let current = true;
    void cloudBooks(user).then(
      items => { if (current) setBooks(items); },
      () => { if (current) setBooksError(true); },
    );
    return () => { current = false; };
  }, [booksAttempt, user]);

  async function takePhoto() {
    if (preparing) return;
    const element = video.current;
    if (!element?.videoWidth || camera.state !== "ready") {
      fileInput.current?.click();
      return;
    }
    const day = localDay();
    setPreparing(true);
    setMessage(undefined);
    try {
      const file = await stillImage(element, element.videoWidth, element.videoHeight);
      setCapture({ file, day, id: crypto.randomUUID() });
    } catch {
      setMessage({ text: "Chưa chụp được ảnh. Hãy thử lại.", error: true });
    } finally {
      setPreparing(false);
    }
  }

  async function takeNativePhoto(event: ChangeEvent<HTMLInputElement>) {
    const file = event.currentTarget.files?.[0];
    event.currentTarget.value = "";
    if (!file) return;
    const day = localDay();
    setPreparing(true);
    setMessage(undefined);
    try {
      setCapture({ file: await preparePhoto(file), day, id: crypto.randomUUID() });
    } catch (error) {
      setMessage({ text: error instanceof Error ? error.message : "Chưa đọc được ảnh.", error: true });
    } finally {
      setPreparing(false);
    }
  }

  async function save() {
    if (!capture || !selectedDestination || saving) return;
    const book = selectedDestination;
    setDestination(book.id);
    setTriedSaving(true);
    setSaving(true);
    setMessage(undefined);
    try {
      await waitForDrive();
      await uploadBookPhoto(book.id, capture.day, capture.id, capture.file, "save");
      setAlbumBook(book.id);
      setCapture(undefined);
      setTriedSaving(false);
      setMessage({ text: "Đã lưu ảnh vào " + book.title + "." });
    } catch (error) {
      setMessage({ text: error instanceof Error ? error.message : "Chưa lưu được ảnh. Hãy thử lại.", error: true });
    } finally {
      setSaving(false);
    }
  }

  function resetCapture() {
    setCapture(undefined);
    setMessage(undefined);
    setTriedSaving(false);
  }

  return <>
    {booksError && <div className="iphone-feedback" role="alert">
      Chưa tải được danh sách sổ.
      <button type="button" onClick={() => { setBooksError(false); setBooksAttempt(value => value + 1); }}>Thử lại</button>
    </div>}
    {tab === "capture" ? <section className="iphone-capture" aria-label="Chụp ảnh">
      <div className="iphone-camera-frame">
        {capture ? preview && <img src={preview} alt="Ảnh vừa chụp" />
          : <>
            <video ref={video} autoPlay muted playsInline aria-label="Khung ngắm camera" />
            {camera.state !== "ready" && <div className="iphone-camera-message">
              <Camera size={29} aria-hidden="true" />
              {camera.state === "opening" ? <span>Đang mở camera…</span>
                : <button type="button" onClick={camera.retry}>Mở lại khung ngắm</button>}
            </div>}
          </>}
      </div>
      <input ref={fileInput} type="file" accept="image/*" capture="environment" hidden onChange={takeNativePhoto} />
      {capture ? <div className="iphone-save-card">
        <div className="iphone-save-label">
          <strong>Lưu ảnh vào sổ</strong>
          <time dateTime={capture.day}>{dateLabel(capture.day, { day: "numeric", month: "numeric", year: "numeric" })}</time>
        </div>
        {writable.length ? <IphoneBookPicker label="Sổ để lưu ảnh" books={writable} selected={selectedDestination?.id ?? ""} onSelect={setDestination} disabled={triedSaving} />
          : <p>{books ? "Bạn chưa có sổ được phép góp ảnh." : "Đang tải sổ…"}</p>}
        <div className="iphone-save-actions">
          <button type="button" className="iphone-secondary" onClick={resetCapture} disabled={saving}><RotateCcw size={17} aria-hidden="true" /> Chụp lại</button>
          <button type="button" className="iphone-primary" onClick={() => void save()} disabled={!selectedDestination || saving}>
            {saving ? <span className="iphone-spinner" aria-hidden="true" /> : <Cloud size={19} aria-hidden="true" />}
            {saving ? "Đang lưu…" : triedSaving ? "Thử lưu lại" : "Lưu ảnh"}
          </button>
        </div>
      </div> : <div className="iphone-camera-actions">
        <button type="button" className="iphone-shutter" onClick={() => void takePhoto()} disabled={preparing} aria-label="Chụp ảnh">
          <span />
        </button>
      </div>}
      {message && <p className="iphone-feedback" role={message.error ? "alert" : "status"}>
        {!message.error && <Check size={16} aria-hidden="true" />}{message.text}
      </p>}
    </section> : <IphoneAlbum books={books} book={selectedAlbum} selectBook={setAlbumBook} />}
    <nav className="iphone-tabs" aria-label="Điều hướng">
      {([{ id: "capture", label: "Chụp", icon: Camera }, { id: "album", label: "Album", icon: Images }] as const)
        .map(({ id, label, icon: Icon }) => <button type="button" key={id} onClick={() => setTab(id)}
          aria-current={tab === id ? "page" : undefined} disabled={saving && tab !== id}>
          <Icon size={21} aria-hidden="true" /> {label}
        </button>)}
    </nav>
  </>;
}
