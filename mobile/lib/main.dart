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
import 'journal_style.dart';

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
    theme: journalTheme(),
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
    return MemoryBook(
      id: row['id'] as String,
      title: row['title'] as String? ?? 'Sổ kỷ niệm',
      owner: owner,
      color:
          journalCoverColors[row['cover_color']] ?? journalCoverColors['fern']!,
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

  Future<Map<String, dynamic>> _driveAction(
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
    return jsonDecode(response.body) as Map<String, dynamic>;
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
    const colorLabels = {
      'fern': 'Xanh lá',
      'peach': 'Hồng đất',
      'lake': 'Xanh hồ',
      'lilac': 'Tím hoa cà',
      'ochre': 'Vàng đất',
      'cocoa': 'Nâu cacao',
    };
    var selectedCover = 'fern';
    Future<dynamic>? closing;
    final draft = await showModalBottomSheet<BookDraft>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        closing = ModalRoute.of(sheetContext)?.completed;
        return StatefulBuilder(
          builder: (context, setSheetState) => SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                MediaQuery.viewInsetsOf(context).bottom + 22,
              ),
              child: Form(
                key: formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    JournalHeading(
                      'Tạo sổ',
                      trailing: JournalBookCover(
                        color: journalCoverColors[selectedCover]!,
                      ),
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      controller: titleController,
                      maxLength: 80,
                      textInputAction: TextInputAction.next,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: 'Tên sổ'),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Nhập tên sổ.'
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: descriptionController,
                      maxLength: 200,
                      minLines: 1,
                      maxLines: 3,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Mô tả (không bắt buộc)',
                      ),
                    ),
                    const Text(
                      'Màu bìa',
                      style: TextStyle(color: ink, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: journalCoverColors.entries.map((entry) {
                        final selected = selectedCover == entry.key;
                        return Semantics(
                          selected: selected,
                          child: IconButton(
                            tooltip: colorLabels[entry.key]!,
                            onPressed: () =>
                                setSheetState(() => selectedCover = entry.key),
                            style: IconButton.styleFrom(
                              backgroundColor: entry.value,
                              foregroundColor: paper,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(13),
                              ),
                            ),
                            icon: Icon(
                              selected ? Icons.check_rounded : Icons.circle,
                              size: selected ? 21 : 7,
                              color: selected ? paper : Colors.transparent,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 22),
                    FilledButton(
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
                      child: const Text('Tạo sổ'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    await closing;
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

  Future<String> _currentDriveStatus() async {
    if (_driveRegistrationUser == _user?.id) await _driveRegistration;
    final status = (await _driveAction('drive-status', {}))['status'];
    if (status == 'linked' || status == 'unlinked' || status == 'reauthorize') {
      return status as String;
    }
    throw StateError('Chưa kiểm tra được quyền Drive.');
  }

  Future<void> _settingsSheet() async {
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    final email = _user?.email;
    Future<String>? permission = _user == null ? null : _currentDriveStatus();
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const JournalHeading('Cài đặt'),
                const SizedBox(height: 16),
                if (permission != null) ...[
                  Card(
                    margin: EdgeInsets.zero,
                    color: cream,
                    elevation: 0,
                    child: ListTile(
                      leading: const Icon(
                        Icons.account_circle_outlined,
                        color: green,
                      ),
                      title: Text(
                        email ?? 'Tài khoản Google',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  FutureBuilder<String>(
                    future: permission,
                    builder: (context, snapshot) {
                      final state =
                          snapshot.connectionState != ConnectionState.done
                          ? 'loading'
                          : snapshot.data ?? 'error';
                      final label = switch (state) {
                        'loading' => 'Đang kiểm tra quyền…',
                        'linked' => 'Đã cấp quyền',
                        'unlinked' => 'Chưa cấp quyền',
                        'reauthorize' => 'Cần cấp lại quyền',
                        _ => 'Chưa kiểm tra được quyền',
                      };
                      return ListTile(
                        leading: Icon(
                          state == 'linked'
                              ? Icons.cloud_done_outlined
                              : Icons.cloud_outlined,
                          color: green,
                        ),
                        title: const Text('Google Drive'),
                        subtitle: Text(label),
                        trailing: state == 'linked' || state == 'loading'
                            ? null
                            : const Icon(Icons.chevron_right_rounded),
                        onTap: switch (state) {
                          'unlinked' || 'reauthorize' => () {
                            Navigator.pop(context);
                            unawaited(_signIn());
                          },
                          'error' => () => setSheetState(
                            () => permission = _currentDriveStatus(),
                          ),
                          _ => null,
                        },
                      );
                    },
                  ),
                ],
                ListTile(
                  leading: const Icon(
                    Icons.system_update_alt_rounded,
                    color: green,
                  ),
                  title: const Text('Cập nhật ứng dụng'),
                  subtitle: Text('Phiên bản ${info.version}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(_checkForRelease(manual: true));
                  },
                ),
                if (permission != null)
                  ListTile(
                    leading: const Icon(Icons.logout_rounded, color: clay),
                    title: const Text(
                      'Đăng xuất',
                      style: TextStyle(color: clay),
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      unawaited(_signOut());
                    },
                  ),
              ],
            ),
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
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .78,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.file(
                        File(source.path),
                        width: 62,
                        height: 62,
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        errorBuilder: (_, _, _) => const SizedBox(
                          width: 62,
                          height: 62,
                          child: Icon(Icons.photo_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: JournalHeading(
                        'Lưu vào sổ',
                        subtitle:
                            '${capturedAt.day}/${capturedAt.month}/${capturedAt.year}',
                        trailing: IconButton(
                          tooltip: 'Hủy',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 15),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: writable.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 7),
                    itemBuilder: (context, index) {
                      final book = writable[index];
                      final recent = book.id == recentBook;
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                        tileColor: recent ? const Color(0xFFE6EDDF) : cream,
                        leading: JournalBookCover(
                          color: book.color,
                          width: 36,
                          height: 44,
                        ),
                        title: Text(
                          book.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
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
          icon: const Icon(Icons.system_update_alt_rounded, color: green),
          title: const Text('Có bản cập nhật mới'),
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
                LinearProgressIndicator(
                  value: value,
                  color: green,
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(5),
                ),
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
      ..showSnackBar(SnackBar(content: Text(message)));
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
          icon: const Icon(Icons.mark_email_unread_outlined, color: green),
          title: const Text('Lời mời vào sổ'),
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
    var scanStarted = false;
    var detected = false;
    var openingScanner = false;
    Future<dynamic>? closing;
    final code = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) {
        closing = ModalRoute.of(context)?.completed;
        return StatefulBuilder(
          builder: (context, setSheetState) => SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                MediaQuery.viewInsetsOf(context).bottom + 20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  JournalHeading(
                    scannerOpen ? 'Quét mã QR' : 'Nhận lời mời',
                    subtitle: scannerOpen
                        ? 'Đưa mã mời vào giữa khung hình.'
                        : null,
                    trailing: IconButton(
                      tooltip: scannerOpen ? 'Nhập mã mời' : 'Đóng',
                      icon: Icon(
                        scannerOpen
                            ? Icons.keyboard_outlined
                            : Icons.close_rounded,
                      ),
                      onPressed: () {
                        if (scannerOpen) {
                          setSheetState(() => scannerOpen = false);
                        } else {
                          Navigator.pop(context);
                        }
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (scannerOpen)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: SizedBox(
                        height: (MediaQuery.sizeOf(context).height * .44)
                            .clamp(140, 370)
                            .toDouble(),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            MobileScanner(
                              onDetect: (capture) {
                                final raw =
                                    capture.barcodes.firstOrNull?.rawValue;
                                if (raw == null ||
                                    detected ||
                                    !context.mounted) {
                                  return;
                                }
                                detected = true;
                                Navigator.pop(context, raw);
                              },
                            ),
                            IgnorePointer(
                              child: Center(
                                child: Container(
                                  width: 180,
                                  height: 130,
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: cameraGold,
                                      width: 3,
                                    ),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else ...[
                    TextField(
                      controller: controller,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.go,
                      onSubmitted: (value) => Navigator.pop(context, value),
                      decoration: const InputDecoration(
                        labelText: 'Mã mời',
                        prefixIcon: Icon(Icons.key_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, controller.text),
                      child: const Text('Xem lời mời'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        if (openingScanner) return;
                        openingScanner = true;
                        if (!scanStarted) {
                          scanStarted = true;
                          _cameraEpoch++;
                          final active = _camera;
                          setState(() {
                            _albumOpen = true;
                            _camera = null;
                            _cameraLoading = true;
                          });
                          await active?.dispose();
                        }
                        openingScanner = false;
                        if (context.mounted) {
                          setSheetState(() => scannerOpen = true);
                        }
                      },
                      icon: const Icon(Icons.qr_code_scanner_rounded),
                      label: const Text('Quét mã QR'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
    await closing;
    controller.dispose();
    if (!mounted) return;
    if (scanStarted) {
      setState(() => _albumOpen = false);
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_initializeCamera());
      }
    }
    if (code != null) await _previewInvite(code);
  }

  Future<void> _showQueue() async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: _queueChanges,
        builder: (context, _, _) {
          final pending = _visibleQueue;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .76,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    JournalHeading(
                      'Ảnh chờ đồng bộ',
                      subtitle: pending.isEmpty
                          ? null
                          : '${pending.length} ảnh',
                    ),
                    const SizedBox(height: 12),
                    if (pending.isEmpty)
                      const Flexible(
                        child: SizedBox(
                          height: 146,
                          child: JournalEmpty(
                            icon: Icons.cloud_done_outlined,
                            title: 'Hàng đợi trống',
                            detail: 'Ảnh đang gửi sẽ xuất hiện ở đây.',
                          ),
                        ),
                      )
                    else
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
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(15),
                              ),
                              tileColor: cream,
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.file(
                                  File(photo.filePath),
                                  width: 52,
                                  height: 52,
                                  cacheWidth: 140,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const SizedBox(
                                    width: 52,
                                    height: 52,
                                    child: Icon(Icons.broken_image_outlined),
                                  ),
                                ),
                              ),
                              title: Text(
                                book?.title ?? 'Sổ đã chọn',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              subtitle: Text(
                                sending
                                    ? 'Đang gửi…'
                                    : scheduled
                                    ? 'Đang xếp hàng…'
                                    : error ?? 'Chờ gửi',
                                style: TextStyle(
                                  color: error == null ? muted : clay,
                                ),
                              ),
                              trailing: sending
                                  ? const SizedBox.square(
                                      dimension: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : scheduled
                                  ? null
                                  : IconButton(
                                      tooltip: 'Gửi lại ảnh',
                                      onPressed: () => _scheduleUpload(photo),
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        color: clay,
                                      ),
                                    ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _user != null;
    final cameraReady = _camera?.value.isInitialized ?? false;
    final canAdd =
        signedIn &&
        _queueReady &&
        !_capturing &&
        !_albumOpen &&
        _books.any((book) => book.canEdit);
    final queue = _visibleQueue;
    final failed = queue.any(
      (photo) => _uploadErrors.containsKey(photo.uploadId),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: cameraSystemUi,
      child: Scaffold(
        backgroundColor: cameraCanvas,
        body: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final compact =
                      bounds.maxHeight < 360 && bounds.maxWidth > 440;
                  final controls = Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _cameraAction(
                        Icons.photo_library_outlined,
                        'Thư viện',
                        canAdd ? _pickPhoto : null,
                      ),
                      _shutter(canAdd && cameraReady),
                      _cameraAction(
                        Icons.cameraswitch_outlined,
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
                  );
                  final view = _cameraView(cameraReady);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _cameraToolbar(queue.length, failed, signedIn),
                      const SizedBox(height: 8),
                      if (compact)
                        Expanded(
                          child: Row(
                            children: [
                              Expanded(child: view),
                              SizedBox(width: 230, child: controls),
                            ],
                          ),
                        )
                      else ...[
                        Expanded(child: view),
                        const SizedBox(height: 12),
                        controls,
                      ],
                      if (_error != null && cameraReady || _uploading)
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
                            _error != null && cameraReady
                                ? _error!
                                : 'Đang gửi ${queue.length} ảnh',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: cameraGold,
                              fontSize: 12,
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cameraToolbar(int pending, bool failed, bool signedIn) => Row(
    children: [
      const Expanded(
        child: Row(
          children: [
            Icon(Icons.auto_stories_rounded, color: cameraGold, size: 21),
            SizedBox(width: 7),
            Expanded(
              child: Text(
                'Sổ Kỷ Niệm',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: paper,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -.65,
                ),
              ),
            ),
          ],
        ),
      ),
      TextButton.icon(
        onPressed: _capturing || _albumOpen ? null : _openAlbum,
        style: TextButton.styleFrom(
          foregroundColor: paper,
          backgroundColor: cameraTile,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(0, 44),
        ),
        icon: const Icon(Icons.photo_album_outlined, size: 18),
        label: const Text('Album'),
      ),
      IconButton(
        tooltip: pending == 0 ? 'Hàng đợi' : 'Hàng đợi · $pending ảnh',
        onPressed: _showQueue,
        color: failed ? cameraGold : paper,
        icon: Badge.count(
          count: pending,
          isLabelVisible: pending > 0,
          backgroundColor: cameraGold,
          textColor: cameraCanvas,
          child: Icon(
            failed ? Icons.cloud_off_outlined : Icons.cloud_upload_outlined,
            size: 20,
          ),
        ),
      ),
      PopupMenuButton<String>(
        tooltip: 'Tùy chọn',
        icon: const Icon(Icons.more_horiz_rounded, color: paper),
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
              child: const ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.add_rounded),
                title: Text('Tạo sổ'),
              ),
            ),
          if (signedIn)
            const PopupMenuItem(
              value: 'invite',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.qr_code_scanner_rounded),
                title: Text('Nhận lời mời'),
              ),
            ),
          const PopupMenuItem(
            value: 'settings',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.settings_outlined),
              title: Text('Cài đặt'),
            ),
          ),
        ],
      ),
    ],
  );

  Widget _shutter(bool enabled) => Semantics(
    label: 'Chụp ảnh',
    button: true,
    enabled: enabled,
    child: Material(
      shape: const CircleBorder(),
      color: Colors.transparent,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: enabled
            ? () {
                unawaited(HapticFeedback.lightImpact());
                unawaited(_capture());
              }
            : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 72,
          height: 72,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: enabled ? cameraGold : cameraMuted.withValues(alpha: .45),
              width: 2,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: enabled ? cameraGold : cameraTile,
            ),
            child: _capturing
                ? const Padding(
                    padding: EdgeInsets.all(19),
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: cameraGold,
                    ),
                  )
                : Icon(
                    Icons.camera_alt_outlined,
                    color: enabled ? cameraCanvas : cameraMuted,
                    size: 26,
                  ),
          ),
        ),
      ),
    ),
  );

  Widget _cameraView(bool ready) {
    final camera = _camera;
    final now = DateTime.now();
    final signedIn = _user != null;
    final needsBook = signedIn && !_books.any((book) => book.canEdit);
    return ClipRRect(
      borderRadius: BorderRadius.circular(27),
      child: ColoredBox(
        color: cameraTile,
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
              JournalEmpty(
                icon: Icons.camera_alt_outlined,
                title: 'Camera chưa sẵn sàng',
                detail: _error,
                dark: true,
                action: TextButton(
                  onPressed: () => unawaited(_initializeCamera()),
                  style: TextButton.styleFrom(foregroundColor: cameraGold),
                  child: const Text('Mở lại camera'),
                ),
              ),
            if (ready)
              Positioned(
                left: 14,
                top: 14,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xCC151A16),
                    borderRadius: BorderRadius.circular(13),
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
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            if ((!signedIn && _client != null) || needsBook)
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 350),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xE8151A16),
                        border: Border.all(color: const Color(0x505E6859)),
                        borderRadius: BorderRadius.circular(21),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: cameraGold,
                                foregroundColor: cameraCanvas,
                              ),
                              onPressed: signedIn
                                  ? (_creatingBook || _booksBusy
                                        ? null
                                        : _createBookSheet)
                                  : (_authBusy ? null : _signIn),
                              icon: Icon(
                                signedIn
                                    ? Icons.add_rounded
                                    : Icons.login_rounded,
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
                                    : () =>
                                          unawaited(_signIn(withDrive: false)),
                                style: TextButton.styleFrom(
                                  foregroundColor: paper,
                                ),
                                child: const Text('Chỉ đăng nhập'),
                              )
                            else
                              const SizedBox(height: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cameraAction(IconData icon, String label, VoidCallback? onTap) =>
      Expanded(
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: paper,
            disabledForegroundColor: cameraMuted.withValues(alpha: .55),
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 3),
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
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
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
