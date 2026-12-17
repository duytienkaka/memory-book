import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

const _background = Color(0xFF142620);
const _surface = Color(0xFF263B31);
const _ink = Color(0xFFFBF8EF);
const _accent = Color(0xFFEFC880);

class AlbumBook {
  const AlbumBook(this.id, this.title, this.role, this.color);

  final String id;
  final String title;
  final String role;
  final Color color;
}

class BookAlbumPage extends StatefulWidget {
  const BookAlbumPage({
    super.key,
    required this.books,
    required this.client,
    required this.projectUrl,
    required this.publishableKey,
    required this.userId,
  });

  final List<AlbumBook> books;
  final SupabaseClient client;
  final String projectUrl;
  final String publishableKey;
  final String userId;

  @override
  State<BookAlbumPage> createState() => _BookAlbumPageState();
}

class _BookAlbumPageState extends State<BookAlbumPage> {
  AlbumBook? _book;
  Future<List<_AlbumFrame>>? _photos;
  final _http = http.Client();
  StreamSubscription<AuthState>? _auth;
  final _thumbnails = <String, Uint8List>{};
  final _thumbnailJobs = <String, Future<Uint8List>>{};
  final _thumbnailWaiters = Queue<Completer<void>>();
  int _thumbnailSlots = 0;
  int _thumbnailBytes = 0;

  @override
  void initState() {
    super.initState();
    _auth = widget.client.auth.onAuthStateChange.listen((_) {
      if (mounted && widget.client.auth.currentUser?.id != widget.userId) {
        _thumbnails.clear();
        _thumbnailBytes = 0;
        setState(() {
          _book = null;
          _photos = null;
        });
      }
    });
  }

  void _openBook(AlbumBook book) {
    setState(() {
      _book = book;
      _photos = _loadTimeline(book.id);
    });
  }

  void _closeBook() => setState(() {
    _book = null;
    _photos = null;
  });

  void _checkAccount() {
    if (widget.client.auth.currentUser?.id != widget.userId) {
      throw StateError('Tài khoản đã thay đổi.');
    }
  }

  Future<List<_AlbumFrame>> _loadTimeline(String bookId) async {
    _checkAccount();
    final result = <_AlbumFrame>[];
    const pageSize = 60;
    for (var offset = 0; ; offset += pageSize) {
      final entries = await widget.client
          .from('entries')
          .select('day, entry_photos!inner(id,path,sort_order,added_at)')
          .eq('book_id', bookId)
          .order('day', ascending: false)
          .range(offset, offset + pageSize - 1)
          .timeout(const Duration(seconds: 15));
      _checkAccount();
      for (final entry in entries) {
        final day = DateTime.parse(entry['day'] as String);
        final items = List<Map<String, dynamic>>.from(
          entry['entry_photos'] as List,
        )..sort(_comparePhotos);
        for (var index = 0; index < items.length; index++) {
          final photo = items[index];
          result.add(
            _AlbumFrame(
              id: photo['id'] as String,
              path: photo['path'] as String,
              day: day,
              index: index,
              count: items.length,
            ),
          );
        }
      }
      if (entries.length < pageSize || !mounted) return result;
    }
  }

  int _comparePhotos(Map<String, dynamic> left, Map<String, dynamic> right) {
    final a = left['sort_order'] as int?;
    final b = right['sort_order'] as int?;
    if (a != b) {
      if (a == null) return 1;
      if (b == null) return -1;
      return a.compareTo(b);
    }
    final added = (left['added_at'] as String).compareTo(
      right['added_at'] as String,
    );
    return added != 0
        ? added
        : (left['id'] as String).compareTo(right['id'] as String);
  }

  Future<Uint8List> _loadImage(
    _AlbumFrame photo, {
    bool thumbnail = false,
  }) async {
    _checkAccount();
    if (!photo.path.startsWith('drive:')) {
      final bytes = await widget.client.storage
          .from('journal-photos')
          .download(photo.path)
          .timeout(const Duration(seconds: 30));
      _checkAccount();
      return thumbnail ? _resizeThumbnail(bytes) : bytes;
    }
    final session = widget.client.auth.currentSession;
    if (session == null) throw StateError('Bạn cần đăng nhập lại.');
    final uri = Uri.parse('${widget.projectUrl}/functions/v1/drive').replace(
      queryParameters: {
        'action': 'photo',
        'photo': photo.id,
        if (thumbnail) 'size': 'thumbnail',
      },
    );
    final response = await _http
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer ${session.accessToken}',
            'apikey': widget.publishableKey,
          },
        )
        .timeout(const Duration(seconds: 30));
    _checkAccount();
    if (response.statusCode != 200 ||
        !(response.headers['content-type'] ?? '').startsWith('image/') ||
        response.bodyBytes.isEmpty) {
      throw StateError('Không mở được ảnh.');
    }
    return thumbnail && response.headers['x-image-variant'] != 'thumbnail'
        ? _resizeThumbnail(response.bodyBytes)
        : response.bodyBytes;
  }

  Future<Uint8List> _resizeThumbnail(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: (width, height) {
        if (width <= 360 && height <= 360) return const ui.TargetImageSize();
        return width >= height
            ? const ui.TargetImageSize(width: 360)
            : const ui.TargetImageSize(height: 360);
      },
    );
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (png == null) throw StateError('Không tạo được ảnh thu nhỏ.');
        return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<Uint8List> _loadThumbnail(_AlbumFrame photo) async {
    _checkAccount();
    final cached = _thumbnails.remove(photo.id);
    if (cached != null) {
      _thumbnails[photo.id] = cached;
      return cached;
    }
    return _thumbnailJobs.putIfAbsent(photo.id, () => _fetchThumbnail(photo));
  }

  Future<Uint8List> _fetchThumbnail(_AlbumFrame photo) async {
    if (_thumbnailSlots < 4) {
      _thumbnailSlots++;
    } else {
      final waiter = Completer<void>();
      _thumbnailWaiters.addFirst(waiter);
      await waiter.future;
    }
    try {
      if (!mounted) throw StateError('Album đã đóng.');
      final bytes = await _loadImage(photo, thumbnail: true);
      _checkAccount();
      if (mounted && bytes.length <= 4 * 1024 * 1024) {
        _thumbnails[photo.id] = bytes;
        _thumbnailBytes += bytes.length;
        while (_thumbnails.length > 64 || _thumbnailBytes > 4 * 1024 * 1024) {
          _thumbnailBytes -= _thumbnails.remove(_thumbnails.keys.first)!.length;
        }
      }
      return bytes;
    } finally {
      _thumbnailJobs.remove(photo.id);
      if (_thumbnailWaiters.isNotEmpty) {
        _thumbnailWaiters.removeFirst().complete();
      } else {
        _thumbnailSlots--;
      }
    }
  }

  void _showPhoto(AlbumBook book, List<_AlbumFrame> photos, int startIndex) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) => StreamBuilder<AuthState>(
            stream: widget.client.auth.onAuthStateChange,
            builder: (context, _) => Scaffold(
              backgroundColor: _background,
              appBar: AppBar(
                backgroundColor: _background,
                foregroundColor: _ink,
                surfaceTintColor: Colors.transparent,
                title: Text(
                  book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              body: SafeArea(
                top: false,
                child: widget.client.auth.currentUser?.id != widget.userId
                    ? _albumMessage('Hãy đăng nhập lại để xem album.')
                    : _AlbumViewer(
                        photos: photos,
                        initialIndex: startIndex,
                        loadImage: _loadImage,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final book = _book;
    return PopScope<void>(
      canPop: book == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _book != null) _closeBook();
      },
      child: Scaffold(
        backgroundColor: _background,
        appBar: AppBar(
          backgroundColor: _background,
          foregroundColor: _ink,
          surfaceTintColor: Colors.transparent,
          title: Text(
            book?.title ?? 'Album',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (book != null)
              TextButton.icon(
                onPressed: _closeBook,
                style: TextButton.styleFrom(foregroundColor: _accent),
                icon: const Icon(Icons.auto_stories_outlined, size: 19),
                label: const Text('Đổi sổ'),
              ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: widget.client.auth.currentUser?.id != widget.userId
              ? _albumMessage('Hãy đăng nhập lại để xem album.')
              : book == null
              ? _bookList()
              : FutureBuilder<List<_AlbumFrame>>(
                  key: ValueKey(book.id),
                  future: _photos,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(
                        child: CircularProgressIndicator(color: _accent),
                      );
                    }
                    if (snapshot.hasError) {
                      return _albumMessage(
                        'Không tải được ảnh trong sổ.',
                        retry: () => _openBook(book),
                      );
                    }
                    final photos = snapshot.data ?? const <_AlbumFrame>[];
                    if (photos.isEmpty) {
                      return _albumMessage('Sổ này chưa có ảnh.');
                    }
                    return _AlbumGrid(
                      photos: photos,
                      loadThumbnail: _loadThumbnail,
                      open: (index) => _showPhoto(book, photos, index),
                    );
                  },
                ),
        ),
      ),
    );
  }

  Widget _bookList() {
    if (widget.books.isEmpty) return _albumMessage('Bạn chưa có sổ nào.');
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
      itemCount: widget.books.length,
      separatorBuilder: (context, index) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final book = widget.books[index];
        return ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          tileColor: _surface,
          textColor: _ink,
          iconColor: _accent,
          leading: Container(
            width: 36,
            height: 44,
            decoration: BoxDecoration(
              color: book.color,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Icon(
              Icons.photo_album_outlined,
              color: _ink,
              size: 19,
            ),
          ),
          title: Text(book.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            book.role,
            style: const TextStyle(color: Color(0xFFD0DAD1)),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _openBook(book),
        );
      },
    );
  }

  @override
  void dispose() {
    unawaited(_auth?.cancel());
    _http.close();
    super.dispose();
  }
}

class _AlbumFrame {
  const _AlbumFrame({
    required this.id,
    required this.path,
    required this.day,
    required this.index,
    required this.count,
  });

  final String id;
  final String path;
  final DateTime day;
  final int index;
  final int count;

  String get dateLabel => '${day.day}/${day.month}/${day.year}';
}

class _AlbumGrid extends StatelessWidget {
  const _AlbumGrid({
    required this.photos,
    required this.loadThumbnail,
    required this.open,
  });

  final List<_AlbumFrame> photos;
  final Future<Uint8List> Function(_AlbumFrame) loadThumbnail;
  final ValueChanged<int> open;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 5.0;
      final columns = (constraints.maxWidth / 115).floor().clamp(2, 6);
      final rows = <({int first, int size, bool heading})>[];
      for (var first = 0; first < photos.length;) {
        final end = first + photos[first].count;
        rows.add((first: first, size: 0, heading: true));
        for (var start = first; start < end; start += columns) {
          rows.add((
            first: start,
            size: (end - start).clamp(1, columns),
            heading: false,
          ));
        }
        first = end;
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
        itemCount: rows.length,
        itemBuilder: (context, rowIndex) {
          final row = rows[rowIndex];
          if (row.heading) {
            final first = photos[row.first];
            return Padding(
              padding: EdgeInsets.fromLTRB(3, rowIndex == 0 ? 2 : 14, 3, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      first.dateLabel,
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Text(
                    '${first.count} ảnh',
                    style: const TextStyle(color: _accent, fontSize: 12),
                  ),
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: gap),
            child: Row(
              children: List.generate(columns, (column) {
                final index = row.first + column;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: column == columns - 1 ? 0 : gap,
                    ),
                    child: AspectRatio(
                      aspectRatio: 1,
                      child: column < row.size
                          ? _AlbumTile(
                              key: ValueKey(photos[index].id),
                              photo: photos[index],
                              loadThumbnail: loadThumbnail,
                              onTap: () => open(index),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                );
              }),
            ),
          );
        },
      );
    },
  );
}

class _AlbumTile extends StatefulWidget {
  const _AlbumTile({
    super.key,
    required this.photo,
    required this.loadThumbnail,
    required this.onTap,
  });

  final _AlbumFrame photo;
  final Future<Uint8List> Function(_AlbumFrame) loadThumbnail;
  final VoidCallback onTap;

  @override
  State<_AlbumTile> createState() => _AlbumTileState();
}

class _AlbumTileState extends State<_AlbumTile> {
  late final _thumbnail = widget.loadThumbnail(widget.photo);

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: _surface,
          child: FutureBuilder<Uint8List>(
            future: _thumbnail,
            builder: (context, snapshot) {
              final bytes = snapshot.data;
              if (bytes == null) {
                return Center(
                  child: Icon(
                    snapshot.hasError
                        ? Icons.broken_image_outlined
                        : Icons.photo_outlined,
                    color: const Color(0xFFB4C3B9),
                    size: 20,
                  ),
                );
              }
              return Image.memory(
                bytes,
                fit: BoxFit.cover,
                cacheWidth: 360,
                excludeFromSemantics: true,
                errorBuilder: (context, error, stack) => const Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: _accent,
                    size: 20,
                  ),
                ),
              );
            },
          ),
        ),
        Semantics(
          button: true,
          label:
              'Mở ảnh ${widget.photo.index + 1} ngày ${widget.photo.dateLabel}',
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(onTap: widget.onTap),
          ),
        ),
      ],
    ),
  );
}

class _AlbumViewer extends StatefulWidget {
  const _AlbumViewer({
    required this.photos,
    required this.initialIndex,
    required this.loadImage,
  });

  final List<_AlbumFrame> photos;
  final int initialIndex;
  final Future<Uint8List> Function(_AlbumFrame) loadImage;

  @override
  State<_AlbumViewer> createState() => _AlbumViewerState();
}

class _AlbumViewerState extends State<_AlbumViewer> {
  late final _pages = PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  Future<void> _chooseDay() async {
    final dates = widget.photos.indexed
        .where((item) => item.$2.index == 0)
        .toList();
    final next = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: _surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView.builder(
          itemCount: dates.length,
          itemBuilder: (context, index) {
            final (position, first) = dates[index];
            final selected = first.day == widget.photos[_index].day;
            return ListTile(
              textColor: _ink,
              iconColor: _accent,
              title: Text(first.dateLabel),
              trailing: selected
                  ? const Icon(Icons.check_rounded)
                  : Text(
                      '${first.count} ảnh',
                      style: const TextStyle(color: _ink),
                    ),
              onTap: () => Navigator.pop(context, position),
            );
          },
        ),
      ),
    );
    if (next != null && mounted && _pages.hasClients) _pages.jumpToPage(next);
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.photos[_index];
    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _pages,
            itemCount: widget.photos.length,
            onPageChanged: (index) => setState(() => _index = index),
            itemBuilder: (context, index) {
              final photo = widget.photos[index];
              return _AlbumImage(
                key: ValueKey(photo.id),
                photo: photo,
                loadImage: widget.loadImage,
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'Ảnh trước',
                color: _ink,
                onPressed: _index > 0
                    ? () => _pages.previousPage(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                      )
                    : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              TextButton.icon(
                onPressed: _chooseDay,
                style: TextButton.styleFrom(foregroundColor: _accent),
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text(
                  '${current.dateLabel} · ${current.index + 1}/${current.count}',
                ),
              ),
              IconButton(
                tooltip: 'Ảnh tiếp theo',
                color: _ink,
                onPressed: _index + 1 < widget.photos.length
                    ? () => _pages.nextPage(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                      )
                    : null,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }
}

class _AlbumImage extends StatefulWidget {
  const _AlbumImage({super.key, required this.photo, required this.loadImage});

  final _AlbumFrame photo;
  final Future<Uint8List> Function(_AlbumFrame) loadImage;

  @override
  State<_AlbumImage> createState() => _AlbumImageState();
}

class _AlbumImageState extends State<_AlbumImage> {
  late Future<Uint8List> _image = widget.loadImage(widget.photo);

  void _retry() => setState(() => _image = widget.loadImage(widget.photo));

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _image,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator(color: _accent));
      }
      final image = snapshot.data;
      if (snapshot.hasError || image == null) {
        return _albumMessage('Không mở được ảnh này.', retry: _retry);
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Image.memory(
          image,
          fit: BoxFit.contain,
          cacheWidth: 1800,
          semanticLabel:
              'Ảnh ${widget.photo.index + 1} ngày ${widget.photo.dateLabel}',
          errorBuilder: (context, error, stack) =>
              _albumMessage('Không đọc được ảnh này.', retry: _retry),
        ),
      );
    },
  );
}

Widget _albumMessage(String text, {VoidCallback? retry}) => Center(
  child: Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.photo_outlined, color: _accent, size: 34),
        const SizedBox(height: 10),
        Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _ink),
        ),
        if (retry != null)
          TextButton(
            onPressed: retry,
            style: TextButton.styleFrom(foregroundColor: _accent),
            child: const Text('Thử lại'),
          ),
      ],
    ),
  ),
);
