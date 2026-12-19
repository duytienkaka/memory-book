import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'journal_style.dart';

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
    this.onSettings,
    this.onShare,
    this.initialBookId,
  });

  final List<AlbumBook> books;
  final SupabaseClient client;
  final String projectUrl;
  final String publishableKey;
  final String userId;
  final VoidCallback? onSettings;
  final ValueChanged<String>? onShare;
  final String? initialBookId;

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
    _book =
        widget.books
            .where((book) => book.id == widget.initialBookId)
            .firstOrNull ??
        widget.books.firstOrNull;
    if (_book case final book?) _photos = _loadTimeline(book.id);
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

  Future<void> _chooseBook() async {
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .65,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 18),
                child: JournalHeading('Chọn sổ'),
              ),
              Expanded(
                child: _bookList(
                  onSelect: (book) {
                    Navigator.pop(context);
                    _openBook(book);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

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
              backgroundColor: cameraCanvas,
              appBar: AppBar(
                backgroundColor: cameraCanvas,
                foregroundColor: paper,
                surfaceTintColor: Colors.transparent,
                systemOverlayStyle: cameraSystemUi,
                titleTextStyle: const TextStyle(
                  color: paper,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
                title: Text(
                  book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              body: SafeArea(
                top: false,
                child: widget.client.auth.currentUser?.id != widget.userId
                    ? _albumMessage(
                        'Hãy đăng nhập lại để xem album.',
                        dark: true,
                      )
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Album'),
        automaticallyImplyLeading: false,
        actions: [
          if (book?.role == 'Sổ của tôi' && widget.onShare != null)
            IconButton(
              tooltip: 'Chia sẻ sổ',
              icon: const Icon(Icons.ios_share_outlined),
              onPressed: () => widget.onShare!(book!.id),
            ),
        ],
      ),
      bottomNavigationBar: JournalNavigation(
        index: 1,
        onSelect: (index) {
          if (index == 0) Navigator.maybePop(context);
          if (index == 2) widget.onSettings?.call();
        },
      ),
      body: widget.client.auth.currentUser?.id != widget.userId
          ? _albumMessage('Hãy đăng nhập lại để xem album.')
          : book == null
          ? _bookList(onSelect: _openBook)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
                  child: Material(
                    color: paper,
                    borderRadius: BorderRadius.circular(17),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: const Icon(
                        Icons.auto_stories_outlined,
                        color: plum,
                      ),
                      title: Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      trailing: const Icon(Icons.keyboard_arrow_down_rounded),
                      onTap: _chooseBook,
                    ),
                  ),
                ),
                Expanded(
                  child: FutureBuilder<List<_AlbumFrame>>(
                    key: ValueKey(book.id),
                    future: _photos,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(
                          child: CircularProgressIndicator(color: plum),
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
              ],
            ),
    );
  }

  Widget _bookList({required ValueChanged<AlbumBook> onSelect}) {
    if (widget.books.isEmpty) {
      return _albumMessage(
        'Bạn chưa có sổ nào.',
        icon: Icons.auto_stories_outlined,
      );
    }
    final own = widget.books
        .where((book) => book.role == 'Sổ của tôi')
        .toList();
    final shared = widget.books
        .where((book) => book.role != 'Sổ của tôi')
        .toList();
    return CustomScrollView(
      slivers: [
        if (own.isNotEmpty) ..._bookSection('Sổ của tôi', own, onSelect),
        if (shared.isNotEmpty) ..._bookSection('Sổ được mời', shared, onSelect),
        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ],
    );
  }

  List<Widget> _bookSection(
    String title,
    List<AlbumBook> books,
    ValueChanged<AlbumBook> onSelect,
  ) => [
    SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
        child: Semantics(
          header: true,
          child: Text(
            title,
            style: const TextStyle(
              color: ink,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    ),
    SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      sliver: books.length == 1
          ? SliverToBoxAdapter(
              child: _bookCard(books.single, onSelect, wide: true),
            )
          : SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisExtent: 158,
                crossAxisSpacing: 11,
                mainAxisSpacing: 11,
              ),
              itemCount: books.length,
              itemBuilder: (context, index) =>
                  _bookCard(books[index], onSelect),
            ),
    ),
  ];

  Widget _bookCard(
    AlbumBook book,
    ValueChanged<AlbumBook> onSelect, {
    bool wide = false,
  }) {
    final cover = JournalBookCover(color: book.color, width: 50, height: 60);
    final label = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          book.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: ink,
            fontSize: 15,
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
        ),
        if (book.role != 'Sổ của tôi')
          Text(
            book.role.replaceFirst('Được mời · ', ''),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: muted, fontSize: 11),
          ),
      ],
    );
    return Material(
      color: paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: journalLine),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => onSelect(book),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: wide
              ? Row(
                  children: [
                    cover,
                    const SizedBox(width: 14),
                    Expanded(child: label),
                    const Icon(Icons.chevron_right_rounded, color: plum),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: cover,
                      ),
                    ),
                    const SizedBox(height: 6),
                    label,
                  ],
                ),
        ),
      ),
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
  Widget build(BuildContext context) {
    final rows = <({int start, int count, bool first, bool last})>[];
    for (var start = 0; start < photos.length;) {
      final end = start + photos[start].count;
      for (var offset = start; offset < end; offset += 3) {
        rows.add((
          start: offset,
          count: min(3, end - offset),
          first: offset == start,
          last: offset + 3 >= end,
        ));
      }
      start = end;
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 22),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            final day = photos[row.start];
            final month = day.day.month.toString().padLeft(2, '0');
            final date = day.day.day.toString().padLeft(2, '0');
            return Stack(
              children: [
                Positioned(
                  left: 5,
                  top: index == 0 ? 13 : 0,
                  bottom: index == rows.length - 1 ? 18 : 0,
                  child: const ColoredBox(
                    color: lavender,
                    child: SizedBox(width: 2),
                  ),
                ),
                if (row.first)
                  const Positioned(
                    top: 8,
                    left: 0,
                    child: Icon(Icons.circle, size: 12, color: plum),
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 0, row.last ? 19 : 7),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (row.first)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 9),
                          child: Row(
                            children: [
                              Expanded(
                                child: Semantics(
                                  header: true,
                                  label: day.dateLabel,
                                  excludeSemantics: true,
                                  child: Text(
                                    '$date/$month',
                                    style: const TextStyle(
                                      color: ink,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 17,
                                    ),
                                  ),
                                ),
                              ),
                              Text(
                                '${day.count} ảnh',
                                style: const TextStyle(
                                  color: muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      AspectRatio(
                        aspectRatio: row.count == 1 ? 1.65 : 1.62,
                        child: row.count == 1
                            ? _tile(row.start)
                            : Row(
                                children: [
                                  Expanded(
                                    flex: row.count == 3 ? 2 : 1,
                                    child: _tile(row.start),
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: row.count == 2
                                        ? _tile(row.start + 1)
                                        : Column(
                                            children: [
                                              Expanded(
                                                child: _tile(row.start + 1),
                                              ),
                                              const SizedBox(height: 7),
                                              Expanded(
                                                child: _tile(row.start + 2),
                                              ),
                                            ],
                                          ),
                                  ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _tile(int index) => _AlbumTile(
    key: ValueKey(photos[index].id),
    photo: photos[index],
    loadThumbnail: loadThumbnail,
    onTap: () => open(index),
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
    borderRadius: BorderRadius.circular(11),
    child: Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: lavender,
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
                    color: muted,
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
                    color: clay,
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
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const JournalHeading('Chọn ngày'),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: dates.length,
                  itemBuilder: (context, index) {
                    final (position, first) = dates[index];
                    final selected = first.day == widget.photos[_index].day;
                    return ListTile(
                      selected: selected,
                      selectedTileColor: cream,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                      leading: const Icon(
                        Icons.calendar_today_outlined,
                        size: 19,
                      ),
                      title: Text(first.dateLabel),
                      trailing: selected
                          ? const Icon(Icons.check_rounded)
                          : Text('${first.count} ảnh'),
                      onTap: () => Navigator.pop(context, position),
                    );
                  },
                ),
              ),
            ],
          ),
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
                color: paper,
                onPressed: _index > 0
                    ? () => _pages.previousPage(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                      )
                    : null,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Flexible(
                child: TextButton.icon(
                  onPressed: _chooseDay,
                  style: TextButton.styleFrom(foregroundColor: cameraGold),
                  icon: const Icon(Icons.calendar_today_outlined, size: 16),
                  label: Text(
                    '${current.dateLabel} · ${current.index + 1}/${current.count}',
                    maxLines: 2,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Ảnh tiếp theo',
                color: paper,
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
        return const Center(
          child: CircularProgressIndicator(color: cameraGold),
        );
      }
      final image = snapshot.data;
      if (snapshot.hasError || image == null) {
        return _albumMessage(
          'Không mở được ảnh này.',
          retry: _retry,
          dark: true,
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Image.memory(
          image,
          fit: BoxFit.contain,
          cacheWidth: 1800,
          semanticLabel:
              'Ảnh ${widget.photo.index + 1} ngày ${widget.photo.dateLabel}',
          errorBuilder: (context, error, stack) => _albumMessage(
            'Không đọc được ảnh này.',
            retry: _retry,
            dark: true,
          ),
        ),
      );
    },
  );
}

Widget _albumMessage(
  String title, {
  VoidCallback? retry,
  bool dark = false,
  IconData icon = Icons.photo_outlined,
}) => JournalEmpty(
  icon: icon,
  title: title,
  dark: dark,
  action: retry == null
      ? null
      : OutlinedButton(
          onPressed: retry,
          style: dark
              ? OutlinedButton.styleFrom(foregroundColor: cameraGold)
              : null,
          child: const Text('Thử lại'),
        ),
);
