import { useEffect, useRef, useState } from "react";
import { CameraView, useCameraPermissions } from "expo-camera";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { ActivityIndicator, Alert, Modal, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from "react-native";
import { addQueuedPhoto, readCaptureQueue, removeQueuedPhoto, type QueuedPhoto } from "./lib/capture-queue";
import * as Linking from "expo-linking";
import * as WebBrowser from "expo-web-browser";
import * as FileSystem from "expo-file-system";
import { backend } from "./lib/backend";

const demoBooks = [
  { id: "personal", title: "Những ngày ở Đà Lạt", owner: "Sổ của tôi", color: "#537968" },
  { id: "shared", title: "Một ngày bên biển", owner: "Được mời · Minh Anh", color: "#bd817d" },
];
type AppBook = { id: string; title: string; owner: string; color: string };
function coverColor(value: unknown) {
  const colors: Record<string, string> = { fern: "#537968", peach: "#bd817d", lake: "#63859a", lilac: "#987fa1", ochre: "#c69551", cocoa: "#806257" };
  return typeof value === "string" ? colors[value] ?? colors.fern : colors.fern;
}

export default function CaptureScreen() {
  const camera = useRef<CameraView>(null);
  const insets = useSafeAreaInsets();
  const [permission, requestPermission] = useCameraPermissions();
  const [books, setBooks] = useState<AppBook[]>(demoBooks);
  const [selectedBook, setSelectedBook] = useState<AppBook>(demoBooks[0]);
  const [cameraReady, setCameraReady] = useState(false);
  const [capturing, setCapturing] = useState(false);
  const [queue, setQueue] = useState<QueuedPhoto[]>([]);
  const [account, setAccount] = useState<string | null>(null);
  const [authLoading, setAuthLoading] = useState(false);
  const [booksLoading, setBooksLoading] = useState(false);
  const [backendError, setBackendError] = useState("");
  const [inviteOpen, setInviteOpen] = useState(false);
  const [scanningInvite, setScanningInvite] = useState(false);
  const [inviteCode, setInviteCode] = useState("");
  const [inviteBusy, setInviteBusy] = useState(false);
  const [booksRevision, setBooksRevision] = useState(0);

  useEffect(() => { void readCaptureQueue().then(setQueue); }, []);
  useEffect(() => {
    if (!backend) return;
    void backend.auth.getSession().then(({ data }) => setAccount(data.session?.user.email ?? null));
    const { data: listener } = backend.auth.onAuthStateChange((_event, session) => setAccount(session?.user.email ?? null));
    return () => listener.subscription.unsubscribe();
  }, []);
  useEffect(() => {
    if (!backend || !account) return;
    let active = true;
    setBooksLoading(true);
    void (async () => {
      const { data: { user }, error: userError } = await backend.auth.getUser();
      if (userError) throw userError;
      if (!user) return;
      const [owned, memberships] = await Promise.all([
        backend.from("books").select("id,title,owner_name,cover_color").eq("owner_id", user.id).order("created_at"),
        backend.from("book_members").select("book_id,role"),
      ]);
      if (owned.error || memberships.error) throw owned.error ?? memberships.error;
      const roles = new Map((memberships.data ?? []).map((row) => [row.book_id, row.role]));
      const sharedIds = [...roles.keys()];
      const shared = sharedIds.length ? await backend.from("books").select("id,title,owner_name,cover_color").in("id", sharedIds) : { data: [], error: null };
      if (shared.error) throw shared.error;
      const items: AppBook[] = [
        ...(owned.data ?? []).map((book) => ({ id: book.id, title: book.title, owner: "Sổ của tôi", color: coverColor(book.cover_color) })),
        ...(shared.data ?? []).map((book) => ({ id: book.id, title: book.title, owner: roles.get(book.id) === "editor" ? "Được mời · Có thể sửa" : "Được mời · Chỉ xem", color: coverColor(book.cover_color) })),
      ];
      if (active && items.length) { setBooks(items); setSelectedBook(items[0]); }
    })().catch((error) => { if (active) setBackendError(error.message ?? "Không tải được danh sách sổ."); })
      .finally(() => { if (active) setBooksLoading(false); });
    return () => { active = false; };
  }, [account, booksRevision]);

  useEffect(() => {
    if (permission && !permission.granted && permission.canAskAgain) void requestPermission();
  }, [permission, requestPermission]);

  async function signIn() {
    if (!backend) return;
    setAuthLoading(true);
    setBackendError("");
    try {
      const redirectTo = Linking.createURL("auth/callback");
      const { data, error } = await backend.auth.signInWithOAuth({
        provider: "google",
        options: { redirectTo, skipBrowserRedirect: true, queryParams: { prompt: "select_account" } },
      });
      if (error) throw error;
      if (!data.url) throw new Error("Không tạo được liên kết Google.");
      const result = await WebBrowser.openAuthSessionAsync(data.url, redirectTo);
      if (result.type !== "success") return;
      const returned = new URL(result.url);
      const code = returned.searchParams.get("code");
      if (code) {
        const exchange = await backend.auth.exchangeCodeForSession(code);
        if (exchange.error) throw exchange.error;
      } else {
        const params = new URLSearchParams(returned.hash.replace(/^#/, ""));
        const accessToken = params.get("access_token");
        const refreshToken = params.get("refresh_token");
        if (!accessToken || !refreshToken) throw new Error("Google chưa hoàn tất đăng nhập.");
        const session = await backend.auth.setSession({ access_token: accessToken, refresh_token: refreshToken });
        if (session.error) throw session.error;
      }
    } catch (error) {
      setBackendError(error instanceof Error ? error.message : "Chưa gửi được liên kết đăng nhập.");
    } finally { setAuthLoading(false); }
  }

  async function signOut() {
    if (!backend) return;
    const { error } = await backend.auth.signOut();
    if (error) setBackendError(error.message);
    setBooks(demoBooks);
    setSelectedBook(demoBooks[0]);
  }

  async function reviewInvite(raw: string) {
    if (!backend || !account) {
      Alert.alert("Đăng nhập trước", "Hãy đăng nhập Google rồi mở lời mời.");
      return;
    }
    const client = backend;
    const trimmed = raw.trim();
    let code = trimmed;
    try {
      const url = new URL(trimmed);
      code = url.searchParams.get("invite") ?? url.searchParams.get("code") ?? url.pathname.split("/").filter(Boolean).pop() ?? trimmed;
    } catch { /* mã mời có thể là chuỗi thuần */ }
    setInviteBusy(true);
    try {
      const { data, error } = await client.rpc("preview_invite", { invite_code: code });
      if (error) throw error;
      const invite = Array.isArray(data) ? data[0] : data;
      if (!invite) throw new Error("Mã mời không hợp lệ hoặc đã hết hạn.");
      Alert.alert("Lời mời vào sổ", `“${invite.title}”\nChủ sổ: ${invite.owner_name}\nQuyền: ${invite.role === "editor" ? "Có thể chỉnh sửa" : "Chỉ xem"}`, [
        { text: "Để sau", style: "cancel", onPress: () => { setInviteOpen(false); setScanningInvite(false); } },
        { text: "Tham gia sổ", onPress: () => { void (async () => {
          const { error: answerError } = await client.rpc("respond_to_invite", { invite_code: code, accept_invite: true });
          if (answerError) { Alert.alert("Chưa tham gia được", answerError.message); return; }
          setInviteOpen(false); setScanningInvite(false); setInviteCode(""); setBooksRevision((n) => n + 1);
          Alert.alert("Đã thêm vào giá sách", "Bạn có thể mở cuốn sổ từ danh sách sổ của mình.");
        })(); } },
      ]);
    } catch (error) {
      Alert.alert("Không mở được lời mời", error instanceof Error ? error.message : "Kiểm tra mã rồi thử lại.");
    } finally { setInviteBusy(false); }
  }

  async function capture() {
    if (!cameraReady || capturing) return;
    setCapturing(true);
    try {
      const photo = await camera.current?.takePictureAsync({ quality: 0.9, exif: true });
      if (photo) {
        const id = String(Date.now());
        const savedUri = (FileSystem.documentDirectory ?? "") + "capture-" + id + ".jpg";
        if (!FileSystem.documentDirectory) throw new Error("Không tìm thấy bộ nhớ ảnh của ứng dụng.");
        await FileSystem.copyAsync({ from: photo.uri, to: savedUri });
        const item: QueuedPhoto = { id, uri: savedUri, bookId: selectedBook.id, capturedAt: new Date().toISOString(), status: "waiting" };
        setQueue(await addQueuedPhoto(item));
        Alert.alert("Đã lưu vào hàng đợi", "Ảnh được giữ trên thiết bị và gắn với “" + selectedBook.title + "”.");
      }
    } catch {
      Alert.alert("Chưa chụp được ảnh", "Kiểm tra quyền camera rồi thử lại.");
    } finally {
      setCapturing(false);
    }
  }

  if (!permission) return <View style={styles.center}><ActivityIndicator color="#386556" /></View>;
  if (!permission.granted) return <View style={styles.center}>
    <Text style={styles.title}>Cho phép máy ảnh</Text>
    <Text style={styles.muted}>Mở camera để ghi lại khoảnh khắc vào sổ.</Text>
    <Pressable style={styles.primary} onPress={() => void requestPermission()}><Text style={styles.white}>Cho phép camera</Text></Pressable>
  </View>;

  return <View style={[styles.screen, { paddingTop: insets.top + 8, paddingBottom: insets.bottom + 8 }]}>
    <View style={styles.header}>
      <View><Text style={styles.brand}>📔  Sổ Kỷ Niệm</Text><Text style={styles.muted}>Một khoảnh khắc nhỏ, một trang mới</Text></View>
      {account
        ? <Pressable style={styles.account} onPress={() => void signOut()}><Text style={styles.accountText}>Thoát</Text></Pressable>
        : <Pressable style={styles.account} onPress={() => void signIn()}><Text style={styles.accountText}>Đăng nhập</Text></Pressable>}
    </View>
    {backend && !account && <View style={styles.signIn}>
      <Text style={styles.signInTitle}>Đăng nhập Google để mở các cuốn sổ của bạn</Text>
      <Pressable style={styles.primary} disabled={authLoading} onPress={() => void signIn()}><Text style={styles.white}>{authLoading ? "Đang mở Google…" : "Tiếp tục với Google"}</Text></Pressable>
      {!!backendError && <Text style={styles.error}>{backendError}</Text>}
    </View>}
    {!!backendError && account && <Text style={styles.error}>{backendError}</Text>}
    {account && <Pressable style={styles.inviteButton} onPress={() => setInviteOpen(true)}><Text style={styles.inviteText}>＋  Nhập mã / quét QR lời mời</Text></Pressable>}
    <View style={styles.camera}>
      <CameraView ref={camera} style={StyleSheet.absoluteFill} facing="back" onCameraReady={() => setCameraReady(true)} />
      <Text style={styles.cameraLabel}>● CAMERA  ·  Ảnh chờ đồng bộ Drive</Text>
    </View>
    <View style={styles.bookHeading}><Text style={styles.eyebrow}>LƯU VÀO SỔ</Text>{booksLoading && <ActivityIndicator size="small" color="#537968" />}</View>
    <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={styles.books}>
      {books.map((book) => <Pressable key={book.id} onPress={() => setSelectedBook(book)}
        style={[styles.book, selectedBook.id === book.id && { borderColor: book.color, backgroundColor: book.color + "15" }]}>
        <View style={[styles.spine, { backgroundColor: book.color }]} />
        <View style={{ flexShrink: 1 }}><Text numberOfLines={1} style={styles.bookTitle}>{book.title}</Text><Text style={styles.bookOwner}>{book.owner}</Text></View>
      </Pressable>)}
    </ScrollView>
    <View style={styles.actions}>
      <Pressable style={styles.sideAction} onPress={() => Alert.alert("Chọn ảnh", "Chọn ảnh có sẵn sẽ được nối với Drive.")}><Text style={styles.actionText}>▧  Ảnh có sẵn</Text></Pressable>
      <Pressable style={styles.shutter} disabled={!cameraReady || capturing} onPress={() => void capture()} accessibilityLabel="Chụp ảnh">
        <View style={styles.shutterInner}>{capturing && <ActivityIndicator color="#315b4b" />}</View>
      </Pressable>
      <Pressable style={styles.sideAction} onPress={() => {
        if (!queue.length) return Alert.alert("Hàng đợi", "Chưa có ảnh nào đang chờ.");
        Alert.alert("Hàng đợi ảnh", queue.length + " ảnh đang được giữ trên thiết bị.", [
          { text: "Đóng", style: "cancel" },
          { text: "Xóa ảnh đã chụp", style: "destructive", onPress: async () => {
            let remaining = queue;
            for (const item of queue) remaining = await removeQueuedPhoto(item.id);
            setQueue(remaining);
          } },
        ]);
      }}><Text style={styles.actionText}>⇧  Hàng đợi{queue.length ? " · " + queue.length : ""}</Text></Pressable>
    </View>
    <Text style={styles.footer}>Ảnh riêng trong thư mục Drive đã liên kết</Text>
    <Modal visible={inviteOpen} animationType="slide" transparent onRequestClose={() => { setInviteOpen(false); setScanningInvite(false); }}>
      <View style={styles.modalShade}><View style={styles.inviteCard}>
        <View style={styles.modalTop}><Text style={styles.modalTitle}>{scanningInvite ? "Quét mã lời mời" : "Thêm sổ được mời"}</Text><Pressable onPress={() => { setInviteOpen(false); setScanningInvite(false); }}><Text style={styles.closeText}>Đóng</Text></Pressable></View>
        {scanningInvite ? <View style={styles.scanFrame}>
          <CameraView style={StyleSheet.absoluteFill} facing="back" barcodeScannerSettings={{ barcodeTypes: ["qr"] }} onBarcodeScanned={({ data }) => { setScanningInvite(false); void reviewInvite(data); }} />
          <View pointerEvents="none" style={styles.scanCorners} />
          <Text style={styles.scanHint}>Đưa mã QR vào khung hình</Text>
        </View> : <>
          <Text style={styles.modalCopy}>Quét QR từ chủ sổ hoặc nhập mã mời để xem quyền truy cập trước khi tham gia.</Text>
          <Pressable style={styles.scanButton} onPress={() => setScanningInvite(true)}><Text style={styles.scanButtonText}>▦  Quét mã QR</Text></Pressable>
          <Text style={styles.inputLabel}>MÃ MỜI</Text>
          <TextInput value={inviteCode} onChangeText={setInviteCode} autoCapitalize="characters" autoCorrect={false} placeholder="Dán hoặc nhập mã" placeholderTextColor="#a99b89" style={styles.codeInput} />
          <Pressable style={styles.primary} disabled={inviteBusy || !inviteCode.trim()} onPress={() => void reviewInvite(inviteCode)}><Text style={styles.white}>{inviteBusy ? "Đang kiểm tra…" : "Xem lời mời"}</Text></Pressable>
        </>}
      </View></View>
    </Modal>
  </View>;
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: "#fbf2e4", paddingHorizontal: 18 },
  center: { flex: 1, alignItems: "center", justifyContent: "center", padding: 32, gap: 14, backgroundColor: "#fbf2e4" },
  header: { flexDirection: "row", justifyContent: "space-between", alignItems: "center", paddingBottom: 16 },
  brand: { fontSize: 20, fontWeight: "800", color: "#294c40" },
  muted: { fontSize: 12, color: "#877968", marginTop: 3 },
  accountText: { color: "#604a3e", fontSize: 11, fontWeight: "700" },
  signIn: { padding: 13, marginBottom: 10, gap: 9, borderRadius: 18, backgroundColor: "#fff9ee", borderWidth: 1, borderColor: "#e2d3bd" },
  signInTitle: { color: "#294c40", fontWeight: "700", fontSize: 13 },
  inviteButton: { alignSelf: "flex-start", paddingHorizontal: 13, paddingVertical: 9, borderRadius: 16, backgroundColor: "#efe3d0", marginBottom: 9 },
  inviteText: { color: "#654f3e", fontSize: 12, fontWeight: "700" },
  modalShade: { flex: 1, justifyContent: "flex-end", backgroundColor: "#1c292499" },
  inviteCard: { backgroundColor: "#fff9ee", borderTopLeftRadius: 28, borderTopRightRadius: 28, padding: 22, paddingBottom: 34, gap: 13, borderTopWidth: 3, borderColor: "#ddc9aa" },
  modalTop: { flexDirection: "row", justifyContent: "space-between", alignItems: "center" },
  modalTitle: { color: "#294c40", fontSize: 20, fontWeight: "800" },
  closeText: { color: "#826c55", fontSize: 13, fontWeight: "700", padding: 8 },
  modalCopy: { color: "#786b5b", fontSize: 13, lineHeight: 19 },
  scanButton: { minHeight: 48, borderRadius: 16, backgroundColor: "#e6efe7", alignItems: "center", justifyContent: "center" },
  scanButtonText: { color: "#315b4b", fontWeight: "800" },
  inputLabel: { color: "#987b5c", fontSize: 10, fontWeight: "800", letterSpacing: 1.3, marginTop: 4 },
  codeInput: { height: 50, paddingHorizontal: 15, borderRadius: 14, borderWidth: 1, borderColor: "#ddcfba", backgroundColor: "#fffdf8", color: "#294c40", fontSize: 15 },
  scanFrame: { height: 330, borderRadius: 20, overflow: "hidden", backgroundColor: "#282d28", alignItems: "center", justifyContent: "center" },
  scanCorners: { width: 220, height: 220, borderWidth: 3, borderColor: "#fff7e5", borderRadius: 25 },
  scanHint: { position: "absolute", bottom: 20, color: "white", fontSize: 13, fontWeight: "700" },
  error: { color: "#9b4038", fontSize: 12 },
  bookHeading: { flexDirection: "row", justifyContent: "space-between", alignItems: "center" },
  account: { width: 42, height: 42, borderRadius: 15, backgroundColor: "#f0d8c6", alignItems: "center", justifyContent: "center" },
  camera: { flex: 1, minHeight: 250, maxHeight: "60%", borderRadius: 26, overflow: "hidden", backgroundColor: "#403c35", borderWidth: 3, borderColor: "#fffaf0" },
  cameraLabel: { position: "absolute", top: 16, left: 16, color: "white", fontSize: 11, fontWeight: "700" },
  eyebrow: { color: "#987b5c", fontSize: 10, fontWeight: "800", letterSpacing: 1.4, marginTop: 18, marginBottom: 9 },
  books: { gap: 8, paddingBottom: 3 },
  book: { maxWidth: 225, minWidth: 155, minHeight: 58, flexDirection: "row", alignItems: "center", gap: 9, padding: 9, borderRadius: 15, borderWidth: 1.5, borderColor: "#e0d2bf", backgroundColor: "#fffaf0" },
  spine: { width: 9, height: 36, borderRadius: 5 },
  bookTitle: { color: "#3b463d", fontSize: 12, fontWeight: "700" },
  bookOwner: { color: "#938371", fontSize: 10, marginTop: 3 },
  actions: { paddingTop: 18, paddingBottom: 5, flexDirection: "row", alignItems: "center", justifyContent: "space-around" },
  sideAction: { minWidth: 80, minHeight: 44, alignItems: "center", justifyContent: "center" },
  actionText: { color: "#70685c", fontSize: 11 },
  shutter: { width: 80, height: 80, borderRadius: 40, borderWidth: 3, borderColor: "#7f9a84", alignItems: "center", justifyContent: "center" },
  shutterInner: { width: 64, height: 64, borderRadius: 32, backgroundColor: "#fffaf0", borderWidth: 2, borderColor: "#e3cbb0", alignItems: "center", justifyContent: "center" },
  footer: { textAlign: "center", color: "#9a8d7c", fontSize: 10, paddingTop: 7 },
  title: { fontSize: 23, color: "#294c40", fontWeight: "800" },
  primary: { padding: 14, borderRadius: 20, backgroundColor: "#315b4b" },
  white: { color: "white", fontWeight: "700" },
});
