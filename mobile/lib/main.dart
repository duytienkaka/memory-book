import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const callbackUrl = 'sokyniem://auth/callback';
const queueStorageKey = 'sokyniem.photo-queue.v1';

const paper = Color(0xFFF8F1E5);
const ink = Color(0xFF294C40);
const green = Color(0xFF315B4B);
const clay = Color(0xFFB87555);
const muted = Color(0xFF86796A);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty) {
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseKey,
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
      ),
    );
  }
  runApp(const MemoryBookApp());
}

class MemoryBookApp extends StatelessWidget {
  const MemoryBookApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Sổ Kỷ Niệm',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: paper,
      colorScheme: ColorScheme.fromSeed(seedColor: green, surface: paper),
      fontFamily: 'Georgia',
      snackBarTheme: SnackBarThemeData(
        backgroundColor: ink,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    home: const CapturePage(),
  );
}

class MemoryBook {
  const MemoryBook({
    required this.id,
    required this.title,
    required this.owner,
    required this.color,
  });
  final String id;
  final String title;
  final String owner;
  final Color color;
  bool get canEdit => owner != 'Được mời · Chỉ xem';

  factory MemoryBook.fromMap(
    Map<String, dynamic> row, {
    required String owner,
  }) {
    const colors = <String, Color>{
      'fern': Color(0xFF537968),
      'peach': Color(0xFFBD817D),
      'lake': Color(0xFF63859A),
      'lilac': Color(0xFF987FA1),
      'ochre': Color(0xFFC69551),
      'cocoa': Color(0xFF806257),
    };
    return MemoryBook(
      id: row['id'] as String,
      title: row['title'] as String? ?? 'Sổ kỷ niệm',
      owner: owner,
      color: colors[row['cover_color']] ?? colors['fern']!,
    );
  }
}

class BookDraft {
  const BookDraft(this.title, this.description, this.coverColor);

  final String title;
  final String description;
  final String coverColor;
}

class QueuedPhoto {
  const QueuedPhoto({
    required this.id,
    required this.filePath,
    required this.bookId,
    required this.capturedAt,
  });
  final String id;
  final String filePath;
  final String bookId;
  final DateTime capturedAt;

  Map<String, dynamic> toJson() => {
    'id': id,
    'filePath': filePath,
    'bookId': bookId,
    'capturedAt': capturedAt.toIso8601String(),
  };

  factory QueuedPhoto.fromJson(Map<String, dynamic> value) => QueuedPhoto(
    id: value['id'] as String,
    filePath: value['filePath'] as String,
    bookId: value['bookId'] as String,
    capturedAt: DateTime.parse(value['capturedAt'] as String),
  );
}

class CapturePage extends StatefulWidget {
  const CapturePage({super.key});

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> with WidgetsBindingObserver {
  CameraController? _camera;
  StreamSubscription<AuthState>? _authSubscription;
  List<MemoryBook> _books = const [];
  List<QueuedPhoto> _queue = const [];
  MemoryBook? _selectedBook;
  bool _cameraLoading = true;
  CameraLensDirection _cameraDirection = CameraLensDirection.back;
  bool _capturing = false;
  bool _authBusy = false;
  bool _booksBusy = false;
  bool _creatingBook = false;
  String? _error;
  SupabaseClient? get _client =>
      supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty
      ? Supabase.instance.client
      : null;
  User? get _user => _client?.auth.currentUser;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
    unawaited(_restoreQueue());
    unawaited(_checkForRelease());
    if (_client != null) {
      _authSubscription = _client!.auth.onAuthStateChange.listen((_) {
        if (mounted) setState(() {});
        unawaited(_loadBooks());
      });
      unawaited(_loadBooks());
    }
  }

  Future<void> _initializeCamera({CameraLensDirection? direction}) async {
    try {
      final previous = _camera;
      _camera = null;
      await previous?.dispose();
      final available = await availableCameras();
      if (available.isEmpty) {
        throw StateError('Không tìm thấy camera trên thiết bị.');
      }
      final wantedDirection = direction ?? _cameraDirection;
      final selected = available.firstWhere(
        (camera) => camera.lensDirection == wantedDirection,
        orElse: () => available.first,
      );
      _cameraDirection = selected.lensDirection;
      final controller = CameraController(
        selected,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _cameraLoading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _cameraLoading = false;
          _error = 'Không mở được camera. Hãy kiểm tra quyền máy ảnh.';
        });
      }
    }
  }

  Future<void> _restoreQueue() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = prefs.getStringList(queueStorageKey) ?? const [];
    final loaded = <QueuedPhoto>[];
    for (final row in rows) {
      try {
        loaded.add(
          QueuedPhoto.fromJson(jsonDecode(row) as Map<String, dynamic>),
        );
      } catch (_) {
        /* bỏ bản ghi lỗi */
      }
    }
    if (mounted) setState(() => _queue = loaded);
  }

  Future<void> _persistQueue(List<QueuedPhoto> value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      queueStorageKey,
      value.map((item) => jsonEncode(item.toJson())).toList(),
    );
    if (mounted) setState(() => _queue = value);
  }

  Future<void> _loadBooks() async {
    final client = _client;
    final user = _user;
    if (client == null || user == null) {
      if (mounted) {
        setState(() {
          _books = const [];
          _selectedBook = null;
        });
      }
      return;
    }
    setState(() {
      _booksBusy = true;
      _error = null;
    });
    try {
      final owned = await client
          .from('books')
          .select('id,title,cover_color')
          .eq('owner_id', user.id)
          .order('created_at');
      final membershipRows = await client
          .from('book_members')
          .select('book_id,role');
      final memberships = List<Map<String, dynamic>>.from(membershipRows);
      final roles = <String, String>{
        for (final row in memberships)
          row['book_id'] as String: row['role'] as String,
      };
      final sharedIds = roles.keys.toList();
      final shared = sharedIds.isEmpty
          ? <Map<String, dynamic>>[]
          : List<Map<String, dynamic>>.from(
              await client
                  .from('books')
                  .select('id,title,cover_color')
                  .inFilter('id', sharedIds),
            );
      final books = <MemoryBook>[
        ...List<Map<String, dynamic>>.from(owned)
            .map((row) => MemoryBook.fromMap(row, owner: 'Sổ của tôi')),
        ...shared.map(
          (row) => MemoryBook.fromMap(
            row,
            owner: roles[row['id']] == 'editor'
                ? 'Được mời · Có thể sửa'
                : 'Được mời · Chỉ xem',
          ),
        ),
      ];
      if (mounted) {
        setState(() {
          _books = books;
          if (_selectedBook != null &&
              !books.any((book) => book.id == _selectedBook!.id)) {
            _selectedBook = null;
          }
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Không tải được danh sách sổ: $error');
      }
    } finally {
      if (mounted) setState(() => _booksBusy = false);
    }
  }

  Future<void> _signIn() async {
    final client = _client;
    if (client == null) return;
    setState(() {
      _authBusy = true;
      _error = null;
    });
    try {
      await client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: callbackUrl,
        authScreenLaunchMode: LaunchMode.externalApplication,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Không mở được đăng nhập Google: $error');
      }
    } finally {
      if (mounted) setState(() => _authBusy = false);
    }
  }

  Future<void> _createBookSheet() async {
    if (_user == null || _client == null) {
      _toast('Đăng nhập trước khi tạo sổ.');
      return;
    }
    final formKey = GlobalKey<FormState>();
    final titleController = TextEditingController();
    final descriptionController = TextEditingController();
    const covers = <String, Color>{
      'fern': Color(0xFF537968),
      'peach': Color(0xFFBD817D),
      'lake': Color(0xFF63859A),
      'ochre': Color(0xFFC69551),
      'cocoa': Color(0xFF806257),
    };
    var selectedCover = 'fern';
    final draft = await showModalBottomSheet<BookDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            22,
            16,
            22,
            MediaQuery.viewInsetsOf(context).bottom + 26,
          ),
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(child: _sheetHandle),
                  const SizedBox(height: 20),
                  const Text(
                    'Tạo cuốn sổ mới',
                    style: TextStyle(
                      color: ink,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 18),
                  TextFormField(
                    controller: titleController,
                    autofocus: true,
                    maxLength: 80,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _inputDecoration(
                      'Tên cuốn sổ',
                      Icons.menu_book_rounded,
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Nhập tên cuốn sổ.'
                        : null,
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: descriptionController,
                    maxLength: 200,
                    minLines: 1,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _inputDecoration(
                      'Mô tả (không bắt buộc)',
                      Icons.notes_rounded,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'MÀU BÌA',
                    style: TextStyle(
                      color: muted,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                      fontFamily: 'sans-serif',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    children: covers.entries.map((entry) {
                      final selected = selectedCover == entry.key;
                      return GestureDetector(
                        onTap: () =>
                            setSheetState(() => selectedCover = entry.key),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: entry.value,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected ? ink : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                          child: selected
                              ? const Icon(
                                  Icons.check_rounded,
                                  color: Colors.white,
                                  size: 20,
                                )
                              : null,
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () {
                        if (formKey.currentState?.validate() != true) return;
                        Navigator.pop(
                          sheetContext,
                          BookDraft(
                            titleController.text.trim(),
                            descriptionController.text.trim(),
                            selectedCover,
                          ),
                        );
                      },
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Tạo sổ'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: green,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    titleController.dispose();
    descriptionController.dispose();
    if (draft == null || !mounted) return;
    setState(() {
      _creatingBook = true;
      _error = null;
    });
    try {
      final row = await _client!
          .from('books')
          .insert({
            'title': draft.title,
            'description': draft.description,
            'cover_color': draft.coverColor,
          })
          .select('id,title,cover_color')
          .single();
      final book = MemoryBook.fromMap(row, owner: 'Sổ của tôi');
      if (mounted) {
        setState(() {
          _books = [..._books, book];
          _selectedBook = book;
        });
      }
      _toast('Đã tạo sổ và chọn làm nơi lưu ảnh.');
    } catch (error) {
      if (mounted) setState(() => _error = 'Chưa tạo được sổ. Hãy thử lại.');
    } finally {
      if (mounted) setState(() => _creatingBook = false);
    }
  }

  Future<void> _settingsSheet() async {
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: _sheetHandle),
              const SizedBox(height: 20),
              const Text(
                'Cài đặt',
                style: TextStyle(
                  color: ink,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 14),
              if (_user != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    backgroundColor: Color(0xFFE5D6C1),
                    child: Icon(Icons.person_outline_rounded, color: green),
                  ),
                  title: const Text(
                    'Tài khoản Google',
                    style: TextStyle(color: ink, fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    _user!.email ?? 'Đã đăng nhập',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(
                  Icons.system_update_alt_rounded,
                  color: green,
                ),
                title: const Text('Cập nhật ứng dụng'),
                subtitle: Text(
                  'Phiên bản ${info.version} · Tải APK và mở cài đặt',
                ),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(_checkForRelease(manual: true));
                },
              ),
              if (_user != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.logout_rounded, color: clay),
                  title: const Text('Đăng xuất', style: TextStyle(color: clay)),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(_signOut());
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _signOut() async {
    await _client?.auth.signOut();
    if (mounted) {
      setState(() {
        _books = const [];
        _selectedBook = null;
      });
    }
  }

  static Widget get _sheetHandle => Container(
    width: 42,
    height: 4,
    decoration: BoxDecoration(
      color: const Color(0xFFDCCDB8),
      borderRadius: BorderRadius.circular(8),
    ),
  );

  InputDecoration _inputDecoration(String label, IconData icon) =>
      InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 19, color: muted),
        filled: true,
        fillColor: const Color(0xFFFFFCF5),
        counterStyle: const TextStyle(
          fontFamily: 'sans-serif',
          fontSize: 10,
          color: muted,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFFE3D7C4)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFFE3D7C4)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: green, width: 1.5),
        ),
      );

  Future<void> _capture({XFile? fromGallery}) async {
    final book = _selectedBook;
    if (book == null) {
      _toast('Chọn một cuốn sổ trước nhé.');
      return;
    }
    if (!book.canEdit) {
      _toast('Sổ này chỉ cho phép xem.');
      return;
    }
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final source = fromGallery ?? await _camera?.takePicture();
      if (source == null) throw StateError('Chưa nhận được ảnh.');
      final capturedAt = DateTime.now();
      final folder = await getApplicationDocumentsDirectory();
      final id = capturedAt.microsecondsSinceEpoch.toString();
      final savedPath = path.join(
        folder.path,
        'capture-$id${path.extension(source.path).isEmpty ? '.jpg' : path.extension(source.path)}',
      );
      await File(source.path).copy(savedPath);
      final item = QueuedPhoto(
        id: id,
        filePath: savedPath,
        bookId: book.id,
        capturedAt: capturedAt,
      );
      await _persistQueue([..._queue, item]);
      _toast('Đã lưu ảnh vào hàng đợi.');
    } catch (error) {
      _toast('Chưa lưu được ảnh. Thử lại nhé.');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickPhoto() async {
    final book = _selectedBook;
    if (book == null) {
      _toast('Chọn cuốn sổ trước khi thêm ảnh.');
      return;
    }
    if (!book.canEdit) {
      _toast('Sổ này chỉ cho phép xem.');
      return;
    }
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 94,
      );
      if (photo != null) await _capture(fromGallery: photo);
    } catch (_) {
      _toast('Không mở được thư viện ảnh.');
    }
  }

  int _compareVersions(String left, String right) {
    List<int> parts(String value) => value
        .replaceFirst(RegExp(r'^(android-)?[vV]'), '')
        .split(RegExp(r'[.+-]'))
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    final a = parts(left);
    final b = parts(right);
    for (var i = 0; i < (a.length > b.length ? a.length : b.length); i++) {
      final first = i < a.length ? a[i] : 0;
      final second = i < b.length ? b[i] : 0;
      if (first != second) return first.compareTo(second);
    }
    return 0;
  }

  Future<void> _checkForRelease({bool manual = false}) async {
    try {
      final response = await http
          .get(
            Uri.https(
              'api.github.com',
              '/repos/duytienkaka/memory-book/releases/latest',
            ),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return;
      final release = jsonDecode(response.body) as Map<String, dynamic>;
      final tag = release['tag_name'] as String?;
      if (tag == null) return;
      final installed = (await PackageInfo.fromPlatform()).version;
      if (_compareVersions(tag, installed) <= 0 || !mounted) {
        if (manual && mounted) _toast('Bạn đang dùng phiên bản mới nhất.');
        return;
      }
      final assets = (release['assets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>();
      final apk = assets
          .where((asset) => (asset['name'] as String? ?? '').endsWith('.apk'))
          .firstOrNull;
      final destination = Platform.isAndroid
          ? Uri.tryParse(apk?['browser_download_url'] as String? ?? '')
          : Uri.tryParse(release['html_url'] as String? ?? '');
      if (destination == null || !destination.hasScheme) return;
      if (!mounted) return;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: paper,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(26),
          ),
          title: const Text(
            'Có bản cập nhật mới',
            style: TextStyle(color: ink, fontWeight: FontWeight.w800),
          ),
          content: Text(
            Platform.isAndroid
                ? 'Phiên bản $tag đã sẵn sàng. App sẽ tải APK rồi mở trình cài đặt Android.'
                : 'Phiên bản $tag đã sẵn sàng. Mở trang phát hành để cập nhật ứng dụng.',
            style: const TextStyle(height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Để sau'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                if (Platform.isAndroid) {
                  unawaited(_downloadAndInstall(destination, tag));
                } else {
                  unawaited(
                    launchUrl(
                      destination,
                      mode: LaunchMode.externalApplication,
                    ),
                  );
                }
              },
              child: Text(Platform.isAndroid ? 'Tải và cài đặt' : 'Mở bản mới'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (manual && mounted) {
        _toast('Chưa kiểm tra được cập nhật. Thử lại sau.');
      }
    }
  }

  Future<void> _downloadAndInstall(Uri source, String version) async {
    final progress = ValueNotifier<double?>(null);
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    final progressDialog = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return ValueListenableBuilder<double?>(
          valueListenable: progress,
          builder: (context, value, _) => AlertDialog(
            backgroundColor: paper,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(value: value, color: green),
                const SizedBox(height: 18),
                Text(
                  value == null
                      ? 'Đang tải bản $version…'
                      : 'Đang tải bản $version… ${(value * 100).round()}%',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    final client = http.Client();
    IOSink? sink;
    try {
      final request = http.Request('GET', source);
      request.headers['Accept'] = 'application/octet-stream';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HttpException('Tải APK thất bại (${response.statusCode}).');
      }
      final directory = await getTemporaryDirectory();
      final apk = File(path.join(directory.path, 'sokyniem-update.apk'));
      sink = apk.openWrite();
      final total = response.contentLength ?? 0;
      var received = 0;
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) progress.value = received / total;
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (received == 0 || !await apk.exists()) {
        throw const FileSystemException('APK tải về rỗng.');
      }
      if (rootNavigator.mounted) rootNavigator.pop();
      await progressDialog;
      if (!mounted) return;
      final result = await OpenFilex.open(apk.path);
      if (result.type != ResultType.done) {
        throw StateError(result.message);
      }
      _toast('Android sẽ yêu cầu bạn xác nhận cài đặt bản cập nhật.');
    } catch (_) {
      await sink?.close();
      if (rootNavigator.mounted) rootNavigator.pop();
      if (mounted) _toast('Chưa tải hoặc mở được APK. Hãy thử lại sau.');
    } finally {
      client.close();
      progress.dispose();
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: const TextStyle(fontFamily: 'sans-serif'),
          ),
        ),
      );
  }

  String _inviteCode(String source) {
    final uri = Uri.tryParse(source.trim());
    if (uri == null || !uri.hasScheme) return source.trim();
    return uri.queryParameters['invite'] ??
        uri.queryParameters['code'] ??
        uri.pathSegments.lastOrNull ??
        source.trim();
  }

  Future<void> _previewInvite(String rawCode) async {
    final client = _client;
    if (client == null || _user == null) {
      _toast('Đăng nhập Google trước khi nhận lời mời.');
      return;
    }
    final code = _inviteCode(rawCode);
    if (code.isEmpty) {
      _toast('Nhập mã mời để tiếp tục.');
      return;
    }
    try {
      final result = await client.rpc(
        'preview_invite',
        params: {'invite_code': code},
      );
      final invite = result is List
          ? (result.isEmpty ? null : result.first as Map<String, dynamic>)
          : result as Map<String, dynamic>?;
      if (invite == null) {
        throw StateError('Mã mời không hợp lệ hoặc đã hết hạn.');
      }
      if (!mounted) return;
      final accept = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: paper,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          title: const Text(
            'Lời mời vào sổ',
            style: TextStyle(color: ink, fontWeight: FontWeight.w800),
          ),
          content: Text(
            '“${invite['title']}”\nChủ sổ: ${invite['owner_name']}\nQuyền: ${invite['role'] == 'editor' ? 'Có thể chỉnh sửa' : 'Chỉ xem'}',
            style: const TextStyle(height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Để sau'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Tham gia sổ'),
            ),
          ],
        ),
      );
      if (accept == true) {
        await client.rpc(
          'respond_to_invite',
          params: {'invite_code': code, 'accept_invite': true},
        );
        await _loadBooks();
        _toast('Đã thêm cuốn sổ vào giá sách của bạn.');
      }
    } catch (error) {
      _toast('Không mở được lời mời: $error');
    }
  }

  Future<void> _inviteSheet() async {
    final controller = TextEditingController();
    var scannerOpen = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            22,
            14,
            22,
            MediaQuery.viewInsetsOf(context).bottom + 28,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCCDB8),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                scannerOpen ? 'Quét mã lời mời' : 'Thêm sổ được mời',
                style: const TextStyle(
                  color: ink,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                scannerOpen ? 'Đưa mã QR vào khung hình.' : 'Quét mã QR từ chủ sổ hoặc nhập mã mời để xem quyền trước khi tham gia.',
                style: const TextStyle(color: muted, height: 1.45),
              ),
              const SizedBox(height: 16),
              if (scannerOpen)
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: SizedBox(
                    height: 330,
                    child: MobileScanner(
                      onDetect: (capture) {
                        final code = capture.barcodes.firstOrNull?.rawValue;
                        if (code != null) {
                          Navigator.pop(context);
                          unawaited(_previewInvite(code));
                        }
                      },
                    ),
                  ),
                )
              else ...[
                OutlinedButton.icon(
                  onPressed: () => setSheetState(() => scannerOpen = true),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('Quét mã QR'),
                  style: _softButtonStyle,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'MÃ MỜI',
                    hintText: 'Dán hoặc nhập mã',
                    border: OutlineInputBorder(),
                    filled: true,
                    fillColor: Color(0xFFFFFCF5),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () {
                      Navigator.pop(context);
                      unawaited(_previewInvite(controller.text));
                    },
                    child: const Text('Xem lời mời'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    controller.dispose();
  }

  Future<void> _showQueue() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCCDB8),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Ảnh chờ đồng bộ',
                      style: TextStyle(
                        color: ink,
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Text(
                    '${_queue.length} ảnh',
                    style: const TextStyle(color: muted),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_queue.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      'Chưa có ảnh nào trong hàng đợi.',
                      style: TextStyle(color: muted),
                    ),
                  ),
                ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _queue.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final photo = _queue[index];
                    final book = _books
                        .where((item) => item.id == photo.bookId)
                        .firstOrNull;
                    return Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFCF5),
                        borderRadius: BorderRadius.circular(17),
                      ),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.file(
                              File(photo.filePath),
                              width: 64,
                              height: 64,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) =>
                                  Container(
                                    width: 64,
                                    height: 64,
                                    color: const Color(0xFFEDE2D1),
                                    child: const Icon(
                                      Icons.broken_image_outlined,
                                    ),
                                  ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  book?.title ?? 'Sổ đã chọn',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: ink,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  'Đã chụp · ${photo.capturedAt.day}/${photo.capturedAt.month}/${photo.capturedAt.year} lúc ${photo.capturedAt.hour.toString().padLeft(2, '0')}:${photo.capturedAt.minute.toString().padLeft(2, '0')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: muted, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.schedule_rounded,
                            size: 18,
                            color: clay,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              if (_queue.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text(
                    'Ảnh đang được giữ riêng trong bộ nhớ ứng dụng; chưa tải lên Drive.',
                    style: TextStyle(color: muted, fontSize: 12, height: 1.4),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  ButtonStyle get _softButtonStyle => OutlinedButton.styleFrom(
    foregroundColor: green,
    minimumSize: const Size.fromHeight(48),
    side: const BorderSide(color: Color(0xFFDCCDB8)),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
  );

  @override
  Widget build(BuildContext context) {
    final user = _user;
    final selected = _selectedBook;
    final canCapture =
        selected != null &&
        selected.canEdit &&
        !_capturing &&
        (_camera?.value.isInitialized ?? false);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: ink,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: const Icon(
                      Icons.menu_book_rounded,
                      color: paper,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Sổ Kỷ Niệm',
                      style: TextStyle(
                        color: ink,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (user != null)
                    IconButton(
                      tooltip: 'Nhận lời mời',
                      onPressed: _inviteSheet,
                      icon: const Icon(
                        Icons.qr_code_scanner_rounded,
                        color: green,
                      ),
                    ),
                  IconButton(
                    tooltip: 'Cài đặt',
                    onPressed: _settingsSheet,
                    icon: const Icon(Icons.settings_outlined, color: green),
                  ),
                ],
              ),
              if (user == null && _client != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFCF5),
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(color: const Color(0xFFE6D8C4)),
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Đăng nhập để mở giá sách',
                          style: TextStyle(
                            color: ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: _authBusy ? null : _signIn,
                        icon: _authBusy
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.login_rounded, size: 17),
                        label: const Text('Google'),
                        style: FilledButton.styleFrom(
                          foregroundColor: green,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                ),
              if (user == null && _client == null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFE5D8),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'Chưa có cấu hình tài khoản.',
                    style: TextStyle(color: ink, fontSize: 12),
                  ),
                ),
              if (_error != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFE5D8),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    _error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF96483A),
                      fontSize: 12,
                    ),
                  ),
                ),
              Expanded(child: _cameraView()),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Chọn sổ',
                      style: TextStyle(
                        color: ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Text(
                    _todayLabel,
                    style: const TextStyle(
                      color: muted,
                      fontSize: 12,
                      fontFamily: 'sans-serif',
                    ),
                  ),
                  if (_booksBusy || _creatingBook) ...[
                    const SizedBox(width: 10),
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: green,
                      ),
                    ),
                  ],
                  if (user != null) ...[
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Tạo sổ mới',
                      onPressed: _creatingBook ? null : _createBookSheet,
                      visualDensity: VisualDensity.compact,
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFFE7EEDF),
                        foregroundColor: green,
                      ),
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 7),
              SizedBox(
                height: 66,
                child: user == null
                    ? _emptyBookPicker(
                        'Đăng nhập để chọn sổ',
                        Icons.lock_outline_rounded,
                      )
                    : _books.isEmpty && _booksBusy
                    ? _emptyBookPicker(
                        'Đang tải sổ…',
                        Icons.hourglass_empty_rounded,
                      )
                    : _books.isEmpty
                    ? _emptyBookPicker(
                        'Tạo cuốn sổ đầu tiên',
                        Icons.library_add_rounded,
                        onTap: _createBookSheet,
                      )
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _books.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final book = _books[index];
                          return GestureDetector(
                            onTap: () => setState(() => _selectedBook = book),
                            child: _bookCard(
                              book,
                              selected: book.id == selected?.id,
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _action(
                    Icons.photo_library_outlined,
                    'Thư viện',
                    selected == null || !selected.canEdit ? null : _pickPhoto,
                  ),
                  Semantics(
                    button: true,
                    enabled: canCapture,
                    label: selected == null
                        ? 'Chọn sổ trước khi chụp'
                        : 'Chụp ảnh vào ${selected.title}',
                    child: GestureDetector(
                      onTap: canCapture ? () => unawaited(_capture()) : null,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 78,
                        height: 78,
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected == null
                                ? const Color(0xFFC8BDAE)
                                : const Color(0xFF839A81),
                            width: 2.5,
                          ),
                        ),
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFFFFCF5),
                            border: Border.all(
                              color: selected == null
                                  ? const Color(0xFFE7DED0)
                                  : const Color(0xFFE1CCB0),
                              width: 3,
                            ),
                          ),
                          child: _capturing
                              ? const Padding(
                                  padding: EdgeInsets.all(20),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: green,
                                  ),
                                )
                              : selected == null
                              ? const Icon(
                                  Icons.lock_outline_rounded,
                                  color: Color(0xFFAA9C88),
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                  _action(
                    Icons.cloud_upload_outlined,
                    'Hàng đợi${_queue.isEmpty ? '' : ' · ${_queue.length}'}',
                    _showQueue,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _todayLabel {
    final today = DateTime.now();
    return 'Hôm nay · ${today.day} thg ${today.month}';
  }

  Widget _emptyBookPicker(String label, IconData icon, {VoidCallback? onTap}) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: const Color(0xFFFFFCF5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE3D7C4)),
          ),
          child: Row(
            children: [
              Icon(icon, color: muted, size: 19),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    color: muted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onTap != null) const Icon(Icons.add_rounded, color: green),
            ],
          ),
        ),
      );
  Widget _cameraView() {
    final camera = _camera;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF3D443C),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: Colors.white, width: 3),
        boxShadow: const [
          BoxShadow(
            color: Color(0x223C4A3E),
            blurRadius: 20,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (camera != null && camera.value.isInitialized)
            CameraPreview(camera)
          else if (_cameraLoading)
            const Center(child: CircularProgressIndicator(color: paper))
          else
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.photo_camera_back_outlined,
                      color: paper,
                      size: 35,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _error ?? 'Camera chưa sẵn sàng',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: paper),
                    ),
                  ],
                ),
              ),
            ),
          Positioned(
            left: 14,
            top: 14,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0x990D1D18),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                'Hôm nay · ${DateTime.now().day}/${DateTime.now().month}',
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'sans-serif',
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          Positioned(
            right: 14,
            top: 12,
            child: IconButton.filledTonal(
              onPressed: () => unawaited(
                _initializeCamera(
                  direction: _cameraDirection == CameraLensDirection.back
                      ? CameraLensDirection.front
                      : CameraLensDirection.back,
                ),
              ),
              icon: const Icon(Icons.cameraswitch_rounded),
              style: IconButton.styleFrom(
                backgroundColor: const Color(0x99FFFFFF),
                foregroundColor: ink,
              ),
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: 14,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: Container(
                key: ValueKey(_selectedBook?.id ?? 'no-book'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xDDFFF9EF),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(
                      _selectedBook == null || !_selectedBook!.canEdit
                          ? Icons.menu_book_outlined
                          : Icons.check_circle_rounded,
                      color: _selectedBook?.color ?? muted,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _selectedBook == null
                            ? 'Chọn sổ bên dưới để chụp'
                            : !_selectedBook!.canEdit
                            ? 'Sổ này chỉ có thể xem'
                            : 'Chụp vào ${_selectedBook!.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bookCard(MemoryBook book, {required bool selected}) => Container(
    width: 224,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
    decoration: BoxDecoration(
      color: selected
          ? book.color.withValues(alpha: .12)
          : const Color(0xFFFFFCF5),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(
        color: selected ? book.color : const Color(0xFFE3D7C4),
        width: selected ? 1.6 : 1,
      ),
    ),
    child: Row(
      children: [
        Container(
          width: 9,
          height: 38,
          decoration: BoxDecoration(
            color: book.color,
            borderRadius: BorderRadius.circular(7),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                book.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                book.owner,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: muted,
                  fontSize: 10,
                  fontFamily: 'sans-serif',
                ),
              ),
            ],
          ),
        ),
        if (selected)
          Icon(Icons.check_circle_rounded, color: book.color, size: 18),
      ],
    ),
  );

  Widget _action(IconData icon, String label, VoidCallback? onTap) => SizedBox(
    width: 104,
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: muted,
        padding: const EdgeInsets.symmetric(vertical: 8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 21),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, fontFamily: 'sans-serif'),
          ),
        ],
      ),
    ),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final camera = _camera;
    if (camera == null || !camera.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      unawaited(camera.dispose());
      _camera = null;
    }
    if (state == AppLifecycleState.resumed) unawaited(_initializeCamera());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_authSubscription?.cancel());
    unawaited(_camera?.dispose());
    super.dispose();
  }
}
