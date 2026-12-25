import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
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
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart' hide XFile;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_update_sheet.dart';
import 'auth_page.dart';
import 'book_album.dart';
import 'journal_style.dart';
import 'photo_platform.dart';
import 'startup_splash.dart';

const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const callbackUrl = 'sokyniem://auth/callback';
String get webCallbackUrl => '${Uri.base.origin}/iphone-app/';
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
    theme: kIsWeb
        ? journalTheme().copyWith(platform: TargetPlatform.android)
        : journalTheme(),
    home: const StartupSplash(child: CapturePage()),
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

class _CapturePageState extends State<CapturePage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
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
  bool _driveTransferring = false;
  String? _selectedBookId;
  final _previewKey = GlobalKey();
  late final _flash = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 350),
    value: 1,
  );
  final _cloudKey = GlobalKey();
  final _flights = <OverlayEntry>{};
  final _availableUpdate = ValueNotifier<AppUpdateOffer?>(null);
  bool _checkingRelease = false;

  MemoryBook? get _destination {
    final id =
        _selectedBookId ??
        _preferences?.getString('sokyniem.recent-book.${_user?.id}');
    return _books.where((book) => book.id == id && book.canEdit).firstOrNull;
  }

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
          _selectedBookId = null;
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
    var openSettings = false;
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
      openSettings =
          await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (albumContext) => BookAlbumPage(
                onSettings: () => Navigator.pop(albumContext, true),
                onShare: _shareBook,
                initialBookId: _destination?.id,
                books: _books
                    .map(
                      (book) => AlbumBook(
                        book.id,
                        book.title,
                        book.owner,
                        book.color,
                      ),
                    )
                    .toList(),
                client: client,
                projectUrl: supabaseUrl,
                publishableKey: supabaseKey,
                userId: user.id,
              ),
            ),
          ) ??
          false;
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
    if (openSettings && mounted) unawaited(_settingsSheet());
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

  Future<void> _openAuth({bool register = false}) async {
    final client = _client;
    if (client == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AuthPage(
          client: client,
          initialRegistration: register,
          openGoogle: () => _startGoogle(client, withDrive: false),
          emailRedirectTo: kIsWeb
              ? webCallbackUrl
              : 'https://sokyniem.pages.dev',
        ),
      ),
    );
  }

  Future<void> _startGoogle(
    SupabaseClient client, {
    required bool withDrive,
  }) async {
    final email = _user?.email;
    final launched = await client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: kIsWeb ? webCallbackUrl : callbackUrl,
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
    if (!launched) throw StateError('Không mở được đăng nhập Google.');
  }

  Future<void> _signIn({bool withDrive = true}) async {
    final client = _client;
    if (client == null) return;
    setState(() {
      _authBusy = true;
      _error = null;
    });
    try {
      await _startGoogle(client, withDrive: withDrive);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Không mở được đăng nhập Google: $error');
      }
    } finally {
      if (mounted) setState(() => _authBusy = false);
    }
  }

  Future<void> _createBookSheet() async {
    if (_creatingBook) return;
    final creator = _user;
    final client = _client;
    if (creator == null || client == null) {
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
    if (draft == null || !mounted || creator.id != _user?.id) return;
    setState(() {
      _creatingBook = true;
      _error = null;
    });
    try {
      final row = await client
          .from('books')
          .insert({
            'title': draft.title,
            'description': draft.description,
            'cover_color': draft.coverColor,
          })
          .select('id,title,cover_color')
          .single();
      final book = MemoryBook.fromMap(row, owner: 'Sổ của tôi');
      if (!mounted || _user?.id != creator.id) return;
      setState(() {
        if (!_books.any((item) => item.id == book.id)) {
          _books = [..._books, book];
        }
        _selectedBookId = book.id;
      });
      try {
        if (_driveRegistrationUser == _user?.id) await _driveRegistration;
        await _driveAction('book-folder', {'bookId': book.id});
        _toast('Đã tạo sổ và thư mục Google Drive.');
      } catch (_) {
        _toast('Đã tạo sổ. Bạn có thể cấp quyền Google Drive trong Cài đặt.');
      }
    } catch (error) {
      _toast('Chưa tạo được sổ. Hãy thử lại.');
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
    final user = _user;
    final email = user?.email;
    final profile = user?.userMetadata?['full_name'];
    final displayName = profile is String && profile.trim().isNotEmpty
        ? profile.trim()
        : email?.split('@').first ?? 'Tài khoản Google';
    Future<String>? permission = user == null ? null : _currentDriveStatus();
    final showAlbum = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => StatefulBuilder(
          builder: (context, update) => Scaffold(
            appBar: AppBar(
              title: const Text('Cài đặt'),
              automaticallyImplyLeading: false,
            ),
            bottomNavigationBar: JournalNavigation(
              index: 2,
              onSelect: (index) {
                if (index != 2) Navigator.pop(context, index == 1);
              },
            ),
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
                  children: [
                    if (user != null) ...[
                      _settingsCard(
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          leading: const CircleAvatar(
                            backgroundColor: lavender,
                            foregroundColor: plum,
                            child: Icon(Icons.person_outline_rounded),
                          ),
                          title: Text(
                            displayName,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: email == null ? null : Text(email),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _settingsCard(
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
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 7,
                              ),
                              leading: const Icon(
                                Icons.cloud_outlined,
                                color: plum,
                              ),
                              title: const Text(
                                'Google Drive',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                              subtitle: Row(
                                children: [
                                  if (state == 'linked') ...[
                                    const Icon(
                                      Icons.circle,
                                      size: 8,
                                      color: driveLinked,
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Expanded(child: Text(label)),
                                ],
                              ),
                              trailing: state == 'linked' || state == 'loading'
                                  ? null
                                  : const Icon(Icons.chevron_right_rounded),
                              onTap: switch (state) {
                                'unlinked' || 'reauthorize' => () {
                                  Navigator.pop(context);
                                  unawaited(_signIn());
                                },
                                'error' => () => update(
                                  () => permission = _currentDriveStatus(),
                                ),
                                _ => null,
                              },
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    _settingsCard(
                      Column(
                        children: [
                          ListTile(
                            leading: const Icon(Icons.cloud_upload_outlined),
                            title: const Text('Hàng đợi tải ảnh'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: _showQueue,
                          ),
                          const Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: journalLine,
                          ),
                          ValueListenableBuilder<AppUpdateOffer?>(
                            valueListenable: _availableUpdate,
                            builder: (context, offer, _) => ListTile(
                              leading: const Icon(
                                Icons.system_update_alt_rounded,
                              ),
                              title: const Text('Cập nhật ứng dụng'),
                              subtitle: Text(
                                offer == null
                                    ? 'Phiên bản ${info.version}'
                                    : 'Đã có phiên bản v${offer.version}',
                                style: offer == null
                                    ? null
                                    : const TextStyle(
                                        color: plum,
                                        fontWeight: FontWeight.w700,
                                      ),
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () =>
                                  unawaited(_checkForRelease(manual: true)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (user != null) ...[
                      const SizedBox(height: 14),
                      _settingsCard(
                        ListTile(
                          leading: const Icon(
                            Icons.logout_rounded,
                            color: clay,
                          ),
                          title: const Text(
                            'Đăng xuất',
                            style: TextStyle(color: clay),
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            unawaited(_signOut());
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (showAlbum == true && mounted) unawaited(_openAlbum());
  }

  Widget _settingsCard(Widget child) => Material(
    color: paper,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: child,
  );

  Future<void> _signOut() async {
    await _client?.auth.signOut();
    if (mounted) {
      setState(() {
        _books = const [];
      });
    }
  }

  Future<void> _capture({XFile? pickedPhoto, bool cropToFrame = true}) async {
    final user = _user;
    final book = _destination;
    if (user == null ||
        book == null ||
        _capturing ||
        _albumOpen ||
        !_queueReady) {
      return;
    }
    setState(() => _capturing = true);
    final capturedAt = DateTime.now();
    final camera = _camera;
    if (pickedPhoto == null && !MediaQuery.disableAnimationsOf(context)) {
      unawaited(_flash.forward(from: 0));
    }
    try {
      final source = pickedPhoto ?? await camera?.takePicture();
      if (source == null) throw StateError('Chưa nhận được ảnh.');
      if (!mounted || _user?.id != user.id) return;
      final id = capturedAt.microsecondsSinceEpoch.toString();
      final uploadId = _uploadId();
      final savedPath = await saveQueuedPhoto(
        source,
        uploadId,
        cropToFrame: cropToFrame,
        mirror:
            !kIsWeb &&
            Platform.isAndroid &&
            pickedPhoto == null &&
            camera?.description.lensDirection == CameraLensDirection.front,
      );
      final item = QueuedPhoto(
        id: id,
        filePath: savedPath,
        bookId: book.id,
        capturedAt: capturedAt,
        uploadId: uploadId,
        userId: user.id,
      );
      try {
        await _changeQueue((photos) => [...photos, item]);
      } catch (_) {
        await deleteQueuedPhoto(savedPath).catchError((Object _) {});
        rethrow;
      }
      if (!mounted || _user?.id != user.id) return;
      if (cropToFrame) unawaited(_animateCapture(savedPath));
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

  Future<void> _pickPhoto({ImageSource source = ImageSource.gallery}) async {
    try {
      final photo = await ImagePicker().pickImage(
        source: source,
        imageQuality: 94,
      );
      if (photo != null) {
        await _capture(
          pickedPhoto: photo,
          cropToFrame: source == ImageSource.camera,
        );
      }
    } catch (_) {
      _toast('Không mở được thư viện ảnh.');
    }
  }

  Future<void> _chooseDestination() async {
    final writable = _books.where((book) => book.canEdit).toList();
    final recentBook = _preferences?.getString(
      'sokyniem.recent-book.${_user?.id}',
    );
    final preferred = writable.indexWhere((book) => book.id == recentBook);
    if (preferred > 0) writable.insert(0, writable.removeAt(preferred));
    final selected = await showModalBottomSheet<MemoryBook>(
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
                const JournalHeading('Lưu vào sổ'),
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
                        tileColor: recent ? lavender : cream,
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
    if (selected != null && mounted) {
      setState(() => _selectedBookId = selected.id);
    }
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
      final file = await openQueuedPhoto(photo.filePath);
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
      if (mounted) setState(() => _driveTransferring = true);
      final sending = client.send(request);
      // Attach the stream and response listeners together so network errors
      // and local file errors both leave the queue entry available for retry.
      final results = await Future.wait([
        sending.then(http.Response.fromStream),
        file.openRead().cast<List<int>>().pipe(request.sink),
      ], eagerError: true).timeout(const Duration(minutes: 2));
      if (mounted) setState(() => _driveTransferring = false);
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
        await deleteQueuedPhoto(photo.filePath);
      } catch (_) {
        /* Removal of the local copy does not undo a successful upload. */
      }
      return null;
    } catch (_) {
      return 'Chưa gửi được ảnh. Hãy thử lại.';
    } finally {
      client.close();
      if (mounted && _driveTransferring) {
        setState(() => _driveTransferring = false);
      }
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
    if (kIsWeb) {
      if (manual) reloadWebApp();
      return;
    }
    if (_checkingRelease) {
      if (manual) _toast('Đang kiểm tra bản cập nhật…');
      return;
    }
    _checkingRelease = true;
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
      if (response.statusCode != 200) {
        throw StateError('Không lấy được thông tin bản phát hành.');
      }
      final release = jsonDecode(response.body) as Map<String, dynamic>;
      final tag = release['tag_name'] as String?;
      if (tag == null) throw StateError('Bản phát hành thiếu phiên bản.');
      final installed = (await PackageInfo.fromPlatform()).version;
      if (!mounted) return;
      if (_compareVersions(tag, installed) <= 0) {
        _availableUpdate.value = null;
        if (manual) _toast('Bạn đang dùng phiên bản mới nhất.');
        return;
      }

      final isAndroid = Platform.isAndroid;
      final assets = (release['assets'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>();
      final apk = assets
          .where((asset) => (asset['name'] as String? ?? '').endsWith('.apk'))
          .firstOrNull;
      final apkUrl = apk?['browser_download_url'];
      final releaseUrl = isAndroid ? apkUrl : release['html_url'];
      final destination = releaseUrl is String
          ? Uri.tryParse(releaseUrl)
          : null;
      if (destination == null || destination.scheme != 'https') {
        throw StateError('Bản cập nhật chưa có đường dẫn tải.');
      }
      final apkSize = apk?['size'];
      final offer = AppUpdateOffer(
        installed: installed,
        version: tag.replaceFirst(RegExp(r'^(android-)?[vV]'), ''),
        destination: destination,
        size: isAndroid && apkSize is int && apkSize > 0 ? apkSize : null,
      );
      _availableUpdate.value = offer;
      if (!manual) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (!mounted ||
            _capturing ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
      }

      if (isAndroid) {
        await showModalBottomSheet<void>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          isDismissible: false,
          enableDrag: false,
          showDragHandle: false,
          constraints: const BoxConstraints(maxWidth: 500),
          builder: (context) => AppUpdateSheet(
            offer: offer,
            download: (report) => _downloadUpdate(offer.destination, report),
            install: (path) async {
              final result = await OpenFilex.open(path);
              if (result.type != ResultType.done) {
                throw StateError(result.message);
              }
            },
          ),
        );
      } else {
        final open = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Có bản cập nhật mới'),
            content: Text('Phiên bản v${offer.version} đã sẵn sàng.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Để sau'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Mở bản mới'),
              ),
            ],
          ),
        );
        if (open == true) {
          await launchUrl(destination, mode: LaunchMode.externalApplication);
        }
      }
    } catch (_) {
      if (manual && mounted) {
        _toast('Chưa kiểm tra được cập nhật. Thử lại sau.');
      }
    } finally {
      _checkingRelease = false;
    }
  }

  Future<String> _downloadUpdate(Uri source, UpdateProgress report) async {
    final client = http.Client();
    IOSink? sink;
    File? apk;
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
      apk = File(path.join(directory.path, 'sokyniem-update.apk'));
      sink = apk.openWrite();
      final total = response.contentLength;
      var received = 0;
      var lastReported = 0;
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        sink.add(chunk);
        received += chunk.length;
        if (received - lastReported >= 128 * 1024) {
          report(received, total);
          lastReported = received;
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (received == 0 || (total != null && received != total)) {
        throw const FileSystemException('APK tải về chưa hoàn chỉnh.');
      }
      report(received, total);
      return apk.path;
    } catch (_) {
      try {
        await sink?.close();
        if (apk != null && await apk.exists()) await apk.delete();
      } catch (_) {
        // Cleaning up a partial APK does not replace the download error.
      }
      rethrow;
    } finally {
      client.close();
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
          icon: const Icon(Icons.mark_email_unread_outlined, color: plum),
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

  Future<void> _shareBook([String? bookId]) async {
    final client = _client;
    if (client == null || _user == null) return;
    final owned = _books.where((book) => book.owner == 'Sổ của tôi').toList();
    if (owned.isEmpty) {
      _toast('Tạo một cuốn sổ trước khi chia sẻ.');
      return;
    }
    var selected =
        owned
            .where((book) => book.id == (bookId ?? _destination?.id))
            .firstOrNull ??
        owned.first;
    var role = 'viewer';
    var busy = false;
    var copied = false;
    String? code;
    String? error;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                JournalHeading(
                  'Chia sẻ sổ',
                  subtitle: code == null ? null : selected.title,
                ),
                const SizedBox(height: 15),
                if (code == null) ...[
                  DropdownButtonFormField<MemoryBook>(
                    initialValue: selected,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Cuốn sổ'),
                    items: owned
                        .map(
                          (book) => DropdownMenuItem(
                            value: book,
                            child: Text(
                              book.title,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: busy || bookId != null
                        ? null
                        : (book) {
                            if (book != null) update(() => selected = book);
                          },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: role,
                    decoration: const InputDecoration(
                      labelText: 'Quyền của người được mời',
                    ),
                    items: const [
                      DropdownMenuItem(value: 'viewer', child: Text('Chỉ xem')),
                      DropdownMenuItem(
                        value: 'editor',
                        child: Text('Có thể chỉnh sửa'),
                      ),
                    ],
                    onChanged: busy
                        ? null
                        : (value) {
                            if (value != null) update(() => role = value);
                          },
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () async {
                            update(() {
                              busy = true;
                              error = null;
                            });
                            try {
                              final result = await client
                                  .rpc(
                                    'issue_invite',
                                    params: {
                                      'target': selected.id,
                                      'access_role': role,
                                    },
                                  )
                                  .timeout(const Duration(seconds: 15));
                              if (result is! String || result.isEmpty) {
                                throw StateError('Missing invite');
                              }
                              if (context.mounted) update(() => code = result);
                            } catch (_) {
                              if (context.mounted) {
                                update(
                                  () => error =
                                      'Chưa tạo được mã mời. Hãy thử lại.',
                                );
                              }
                            } finally {
                              if (context.mounted) update(() => busy = false);
                            }
                          },
                    child: Text(busy ? 'Đang tạo mã…' : 'Tạo mã mời'),
                  ),
                ] else ...[
                  Center(
                    child: QrImageView(
                      data: code!,
                      size: 172,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: SelectableText(
                            code!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: copied ? 'Đã sao chép' : 'Sao chép mã mời',
                          icon: Icon(
                            copied ? Icons.check_rounded : Icons.copy_outlined,
                            size: 20,
                          ),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: code!));
                            if (context.mounted) update(() => copied = true);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Chia sẻ mã mời'),
                    onPressed: () async {
                      try {
                        await SharePlus.instance.share(
                          ShareParams(
                            text:
                                'Mời bạn tham gia sổ “${selected.title}”. Mở Sổ Kỷ Niệm và nhập mã $code trong Nhận lời mời.',
                          ),
                        );
                      } catch (_) {
                        if (context.mounted) {
                          update(
                            () => error =
                                'Chưa mở được chia sẻ. Bạn có thể sao chép mã.',
                          );
                        }
                      }
                    },
                  ),
                ],
                if (error != null)
                  Text(error!, style: const TextStyle(color: clay)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _inviteSheet() async {
    var value = '';
    final result = await showModalBottomSheet<({String code, bool scan})>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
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
              const JournalHeading('Nhận lời mời'),
              const SizedBox(height: 16),
              TextField(
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.go,
                onChanged: (text) => value = text,
                onSubmitted: (text) =>
                    Navigator.pop(context, (code: text, scan: false)),
                decoration: const InputDecoration(
                  labelText: 'Mã mời',
                  prefixIcon: Icon(Icons.key_outlined),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(context, (code: value, scan: false)),
                child: const Text('Xem lời mời'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, (code: '', scan: true)),
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('Quét mã QR'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    final code = result.scan ? await _scanInvite() : result.code;
    if (!mounted || code == null) return;
    if (result.scan && code.isEmpty) {
      unawaited(_inviteSheet());
    } else {
      await _previewInvite(code);
    }
  }

  Future<String?> _scanInvite() async {
    _cameraEpoch++;
    final active = _camera;
    setState(() {
      _albumOpen = true;
      _camera = null;
      _cameraLoading = true;
    });
    try {
      await active?.dispose();
      if (!mounted) return null;
      var detected = false;
      final route = MaterialPageRoute<String>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Quét mã QR')),
          body: SafeArea(
            child: Center(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final side = min(
                    324.0,
                    min(
                      bounds.maxWidth - 36,
                      max(80.0, bounds.maxHeight - 100),
                    ),
                  );
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'Đưa mã mời vào giữa khung hình.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: SizedBox.square(
                          dimension: side,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              MobileScanner(
                                onDetect: (capture) {
                                  final raw =
                                      capture.barcodes.firstOrNull?.rawValue;
                                  if (raw == null ||
                                      raw.trim().isEmpty ||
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
                                    width: side * .65,
                                    height: side * .65,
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
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: () => Navigator.pop(context, ''),
                        icon: const Icon(Icons.keyboard_outlined),
                        label: const Text('Nhập mã mời'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
      final code = await Navigator.of(context).push(route);
      await route.completed;
      return code;
    } finally {
      if (mounted) {
        setState(() => _albumOpen = false);
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          unawaited(_initializeCamera());
        }
      }
    }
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
                              leading: _QueuedThumbnail(
                                key: ValueKey(photo.uploadId),
                                filePath: photo.filePath,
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
    final ready = _camera?.value.isInitialized ?? false;
    final signedIn = _user != null;
    final writable = _books.any((book) => book.canEdit);
    final destination = _destination;
    final queue = _visibleQueue;
    final sending =
        _driveTransferring &&
        queue.any((photo) => photo.uploadId == _sendingPhoto);
    final waiting = queue
        .where(
          (photo) =>
              photo.uploadId == _sendingPhoto ||
              _scheduledUploads.contains(photo.uploadId),
        )
        .length;
    final failed = queue
        .where((photo) => _uploadErrors.containsKey(photo.uploadId))
        .length;
    final canAdd =
        destination != null &&
        signedIn &&
        _queueReady &&
        !_capturing &&
        !_albumOpen;
    final cloudLabel = sending
        ? 'Đang tải lên Drive · $waiting ảnh'
        : failed > 0
        ? '$failed ảnh tải lỗi'
        : queue.isEmpty
        ? 'Hàng đợi tải ảnh'
        : '${queue.length} ảnh chờ tải';
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: journalSystemUi,
      child: Scaffold(
        bottomNavigationBar: JournalNavigation(
          index: 0,
          onSelect: (index) {
            if (_capturing || _albumOpen) return;
            if (index == 1) unawaited(_openAlbum());
            if (index == 2) unawaited(_settingsSheet());
          },
        ),
        body: SafeArea(
          bottom: false,
          minimum: const EdgeInsets.symmetric(horizontal: 18),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final landscape =
                  constraints.maxWidth > 540 && constraints.maxHeight < 480;
              final destinationControl = signedIn && writable
                  ? OutlinedButton(
                      onPressed: _capturing ? null : _chooseDestination,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: lavender,
                        foregroundColor: ink,
                        minimumSize: const Size(0, 44),
                        side: BorderSide.none,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              destination?.title ?? 'Chọn sổ để lưu',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 19,
                          ),
                        ],
                      ),
                    )
                  : null;
              final camera = LayoutBuilder(
                builder: (context, space) {
                  final reserve = destinationControl == null ? 0.0 : 56.0;
                  final side = min(
                    350.0,
                    min(space.maxWidth, space.maxHeight - reserve),
                  );
                  return Align(
                    alignment: landscape
                        ? Alignment.center
                        : const Alignment(0, .28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          key: _previewKey,
                          dimension: max(0.0, side),
                          child: _cameraView(ready),
                        ),
                        if (destinationControl != null) ...[
                          const SizedBox(height: 10),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: min(310.0, space.maxWidth),
                            ),
                            child: destinationControl,
                          ),
                        ],
                      ],
                    ),
                  );
                },
              );
              final controls = Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if ((!signedIn || !writable) && (signedIn || _client != null))
                    FilledButton(
                      onPressed: signedIn
                          ? (_creatingBook || _booksBusy
                                ? null
                                : _createBookSheet)
                          : (_authBusy ? null : _openAuth),
                      child: Text(
                        signedIn
                            ? (_booksBusy
                                  ? 'Đang tải sổ…'
                                  : 'Tạo sổ để lưu ảnh')
                            : 'Đăng nhập',
                      ),
                    ),
                  if (!signedIn && _client != null)
                    TextButton(
                      onPressed: _authBusy
                          ? null
                          : () => unawaited(_openAuth(register: true)),
                      child: const Text('Đăng ký'),
                    )
                  else ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          tooltip: 'Chọn ảnh',
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(56),
                          ),
                          iconSize: 30,
                          onPressed: canAdd ? _pickPhoto : null,
                          icon: const Icon(Icons.image_outlined),
                        ),
                        _shutter(
                          canAdd && (ready || kIsWeb && !_cameraLoading),
                          onCapture: ready
                              ? () => unawaited(_capture())
                              : () => unawaited(
                                  _pickPhoto(source: ImageSource.camera),
                                ),
                        ),
                        IconButton(
                          tooltip: 'Đổi camera',
                          style: IconButton.styleFrom(
                            minimumSize: const Size.square(56),
                          ),
                          onPressed: ready && !_capturing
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
                          icon: const SizedBox.square(
                            dimension: 31,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Icon(Icons.sync_rounded, size: 31),
                                Icon(Icons.circle_outlined, size: 10),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
              final toolbar = Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: lavender,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.camera_alt_outlined,
                            color: ink,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Flexible(
                          child: Text(
                            'Sổ Kỷ Niệm',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: journalTitle,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (signedIn)
                    PopupMenuButton<String>(
                      tooltip: 'Tùy chọn sổ',
                      enabled: !_capturing,
                      onSelected: (value) {
                        if (value == 'new') unawaited(_createBookSheet());
                        if (value == 'invite') unawaited(_inviteSheet());
                        if (value == 'share') unawaited(_shareBook());
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'new',
                          enabled: !_creatingBook,
                          child: const Text('Tạo sổ'),
                        ),
                        const PopupMenuItem(
                          value: 'invite',
                          child: Text('Nhận lời mời'),
                        ),
                        if (_books.any((book) => book.owner == 'Sổ của tôi'))
                          const PopupMenuItem(
                            value: 'share',
                            child: Text('Chia sẻ sổ'),
                          ),
                      ],
                    ),
                  IconButton(
                    tooltip: cloudLabel,
                    onPressed: _showQueue,
                    icon: SizedBox.square(
                      key: _cloudKey,
                      dimension: 36,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          if (sending)
                            const SizedBox.expand(
                              child: CircularProgressIndicator(
                                strokeWidth: 2.8,
                                color: Color(0xFF9748E4),
                                backgroundColor: Color(0xFFE2C2F5),
                              ),
                            ),
                          Badge.count(
                            count: queue.length,
                            isLabelVisible: !sending && queue.isNotEmpty,
                            backgroundColor: failed > 0 ? clay : plum,
                            child: Icon(
                              failed > 0 && !sending
                                  ? Icons.cloud_off_outlined
                                  : Icons.cloud_outlined,
                              color: failed > 0 && !sending ? clay : ink,
                              size: 23,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      toolbar,
                      SizedBox(
                        height: 30,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: sending || failed > 0 || queue.isNotEmpty
                              ? Semantics(
                                  liveRegion: true,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: paper,
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        cloudLabel,
                                        maxLines: 1,
                                        style: TextStyle(
                                          color: failed > 0 && !sending
                                              ? clay
                                              : ink,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : null,
                        ),
                      ),
                      if (landscape)
                        Expanded(
                          child: Row(
                            children: [
                              Expanded(child: camera),
                              SizedBox(width: 240, child: controls),
                            ],
                          ),
                        )
                      else
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, space) {
                              final frame = min(
                                350.0,
                                min(
                                  space.maxWidth,
                                  max(0.0, space.maxHeight - 172),
                                ),
                              );
                              return Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      height:
                                          frame +
                                          (destinationControl == null ? 0 : 56),
                                      child: camera,
                                    ),
                                    const SizedBox(height: 12),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 350,
                                      ),
                                      child: controls,
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _animateCapture(String savedPath) async {
    if (MediaQuery.disableAnimationsOf(context)) return;
    final ImageProvider photo;
    try {
      photo = ResizeImage(await queuedPhotoImage(savedPath), width: 360);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final overlay = Overlay.of(context);
    final container = overlay.context.findRenderObject();
    final preview = _previewKey.currentContext?.findRenderObject();
    final cloud = _cloudKey.currentContext?.findRenderObject();
    if (container is! RenderBox ||
        preview is! RenderBox ||
        cloud is! RenderBox ||
        !preview.hasSize ||
        !cloud.hasSize) {
      return;
    }
    final center = preview.localToGlobal(
      preview.size.center(Offset.zero),
      ancestor: container,
    );
    final target = cloud.localToGlobal(
      cloud.size.center(Offset.zero),
      ancestor: container,
    );
    final dimension = preview.size.shortestSide;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 660),
        onEnd: () {
          if (_flights.remove(entry)) {
            entry.remove();
            entry.dispose();
          }
        },
        builder: (context, progress, child) {
          final travel = Curves.easeInOutCubic.transform(
            ((progress - .36) / .64).clamp(0.0, 1.0),
          );
          final shrink = Curves.easeOutCubic.transform(
            (progress / .42).clamp(0.0, 1.0),
          );
          final size =
              (dimension * (1 - shrink) + 66 * shrink) * (1 - travel * .75);
          final point = _flightPoint(center, target, travel);
          return Positioned.fill(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (travel > .03)
                      CustomPaint(
                        painter: _CaptureTrail(center, target, travel),
                      ),
                    Positioned(
                      left: point.dx - size / 2,
                      top: point.dy - size / 2,
                      width: size,
                      height: size,
                      child: Opacity(
                        opacity: progress > .85
                            ? ((1 - progress) / .15).clamp(0.0, 1.0)
                            : 1,
                        child: child,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
        child: Image(
          image: photo,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
          frameBuilder: (context, child, frame, synchronouslyLoaded) {
            if (frame == null && !synchronouslyLoaded) {
              return const SizedBox.shrink();
            }
            return DecoratedBox(
              decoration: BoxDecoration(
                color: paper,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x4D341A3F),
                    blurRadius: 15,
                    offset: Offset(0, 5),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: child,
                ),
              ),
            );
          },
        ),
      ),
    );
    _flights.add(entry);
    overlay.insert(entry);
  }

  Widget _shutter(bool enabled, {required VoidCallback onCapture}) => Semantics(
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
                onCapture();
              }
            : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 80,
          height: 80,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: enabled ? const Color(0xFFFFDEC6) : journalLine,
              width: 3,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: enabled ? cameraGold : lavender,
              border: Border.all(color: paper, width: 2),
            ),
            child: _capturing
                ? const Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: cameraGold,
                      ),
                    ),
                  )
                : null,
          ),
        ),
      ),
    ),
  );

  Widget _cameraView(bool ready) {
    final camera = _camera;
    return CustomPaint(
      foregroundPainter: CaptureFlash(_flash),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(27),
        child: ColoredBox(
          color: cameraTile,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (ready && camera != null)
                if (kIsWeb)
                  camera.buildPreview()
                else
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final portrait =
                          MediaQuery.orientationOf(context) ==
                          Orientation.portrait;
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
                const Center(
                  child: CircularProgressIndicator(color: cameraGold),
                )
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
            ],
          ),
        ),
      ),
    );
  }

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
    for (final flight in _flights) {
      flight.remove();
      flight.dispose();
    }
    _flights.clear();
    _flash.dispose();
    _availableUpdate.dispose();
    _queueChanges.dispose();
    unawaited(_authSubscription?.cancel());
    unawaited(_camera?.dispose());
    super.dispose();
  }
}

Offset _flightPoint(Offset start, Offset end, double fraction) =>
    Offset.lerp(start, end, fraction)! + Offset(22 * sin(pi * fraction), 0);

class _QueuedThumbnail extends StatefulWidget {
  const _QueuedThumbnail({super.key, required this.filePath});

  final String filePath;

  @override
  State<_QueuedThumbnail> createState() => _QueuedThumbnailState();
}

class _QueuedThumbnailState extends State<_QueuedThumbnail> {
  late final _image = queuedPhotoImage(widget.filePath);

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: SizedBox.square(
      dimension: 52,
      child: FutureBuilder<ImageProvider>(
        future: _image,
        builder: (context, snapshot) {
          if (snapshot.data case final photo?) {
            return Image(
              image: ResizeImage(photo, width: 140),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined),
            );
          }
          return Icon(
            snapshot.hasError
                ? Icons.broken_image_outlined
                : Icons.photo_outlined,
          );
        },
      ),
    ),
  );
}

class _CaptureTrail extends CustomPainter {
  const _CaptureTrail(this.start, this.end, this.progress);

  final Offset start;
  final Offset end;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final brush = Paint();
    final count = ((start - end).distance / 12).round().clamp(7, 36).toInt();
    for (var i = 1; i < count; i++) {
      final fraction = i / count;
      final behind = progress - fraction;
      if (behind <= 0 || behind > .57) continue;
      brush.color = Colors.white.withValues(alpha: .95 - behind * 1.3);
      canvas.drawCircle(_flightPoint(start, end, fraction), 2.3, brush);
    }
  }

  @override
  bool shouldRepaint(_CaptureTrail oldDelegate) =>
      oldDelegate.start != start ||
      oldDelegate.end != end ||
      oldDelegate.progress != progress;
}
