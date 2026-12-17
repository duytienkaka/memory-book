import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

import 'book_album.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const callbackUrl = 'sokyniem://auth/callback';
const queueStorageKey = 'sokyniem.photo-queue.v1';
const googleDriveScope = 'https://www.googleapis.com/auth/drive.file';

String _uploadId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

const paper = Color(0xFFFBF8EF);
const cameraCanvas = Color(0xFF142620);
const cameraTile = Color(0xFF263B31);
const cameraGold = Color(0xFFEFC880);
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
    required this.uploadId,
    this.userId,
  });
  final String id;
  final String filePath;
  final String bookId;
  final DateTime capturedAt;
  final String uploadId;
  final String? userId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'filePath': filePath,
    'bookId': bookId,
    'capturedAt': capturedAt.toIso8601String(),
    'uploadId': uploadId,
    'userId': userId,
  };

  factory QueuedPhoto.fromJson(Map<String, dynamic> value) => QueuedPhoto(
    id: value['id'] as String,
    filePath: value['filePath'] as String,
    bookId: value['bookId'] as String,
    capturedAt: DateTime.parse(value['capturedAt'] as String),
    uploadId: value['uploadId'] as String? ?? _uploadId(),
    userId: value['userId'] as String?,
  );
}

class CapturePage extends StatefulWidget {
  const CapturePage({super.key});

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> with WidgetsBindingObserver {
  CameraController? _camera;
  int _cameraEpoch = 0;
  StreamSubscription<AuthState>? _authSubscription;
  String? _driveRegistrationToken;
  String? _driveRegistrationUser;
  Future<void>? _driveRegistration;
  List<MemoryBook> _books = const [];
  List<QueuedPhoto> _queue = const [];
  SharedPreferences? _preferences;
  Future<void> _queueWrite = Future<void>.value();
  final Set<String> _scheduledUploads = {};
  final ValueNotifier<int> _queueChanges = ValueNotifier(0);
  String? _sendingPhoto;
  final Map<String, String> _uploadErrors = {};
  bool _cameraLoading = true;
  bool _albumOpen = false;
  CameraLensDirection _cameraDirection = CameraLensDirection.back;
  bool _capturing = false;
  bool _uploading = false;
  bool _queueReady = false;
  bool _authBusy = false;
  bool _booksBusy = false;
  bool _creatingBook = false;
  String? _error;
  SupabaseClient? get _client =>
      supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty
      ? Supabase.instance.client
      : null;
  User? get _user => _client?.auth.currentUser;
  List<QueuedPhoto> get _visibleQueue => _queue
      .where(
        (photo) =>
            _user != null &&
            (photo.userId == _user!.id ||
                photo.userId == null &&
                    _books.any(
                      (book) => book.id == photo.bookId && book.canEdit,
                    )),
      )
      .toList();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
    unawaited(_restoreQueue());
    unawaited(_checkForRelease());
    if (_client != null) {
      _authSubscription = _client!.auth.onAuthStateChange.listen((auth) {
        final session = auth.session;
        if (session == null) {
          _driveRegistrationToken = null;
          _driveRegistrationUser = null;
          _driveRegistration = null;
        } else {
          _registerLoginDrive(session);
        }
        if (mounted) setState(() {});
        unawaited(_loadBooks());
      });
      unawaited(_loadBooks());
    }
  }

  Future<void> _initializeCamera({CameraLensDirection? direction}) async {
    final epoch = ++_cameraEpoch;
    if (mounted) {
      setState(() {
        _cameraLoading = true;
        _error = null;
      });
    }
    CameraController? pending;
    try {
      final previous = _camera;
      _camera = null;
      await previous?.dispose();
      final available = await availableCameras();
      if (!mounted || epoch != _cameraEpoch) return;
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
      pending = controller;
      await controller.initialize();
      if (!mounted || epoch != _cameraEpoch) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _cameraLoading = false;
      });
    } catch (error) {
      await pending?.dispose();
      if (mounted && epoch == _cameraEpoch) {
        setState(() {
          _cameraLoading = false;
          _error = 'Không mở được camera. Hãy kiểm tra quyền máy ảnh.';
        });
      }
    }
  }

  Future<void> _restoreQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _preferences = prefs;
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
      await _persistQueue(loaded);
      if (mounted) setState(() => _queueReady = true);
    } catch (_) {
      _toast('Không mở được hàng đợi ảnh. Hãy khởi động lại ứng dụng.');
    }
  }

  Future<void> _persistQueue(List<QueuedPhoto> value) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setStringList(
      queueStorageKey,
      value.map((item) => jsonEncode(item.toJson())).toList(),
    );
    if (!saved) throw StateError('Không lưu được hàng đợi ảnh.');
    if (mounted) {
      setState(() => _queue = value);
      _queueChanges.value++;
    } else {
      _queue = value;
    }
  }

  Future<void> _changeQueue(
    List<QueuedPhoto> Function(List<QueuedPhoto>) update,
  ) {
    final write = _queueWrite.then((_) => _persistQueue(update(_queue)));
    _queueWrite = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }

  Future<void> _loadBooks() async {
    final client = _client;
    final user = _user;
    if (client == null || user == null) {
      if (mounted) {
        setState(() {
          _books = const [];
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
      if (mounted && _user?.id == user.id) {
        setState(() {
          _books = books;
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

  Future<void> _openAlbum() async {
    final client = _client;
    final user = _user;
    if (client == null || user == null) {
      _toast('Đăng nhập để xem album.');
      return;
    }
    if (_albumOpen || _capturing) return;
    setState(() => _albumOpen = true);
    try {
      // Refresh access before listing books, including invitations accepted elsewhere.
      await _loadBooks();
      if (!mounted || _user?.id != user.id) return;
      _cameraEpoch++;
      final currentCamera = _camera;
      setState(() {
        _camera = null;
        _cameraLoading = true;
      });
      await currentCamera?.dispose();
      if (!mounted || _user?.id != user.id) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => BookAlbumPage(
            books: _books
                .map(
                  (book) =>
                      AlbumBook(book.id, book.title, book.owner, book.color),
                )
                .toList(),
            client: client,
            projectUrl: supabaseUrl,
            publishableKey: supabaseKey,
            userId: user.id,
          ),
        ),
      );
    } catch (_) {
      _toast('Chưa mở được album. Hãy thử lại.');
    } finally {
      if (mounted) {
        setState(() => _albumOpen = false);
        if (_camera == null &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          unawaited(_initializeCamera());
        }
      }
    }
  }

  void _registerLoginDrive(Session session) {
    final token = session.providerRefreshToken;
    if (token == null || token.isEmpty || token == _driveRegistrationToken) {
      return;
    }
    _driveRegistrationToken = token;
    _driveRegistrationUser = session.user.id;
    _driveRegistration =
        _driveAction('login-drive', {
          'refreshToken': token,
        }, session: session).then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {
            if (mounted && _driveRegistrationToken == token) {
              _toast(
                'Bạn đã đăng nhập. Có thể cấp lại quyền Drive trong Cài đặt.',
              );
            }
          },
        );
  }

  Future<void> _driveAction(
    String action,
    Map<String, String> body, {
    Session? session,
  }) async {
    final auth = session ?? _client?.auth.currentSession;
    if (auth == null) throw StateError('Hãy đăng nhập lại.');
    final url = Uri.parse('$supabaseUrl/functions/v1/drive')
        .replace(queryParameters: {'action': action});
    final response = await http
        .post(
          url,
          headers: {
            'Authorization': 'Bearer ${auth.accessToken}',
            'apikey': supabaseKey,
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 45));
    if (response.statusCode != 200) {
      throw StateError('Chưa thiết lập được Drive.');
    }
  }

  Future<void> _signIn({bool withDrive = true}) async {
    final client = _client;
    if (client == null) return;
    setState(() {
      _authBusy = true;
      _error = null;
    });
    try {
      final email = _user?.email;
      await client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: callbackUrl,
        authScreenLaunchMode: LaunchMode.externalApplication,
        scopes: withDrive ? googleDriveScope : null,
        queryParams: withDrive
            ? {
                'access_type': 'offline',
                'prompt': 'consent select_account',
                'login_hint': ?email,
              }
            : {'prompt': 'select_account'},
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
        });
      }
      try {
        if (_driveRegistrationUser == _user?.id) await _driveRegistration;
        await _driveAction('book-folder', {'bookId': book.id});
        _toast('Đã tạo sổ và thư mục Google Drive.');
      } catch (_) {
        _toast('Đã tạo sổ. Bạn có thể cấp quyền Google Drive trong Cài đặt.');
      }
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
              if (_user != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.cloud_outlined, color: green),
                  title: const Text('Cấp quyền Google Drive'),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(_signIn());
                  },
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
    final user = _user;
    if (user == null || _capturing || _albumOpen || !_queueReady) return;
    setState(() => _capturing = true);
    final capturedAt = DateTime.now();
    try {
      final source = fromGallery ?? await _camera?.takePicture();
      if (source == null) throw StateError('Chưa nhận được ảnh.');
      if (!mounted || _user?.id != user.id) return;
      final book = await _chooseDestination(source, capturedAt);
      if (book == null || !mounted || _user?.id != user.id) return;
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
        uploadId: _uploadId(),
        userId: user.id,
      );
      await _changeQueue((photos) => [...photos, item]);
      _scheduleUpload(item);
      try {
        await _preferences?.setString(
          'sokyniem.recent-book.${user.id}',
          book.id,
        );
      } catch (_) {
        // A preference error does not affect the queued photo.
      }
    } catch (error) {
      _toast('Chưa lưu được ảnh. Thử lại nhé.');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickPhoto() async {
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

  Future<MemoryBook?> _chooseDestination(XFile source, DateTime capturedAt) {
    final writable = _books.where((book) => book.canEdit).toList();
    final recentBook = _preferences?.getString(
      'sokyniem.recent-book.${_user?.id}',
    );
    final preferred = writable.indexWhere((book) => book.id == recentBook);
    if (preferred > 0) writable.insert(0, writable.removeAt(preferred));
    return showModalBottomSheet<MemoryBook>(
      context: context,
      isScrollControlled: true,
      backgroundColor: paper,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .78,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: _sheetHandle),
                const SizedBox(height: 16),
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: Image.file(
                        File(source.path),
                        width: 76,
                        height: 76,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Lưu vào sổ',
                            style: TextStyle(
                              color: ink,
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            '${capturedAt.day}/${capturedAt.month}/${capturedAt.year}',
                            style: const TextStyle(color: muted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Hủy',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: ink),
                    ),
                  ],
                ),
                const SizedBox(height: 13),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: writable.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final book = writable[index];
                      final recent = book.id == recentBook;
                      return ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        tileColor: recent
                            ? const Color(0xFFE6EBDE)
                            : const Color(0xFFF3EFE3),
                        leading: Container(
                          width: 34,
                          height: 42,
                          decoration: BoxDecoration(
                            color: book.color,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Icon(
                            Icons.menu_book_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                        ),
                        title: Text(
                          book.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          recent ? 'Dùng gần đây · ${book.owner}' : book.owner,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.pop(context, book),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _scheduleUpload(QueuedPhoto photo) {
    if (!mounted || photo.uploadId == _sendingPhoto) return;
    setState(() {
      _uploadErrors.remove(photo.uploadId);
      _scheduledUploads.add(photo.uploadId);
    });
    _queueChanges.value++;
    if (!_uploading) unawaited(_drainUploads());
  }

  Future<void> _drainUploads() async {
    setState(() => _uploading = true);
    try {
      while (mounted && _scheduledUploads.isNotEmpty) {
        final id = _scheduledUploads.first;
        _scheduledUploads.remove(id);
        final photo = _visibleQueue
            .where((item) => item.uploadId == id)
            .firstOrNull;
        if (photo == null) continue;
        setState(() => _sendingPhoto = id);
        _queueChanges.value++;
        final error = await _sendPhoto(photo);
        if (!mounted) break;
        setState(() {
          if (error != null) _uploadErrors[id] = error;
          _sendingPhoto = null;
        });
        _queueChanges.value++;
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<String?> _sendPhoto(QueuedPhoto photo) async {
    final session = _client?.auth.currentSession;
    if (session == null) return 'Hãy đăng nhập lại.';
    final client = http.Client();
    try {
      final file = File(photo.filePath);
      final type = switch (path.extension(photo.filePath).toLowerCase()) {
        '.png' => 'image/png',
        '.webp' => 'image/webp',
        '.gif' => 'image/gif',
        '.avif' => 'image/avif',
        _ => 'image/jpeg',
      };
      final day = photo.capturedAt.toIso8601String().split('T').first;
      final url = Uri.parse('$supabaseUrl/functions/v1/drive').replace(
        queryParameters: {
          'action': 'upload',
          'book': photo.bookId,
          'day': day,
          'id': photo.uploadId,
        },
      );
      final request = http.StreamedRequest('POST', url)
        ..headers.addAll({
          'Authorization': 'Bearer ${session.accessToken}',
          'apikey': supabaseKey,
          'Content-Type': type,
        })
        ..contentLength = await file.length();
      final sending = client.send(request);
      // Attach the stream and response listeners together so network errors
      // and local file errors both leave the queue entry available for retry.
      final results = await Future.wait([
        sending.then(http.Response.fromStream),
        file.openRead().pipe(request.sink),
      ], eagerError: true).timeout(const Duration(minutes: 2));
      final response = results.first as http.Response;
      final data = jsonDecode(response.body);
      if (response.statusCode != 200 ||
          data is! Map ||
          data['photoId'] is! String) {
        final message = data is Map ? data['error'] : null;
        return message is String ? message : 'Chưa gửi được ảnh. Hãy thử lại.';
      }
      await _changeQueue(
        (photos) =>
            photos.where((item) => item.uploadId != photo.uploadId).toList(),
      );
      try {
        await file.delete();
      } on FileSystemException {
        /* Android can clear it later. */
      }
      return null;
    } catch (_) {
      return 'Chưa gửi được ảnh. Hãy thử lại.';
    } finally {
      client.close();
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
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: _queueChanges,
        builder: (context, _, _) {
          final pending = _visibleQueue;
          return SafeArea(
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
                        '${pending.length} ảnh',
                        style: const TextStyle(color: muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (pending.isEmpty)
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
                      itemCount: pending.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final photo = pending[index];
                        final sending = _sendingPhoto == photo.uploadId;
                        final scheduled = _scheduledUploads.contains(
                          photo.uploadId,
                        );
                        final error = _uploadErrors[photo.uploadId];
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
                                      sending
                                          ? 'Đang gửi…'
                                          : scheduled
                                          ? 'Đang xếp hàng…'
                                          : error ?? 'Chờ gửi',
                                      style: TextStyle(
                                        color: error == null ? muted : clay,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (sending)
                                const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              else if (!scheduled)
                                IconButton(
                                  tooltip: 'Gửi lại ảnh',
                                  onPressed: () => _scheduleUpload(photo),
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    color: clay,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  if (pending.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text(
                        'Ảnh vẫn ở trên điện thoại cho đến khi gửi thành công.',
                        style: TextStyle(
                          color: muted,
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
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
    final signedIn = _user != null;
    final hasBook = _books.any((book) => book.canEdit);
    final cameraReady = _camera?.value.isInitialized ?? false;
    final canAdd =
        signedIn && _queueReady && !_capturing && !_albumOpen && hasBook;
    final canCapture = canAdd && cameraReady;
    final queue = _visibleQueue;
    final failed = queue.any(
      (photo) => _uploadErrors.containsKey(photo.uploadId),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: cameraCanvas,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: cameraCanvas,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.auto_stories_rounded,
                          color: cameraGold,
                          size: 24,
                        ),
                        const SizedBox(width: 9),
                        const Expanded(
                          child: Text(
                            'Sổ Kỷ Niệm',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: paper,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.6,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _capturing || _albumOpen
                              ? null
                              : _openAlbum,
                          style: TextButton.styleFrom(
                            foregroundColor: paper,
                            padding: const EdgeInsets.symmetric(horizontal: 7),
                          ),
                          icon: const Icon(
                            Icons.photo_album_outlined,
                            size: 19,
                          ),
                          label: const Text('Album'),
                        ),
                        IconButton(
                          tooltip: queue.isEmpty
                              ? 'Hàng đợi'
                              : 'Hàng đợi · ${queue.length} ảnh',
                          onPressed: _showQueue,
                          color: failed ? cameraGold : paper,
                          icon: Badge.count(
                            count: queue.length,
                            isLabelVisible: queue.isNotEmpty,
                            child: Icon(
                              failed
                                  ? Icons.cloud_off_outlined
                                  : Icons.cloud_queue_rounded,
                              size: 21,
                            ),
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Tùy chọn',
                          icon: const Icon(
                            Icons.more_horiz_rounded,
                            color: paper,
                          ),
                          color: paper,
                          onSelected: (choice) {
                            switch (choice) {
                              case 'new':
                                unawaited(_createBookSheet());
                              case 'invite':
                                unawaited(_inviteSheet());
                              case 'settings':
                                unawaited(_settingsSheet());
                            }
                          },
                          itemBuilder: (context) => [
                            if (signedIn)
                              PopupMenuItem(
                                value: 'new',
                                enabled: !_creatingBook,
                                child: const Text('Tạo sổ'),
                              ),
                            if (signedIn)
                              const PopupMenuItem(
                                value: 'invite',
                                child: Text('Nhận lời mời'),
                              ),
                            const PopupMenuItem(
                              value: 'settings',
                              child: Text('Cài đặt'),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Expanded(child: _cameraView(cameraReady)),
                    const SizedBox(height: 11),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _cameraAction(
                          Icons.photo_library_outlined,
                          'Thư viện',
                          canAdd ? _pickPhoto : null,
                        ),
                        Semantics(
                          label: 'Chụp ảnh',
                          button: true,
                          enabled: canCapture,
                          child: GestureDetector(
                            onTap: canCapture
                                ? () => unawaited(_capture())
                                : null,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              width: 74,
                              height: 74,
                              padding: const EdgeInsets.all(5),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: canCapture
                                      ? cameraGold
                                      : const Color(0xFF738079),
                                  width: 2,
                                ),
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: canCapture ? paper : cameraTile,
                                ),
                                child: _capturing
                                    ? const Padding(
                                        padding: EdgeInsets.all(20),
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: paper,
                                        ),
                                      )
                                    : Icon(
                                        Icons.camera_alt_outlined,
                                        color: canCapture
                                            ? ink
                                            : const Color(0xFFA9B5AD),
                                        size: 27,
                                      ),
                              ),
                            ),
                          ),
                        ),
                        _cameraAction(
                          Icons.cameraswitch_rounded,
                          'Đổi camera',
                          cameraReady && !_capturing
                              ? () => unawaited(
                                  _initializeCamera(
                                    direction:
                                        _cameraDirection ==
                                            CameraLensDirection.back
                                        ? CameraLensDirection.front
                                        : CameraLensDirection.back,
                                  ),
                                )
                              : null,
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (_error != null && cameraReady)
                      Text(
                        _error!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: cameraGold, fontSize: 12),
                      )
                    else if (_uploading)
                      Text(
                        'Đang gửi ${queue.length} ảnh',
                        style: const TextStyle(color: cameraGold, fontSize: 12),
                      )
                    else
                      const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cameraView(bool ready) {
    final camera = _camera;
    final now = DateTime.now();
    final frameColor = ready ? const Color(0xFF0E1B16) : cameraTile;
    final signedIn = _user != null;
    final hasBook = _books.any((book) => book.canEdit);
    return ClipRRect(
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(29),
        topRight: Radius.circular(29),
        bottomLeft: Radius.circular(29),
        bottomRight: Radius.circular(9),
      ),
      child: ColoredBox(
        color: frameColor,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (ready && camera != null)
              LayoutBuilder(
                builder: (context, constraints) {
                  final portrait =
                      MediaQuery.orientationOf(context) == Orientation.portrait;
                  final ratio = portrait
                      ? 1 / camera.value.aspectRatio
                      : camera.value.aspectRatio;
                  return FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: 340,
                      height: 340 / ratio,
                      child: CameraPreview(camera),
                    ),
                  );
                },
              )
            else if (_cameraLoading)
              const Center(child: CircularProgressIndicator(color: cameraGold))
            else
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.camera_alt_outlined,
                        color: cameraGold,
                        size: 34,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _error ?? 'Camera chưa sẵn sàng',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: paper, fontSize: 15),
                      ),
                      TextButton(
                        onPressed: () => unawaited(_initializeCamera()),
                        style: TextButton.styleFrom(
                          foregroundColor: cameraGold,
                        ),
                        child: const Text('Mở lại camera'),
                      ),
                    ],
                  ),
                ),
              ),
            Positioned(
              left: 14,
              top: 14,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xC0162720),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Text(
                    '${now.day.toString().padLeft(2, '0')} / ${now.month.toString().padLeft(2, '0')}',
                    style: const TextStyle(
                      color: paper,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ),
            if ((!signedIn && _client != null) || signedIn && !hasBook)
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: cameraGold,
                          foregroundColor: cameraCanvas,
                          minimumSize: const Size(0, 46),
                        ),
                        onPressed: signedIn
                            ? (_creatingBook || _booksBusy
                                  ? null
                                  : _createBookSheet)
                            : (_authBusy ? null : _signIn),
                        icon: Icon(
                          signedIn ? Icons.add_rounded : Icons.login_rounded,
                          size: 19,
                        ),
                        label: Text(
                          signedIn
                              ? (_booksBusy
                                    ? 'Đang tải sổ…'
                                    : 'Tạo sổ để lưu ảnh')
                              : (_authBusy
                                    ? 'Đang mở Google…'
                                    : 'Đăng nhập với Google'),
                        ),
                      ),
                      if (!signedIn)
                        TextButton(
                          onPressed: _authBusy
                              ? null
                              : () => unawaited(_signIn(withDrive: false)),
                          style: TextButton.styleFrom(
                            foregroundColor: paper,
                            backgroundColor: cameraCanvas,
                          ),
                          child: const Text('Chỉ đăng nhập'),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cameraAction(IconData icon, String label, VoidCallback? onTap) =>
      SizedBox(
        width: 89,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: paper,
            disabledForegroundColor: const Color(0xFFA4B0A9),
            padding: const EdgeInsets.symmetric(vertical: 8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: cameraTile,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(icon, size: 22),
                ),
              ),
              const SizedBox(height: 4),
              Text(label, maxLines: 1, style: const TextStyle(fontSize: 11)),
            ],
          ),
        ),
      );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _cameraEpoch++;
      final camera = _camera;
      _camera = null;
      unawaited(camera?.dispose());
    } else if (state == AppLifecycleState.resumed &&
        _camera == null &&
        !_albumOpen) {
      unawaited(_initializeCamera());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _queueChanges.dispose();
    unawaited(_authSubscription?.cancel());
    unawaited(_camera?.dispose());
    super.dispose();
  }
}
