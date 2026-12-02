import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/brand_logo.dart';
import '../../core/formatters.dart';
import '../../core/responsive.dart';
import '../../core/seal_badges.dart';
import '../../core/theme.dart';
import '../../data/library_repository.dart';
import '../../data/models/book.dart';
import '../../data/models/reading_stats.dart';
import '../../data/native_import.dart';
import '../../data/settings_repository.dart';
import '../../data/stats_repository.dart';
import '../import/file_browser_page.dart';
import '../import/import_manifest_page.dart';
import '../reader/reader_page.dart';
import 'book_card.dart';
import 'font_settings_sheet.dart';
import 'journey_sheet.dart';

enum _ShelfStatusFilter {
  all('全部'),
  reading('在读'),
  unread('未读'),
  finished('已读完');

  const _ShelfStatusFilter(this.label);
  final String label;
}

class _ImportProgressState {
  const _ImportProgressState({
    required this.status,
    required this.progress,
    required this.completed,
    required this.total,
    this.cancelling = false,
    this.cancellable = false,
  });

  final String status;
  final double? progress;
  final int completed;
  final int total;
  final bool cancelling;
  final bool cancellable;

  _ImportProgressState copyWith({
    String? status,
    double? progress,
    int? completed,
    int? total,
    bool? cancelling,
    bool? cancellable,
  }) =>
      _ImportProgressState(
        status: status ?? this.status,
        progress: progress ?? this.progress,
        completed: completed ?? this.completed,
        total: total ?? this.total,
        cancelling: cancelling ?? this.cancelling,
        cancellable: cancellable ?? this.cancellable,
      );
}

class _ShelfCounts {
  const _ShelfCounts({
    required this.all,
    required this.reading,
    required this.unread,
    required this.finished,
  });

  final int all;
  final int reading;
  final int unread;
  final int finished;
}

class BookshelfPage extends StatefulWidget {
  const BookshelfPage({
    super.key,
    required this.library,
    required this.settings,
    this.stats,
  });

  final LibraryRepository library;
  final SettingsRepository settings;
  final StatsRepository? stats;

  @override
  State<BookshelfPage> createState() => _BookshelfPageState();
}

class _BookshelfPageState extends State<BookshelfPage> {
  late final StatsRepository _stats;
  bool _ownsStats = false;
  late final Listenable _listenable;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showBackToTop = ValueNotifier<bool>(false);
  final ValueNotifier<_ImportProgressState?> _importState =
      ValueNotifier<_ImportProgressState?>(null);

  Timer? _searchDebounce;
  ImportCancelToken? _importCancelToken;
  bool _scanCancelRequested = false;

  bool _searchOpen = false;
  String _searchQuery = '';
  _ShelfStatusFilter _statusFilter = _ShelfStatusFilter.all;
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};

  // Memoized derived shelf view data keyed by library revision & sort/filter.
  int _cachedRev = -1;
  BookSort? _cachedSort;
  List<Book> _cachedSorted = const [];
  Book? _cachedSpotlight;
  int _cachedTotalChars = 0;
  _ShelfCounts _cachedCounts =
      const _ShelfCounts(all: 0, reading: 0, unread: 0, finished: 0);
  List<String>? _cachedHaystacks;

  List<Book>? _cachedFilteredSource;
  String _cachedFilterQuery = '';
  _ShelfStatusFilter _cachedFilterStatus = _ShelfStatusFilter.all;
  List<Book> _cachedFiltered = const [];

  @override
  void initState() {
    super.initState();
    if (widget.stats != null) {
      _stats = widget.stats!;
    } else {
      _ownsStats = true;
      _stats = StatsRepository(root: widget.library.booksDirectory.parent);
      unawaited(_stats.init());
    }
    _listenable = Listenable.merge([widget.library, widget.settings, _stats]);
    _scrollController.addListener(_onShelfScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final recovery = widget.library.recovery;
      if (!recovery.hasRecovery) return;
      _showSnack(
        [
          if (recovery.usedBackupIndex) '书库索引曾损坏，已从备份恢复',
          if (recovery.recoveredBooks > 0)
            '找回了 ${recovery.recoveredBooks} 本未登记的书',
        ].join(' · '),
      );
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _importCancelToken?.cancel();
    _scrollController
      ..removeListener(_onShelfScroll)
      ..dispose();
    _showBackToTop.dispose();
    _importState.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    if (_ownsStats) _stats.dispose();
    super.dispose();
  }

  void _onShelfScroll() {
    if (!_scrollController.hasClients) return;
    final show = _scrollController.offset > 720;
    if (show != _showBackToTop.value) {
      _showBackToTop.value = show;
    }
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.offset > 2200) {
      _scrollController.jumpTo(1600);
    }
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _ensureShelfCache() {
    final rev = widget.library.revision;
    final sort = widget.settings.settings.bookSort;
    if (_cachedRev == rev && _cachedSort == sort) return;

    final raw = widget.library.books;
    final sorted = List<Book>.from(raw);
    switch (sort) {
      case BookSort.recent:
        sorted.sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
        break;
      case BookSort.imported:
        sorted.sort((a, b) => b.importedAt.compareTo(a.importedAt));
        break;
      case BookSort.title:
        final keyed = [
          for (final b in raw) (book: b, key: b.title.toLowerCase()),
        ]..sort((a, b) => a.key.compareTo(b.key));
        for (var i = 0; i < keyed.length; i++) {
          sorted[i] = keyed[i].book;
        }
        break;
    }

    var totalChars = 0;
    var reading = 0;
    var unread = 0;
    var finished = 0;
    Book? spotlight;
    final validIds = HashSet<String>();

    for (final book in sorted) {
      validIds.add(book.id);
      totalChars += book.charCount;
      if (!book.progress.isStarted) {
        unread++;
      } else {
        if (book.progress.percent >= 0.999) {
          finished++;
        } else {
          reading++;
        }
        if (sort == BookSort.recent) {
          spotlight ??= book;
        } else if (spotlight == null ||
            book.lastOpenedAt.isAfter(spotlight.lastOpenedAt)) {
          spotlight = book;
        }
      }
    }

    _cachedRev = rev;
    _cachedSort = sort;
    _cachedSorted = sorted;
    _cachedSpotlight = spotlight;
    _cachedTotalChars = totalChars;
    _cachedCounts = _ShelfCounts(
      all: sorted.length,
      reading: reading,
      unread: unread,
      finished: finished,
    );
    _cachedHaystacks = null;
    _cachedFilteredSource = null;

    if (_selectedIds.isNotEmpty) {
      _selectedIds.removeWhere((id) => !validIds.contains(id));
    }
  }

  List<Book> _getFilteredBooks() {
    if (identical(_cachedFilteredSource, _cachedSorted) &&
        _cachedFilterQuery == _searchQuery &&
        _cachedFilterStatus == _statusFilter) {
      return _cachedFiltered;
    }

    final query = _searchQuery.trim().toLowerCase();
    final hasQuery = query.isNotEmpty;
    final status = _statusFilter;

    if (!hasQuery && status == _ShelfStatusFilter.all) {
      _cachedFilteredSource = _cachedSorted;
      _cachedFilterQuery = _searchQuery;
      _cachedFilterStatus = status;
      _cachedFiltered = _cachedSorted;
      return _cachedFiltered;
    }

    List<String>? haystacks;
    if (hasQuery) {
      haystacks = _cachedHaystacks ??= [
        for (final book in _cachedSorted)
          '${book.title}\n${book.displayAuthor}\n${book.lastChapterTitle}'
              .toLowerCase(),
      ];
    }

    final out = <Book>[];
    for (var i = 0; i < _cachedSorted.length; i++) {
      final book = _cachedSorted[i];
      if (!_matchesStatusFilter(book, status)) continue;
      if (hasQuery && !haystacks![i].contains(query)) continue;
      out.add(book);
    }

    _cachedFilteredSource = _cachedSorted;
    _cachedFilterQuery = _searchQuery;
    _cachedFilterStatus = status;
    _cachedFiltered = out;
    return out;
  }

  bool _matchesStatusFilter(Book book, _ShelfStatusFilter filter) {
    switch (filter) {
      case _ShelfStatusFilter.all:
        return true;
      case _ShelfStatusFilter.reading:
        return book.progress.isStarted && book.progress.percent < 0.999;
      case _ShelfStatusFilter.unread:
        return !book.progress.isStarted;
      case _ShelfStatusFilter.finished:
        return book.progress.isStarted && book.progress.percent >= 0.999;
    }
  }

  Book? _activeSpotlight() {
    if (_searchQuery.trim().isNotEmpty || _statusFilter != _ShelfStatusFilter.all) {
      return null;
    }
    return _cachedSpotlight;
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    if (_cachedSorted.length <= 500 || value.trim().isEmpty) {
      setState(() => _searchQuery = value);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 90), () {
      if (!mounted) return;
      setState(() => _searchQuery = value);
    });
  }

  void _toggleSearch() {
    _searchDebounce?.cancel();
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _searchQuery = '';
        _searchController.clear();
      }
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  void _clearSearchAndFilters() {
    _searchDebounce?.cancel();
    setState(() {
      _searchQuery = '';
      _searchController.clear();
      _searchOpen = false;
      _statusFilter = _ShelfStatusFilter.all;
    });
  }

  void _cycleTheme() {
    final next = widget.settings.settings.themePreference.next();
    widget.settings.updateThemePreference(next);
    _showSnack('外观已切换：${next.label}');
  }

  void _toggleViewMode() {
    final current = widget.settings.settings.shelfView;
    final next = current == ShelfViewMode.grid
        ? ShelfViewMode.list
        : ShelfViewMode.grid;
    widget.settings.updateShelfView(next);
  }

  Future<void> _openImportBrowser() async {
    if (_importState.value != null) return;
    if (Platform.isAndroid) {
      final mode = await _showAndroidImportSheet();
      if (!mounted || mode == null) return;
      await _startAndroidImport(folderMode: mode == _AndroidImportMode.folder);
      return;
    }
    String? pickedImportDir;
    final paths = await Navigator.of(context).push<List<String>>(
      PageRouteBuilder<List<String>>(
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (context, animation, secondaryAnimation) =>
            FileBrowserPage(
          initialDirectory: widget.settings.settings.lastImportDir,
          knownBookKeys: widget.library.buildDedupKeySet(),
          onImportDirectoryPicked: (dir) => pickedImportDir ??= dir,
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.025),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
    if (!mounted || paths == null || paths.isEmpty) return;
    await _importFiles(paths, preferredImportDir: pickedImportDir);
  }

  Future<_AndroidImportMode?> _showAndroidImportSheet() {
    return showModalBottomSheet<_AndroidImportMode>(
      context: context,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final surface = theme.extension<AppSurface>()!;
        return Material(
          color: surface.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: surface.muted.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '导入本地书籍',
                  style: AppTheme.serif(20, color: theme.colorScheme.onSurface),
                ),
                const SizedBox(height: 4),
                Text(
                  '支持 TXT、EPUB、MOBI、AZW3、PDF、Word，大批量可整文件夹导入',
                  style: TextStyle(fontSize: 12, color: surface.muted),
                ),
                const SizedBox(height: 16),
                _AndroidImportOptionTile(
                  icon: Icons.insert_drive_file_outlined,
                  title: '选择书籍文件',
                  subtitle: '调用系统文件选择器，支持多选',
                  theme: theme,
                  surface: surface,
                  onTap: () => Navigator.of(sheetContext)
                      .pop(_AndroidImportMode.files),
                ),
                const SizedBox(height: 10),
                _AndroidImportOptionTile(
                  icon: Icons.folder_copy_outlined,
                  title: '导入整个文件夹',
                  subtitle: '自动嗅探目录及子目录内书籍并生成导入清单，确认后再导入',
                  theme: theme,
                  surface: surface,
                  onTap: () => Navigator.of(sheetContext)
                      .pop(_AndroidImportMode.folder),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _updateImportProgress(
    int completed,
    int total,
    String fileName,
  ) {
    if (!mounted) return;
    final current = _importState.value;
    _importState.value = _ImportProgressState(
      status: fileName.isEmpty ? '正在写入书库…' : '正在解析 $fileName',
      progress: total == 0 ? null : completed / total,
      completed: completed,
      total: total,
      cancelling: current?.cancelling ?? false,
    );
  }

  Future<List<AndroidImportEntry>?> _reviewAndroidFolderManifest(
    AndroidImportSession session,
  ) async {
    _importState.value = _ImportProgressState(
      status: '正在生成导入清单（${Fmt.number(session.totalCount)} 本）…',
      progress: null,
      completed: 0,
      total: 0,
      cancellable: true,
    );

    final rawEntries = <AndroidImportEntry>[];
    var offset = 0;
    const pageSize = 1000;
    while (offset < session.totalCount && !_scanCancelRequested) {
      final page = await NativeImport.listSessionEntries(
        session.sessionId,
        offset: offset,
        limit: pageSize,
      );
      if (page.isEmpty) break;
      offset += page.length;
      rawEntries.addAll(page);
    }

    if (!mounted) return null;
    _importState.value = null;
    if (_scanCancelRequested || rawEntries.isEmpty) return null;

    return reviewAndroidFolderEntries(
      context: context,
      library: widget.library,
      sourceLabel: session.rootName ?? '已选文件夹',
      entries: rawEntries,
    );
  }

  Future<void> _startAndroidImport({required bool folderMode}) async {
    AndroidImportSession? session;
    _scanCancelRequested = false;
    try {
      if (folderMode) {
        _importState.value = const _ImportProgressState(
          status: '正在嗅探文件夹中的书籍…',
          progress: null,
          completed: 0,
          total: 0,
          cancellable: true,
        );
      }
      session = folderMode
          ? await NativeImport.prepareBookFolderSession()
          : await NativeImport.prepareBookFilesSession();
      if (!mounted) return;
      _importState.value = null;
      if (_scanCancelRequested) {
        _showSnack('已取消嗅探');
        return;
      }
      if (session == null) return;
      if (session.totalCount == 0) {
        _showSnack(
          folderMode ? '所选文件夹中未嗅探到受支持的书籍文件' : '所选位置没有受支持的书籍文件',
        );
        return;
      }

      final activeSession = session;
      List<AndroidImportEntry>? confirmedEntries;
      if (folderMode) {
        confirmedEntries = await _reviewAndroidFolderManifest(activeSession);
        if (!mounted || confirmedEntries == null || confirmedEntries.isEmpty) {
          if (mounted && _scanCancelRequested) {
            _showSnack('已取消导入');
          }
          return;
        }
      }

      final importTotal =
          confirmedEntries?.length ?? activeSession.totalCount;
      final cancelToken = ImportCancelToken();
      _importCancelToken = cancelToken;
      _importState.value = _ImportProgressState(
        status: '准备导入 ${Fmt.number(importTotal)} 个文件',
        progress: 0,
        completed: 0,
        total: importTotal,
      );

      final summary = confirmedEntries != null
          ? await widget.library.importAndroidEntries(
              entries: confirmedEntries,
              cancelToken: cancelToken,
              stageBatch: (tokens) => NativeImport.stageSessionBatch(
                activeSession.sessionId,
                tokens,
              ),
              onProgress: _updateImportProgress,
            )
          : await widget.library.importAndroidSession(
              totalCount: activeSession.totalCount,
              cancelToken: cancelToken,
              listEntries: (offset, limit) => NativeImport.listSessionEntries(
                activeSession.sessionId,
                offset: offset,
                limit: limit,
              ),
              stageBatch: (tokens) => NativeImport.stageSessionBatch(
                activeSession.sessionId,
                tokens,
              ),
              onProgress: _updateImportProgress,
            );
      if (!mounted) return;
      await _finishImport(summary);
    } catch (error) {
      if (!mounted) return;
      _importState.value = null;
      _importCancelToken = null;
      _showSnack('导入失败：$error');
    } finally {
      _scanCancelRequested = false;
      if (session != null) {
        unawaited(NativeImport.closeImportSession(session.sessionId));
      } else {
        unawaited(NativeImport.clearImportCache());
      }
    }
  }

  void _cancelImport() {
    final token = _importCancelToken;
    if (token == null) {
      final current = _importState.value;
      if (current != null && current.cancellable && !_scanCancelRequested) {
        _scanCancelRequested = true;
        _importState.value = current.copyWith(
          status: '正在取消嗅探…',
          cancelling: true,
        );
        unawaited(NativeImport.cancelPrepareSession());
      }
      return;
    }
    if (token.isCancelled) return;
    token.cancel();
    final current = _importState.value;
    if (current != null) {
      _importState.value = current.copyWith(
        status: '正在收尾并保存已导入书籍…',
        cancelling: true,
      );
    }
  }

  Future<void> _importFiles(
    List<String> paths, {
    String? preferredImportDir,
  }) async {
    final cancelToken = ImportCancelToken();
    _importCancelToken = cancelToken;
    _importState.value = _ImportProgressState(
      status: paths.length == 1
          ? '正在解析 ${p.basename(paths.first)}'
          : '准备解析 ${Fmt.number(paths.length)} 个文件',
      progress: 0,
      completed: 0,
      total: paths.length,
    );

    try {
      final summary = await widget.library.importPaths(
        paths,
        cancelToken: cancelToken,
        onProgress: _updateImportProgress,
      );
      if (!mounted) return;
      widget.settings.updateImportDir(
        preferredImportDir ?? p.dirname(paths.last),
      );
      await _finishImport(summary);
    } catch (error) {
      if (!mounted) return;
      _importState.value = null;
      _importCancelToken = null;
      _showSnack('导入失败：$error');
    } finally {
      if (Platform.isAndroid) {
        unawaited(NativeImport.clearImportCache());
      }
    }
  }

  Future<void> _finishImport(ImportSummary summary) async {
    _importState.value = null;
    _importCancelToken = null;

    if (!summary.cancelled &&
        summary.added.length == 1 &&
        summary.failures.isEmpty &&
        summary.skipped.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!mounted) return;
      await _openBook(summary.added.first);
      return;
    }

    final parts = <String>[];
    if (summary.cancelled) parts.add('已停止导入');
    if (summary.added.isNotEmpty) parts.add('已导入 ${summary.added.length} 本');
    if (summary.skipped.isNotEmpty) {
      parts.add('${summary.skipped.length} 本已在书架');
    }
    if (summary.failures.isNotEmpty) {
      parts.add('${summary.failures.length} 个文件失败');
    }
    if (parts.isNotEmpty) _showSnack(parts.join(' · '));

    if (summary.failures.isNotEmpty) {
      unawaited(_showFailures(summary.failures));
    }
  }

  void _toggleSelectionMode([bool? enabled]) {
    final next = enabled ?? !_selectionMode;
    if (next && mounted) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    }
    setState(() {
      _selectionMode = next;
      if (!_selectionMode) _selectedIds.clear();
    });
  }

  void _toggleSelectBook(String bookId) {
    setState(() {
      if (!_selectedIds.add(bookId)) _selectedIds.remove(bookId);
    });
  }

  void _toggleSelectAllBooks(List<Book> visibleBooks) {
    if (visibleBooks.isEmpty) return;
    final allSelected = visibleBooks.length <= _selectedIds.length &&
        visibleBooks.every((b) => _selectedIds.contains(b.id));
    setState(() {
      if (allSelected) {
        for (final b in visibleBooks) {
          _selectedIds.remove(b.id);
        }
      } else {
        for (final b in visibleBooks) {
          _selectedIds.add(b.id);
        }
      }
    });
  }

  Future<void> _confirmBatchReset(List<Book> allBooks) async {
    final targets = allBooks
        .where((b) => _selectedIds.contains(b.id) && b.progress.isStarted)
        .toList();
    if (targets.isEmpty) {
      _showSnack('所选书籍暂无需要重置的阅读进度');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          backgroundColor: theme.colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('批量重置进度'),
          content: Text(
            '确定要清除已选 ${targets.length} 本书的阅读进度吗？',
            style: const TextStyle(fontSize: 13.5, height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('重置'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await widget.library.resetBooksProgress(targets.map((b) => b.id));
    if (!mounted) return;
    _toggleSelectionMode(false);
    _showSnack('已重置 ${targets.length} 本书的阅读进度');
  }

  Future<void> _confirmBatchDelete(List<Book> allBooks) async {
    final targets = allBooks.where((b) => _selectedIds.contains(b.id)).toList();
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          backgroundColor: theme.colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('批量移出书架'),
          content: Text(
            '确定要删除所选 ${targets.length} 本书在应用内的本地副本与书签吗？\n'
            '原始文件不会被删除。',
            style: const TextStyle(fontSize: 13.5, height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await widget.library.deleteBooks(targets);
    if (!mounted) return;
    _toggleSelectionMode(false);
    _showSnack('已将 ${targets.length} 本书移出书架');
  }

  Future<void> _compressLegacyBooks() async {
    final result = await widget.library.compressLegacyBooks();
    if (!mounted) return;
    if (result.converted == 0) {
      _showSnack('所有书籍副本均已是压缩格式');
    } else {
      _showSnack(
        '已压缩 ${result.converted} 本旧书副本，释放 ${Fmt.fileSize(result.savedBytes)} 空间',
      );
    }
  }

  Future<void> _openBook(Book book) async {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    final latest = widget.library.bookById(book.id) ?? book;
    await Navigator.of(context).push<void>(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (context, animation, secondaryAnimation) => ReaderPage(
          book: latest,
          library: widget.library,
          settingsRepo: widget.settings,
          statsRepo: _stats,
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.988, end: 1).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  Future<void> _showBookInfo(Book book) async {
    final latest = widget.library.bookById(book.id) ?? book;
    final action = await showDialog<_BookInfoResult>(
      context: context,
      builder: (context) => _BookInfoDialog(book: latest),
    );
    if (!mounted || action == null) return;
    if (action == _BookInfoResult.read) {
      await _openBook(latest);
    } else if (action == _BookInfoResult.reset) {
      await _confirmResetProgress(latest);
    } else if (action == _BookInfoResult.reformat) {
      _showSnack('正在重整《${latest.title}》的章节与段落…');
      final updated = await widget.library.reformatBook(latest);
      if (!mounted) return;
      if (updated != null) {
        _showSnack(
          '已重整《${updated.title}》：共 ${updated.chapterCount} 章 · ${Fmt.charCount(updated.charCount)}',
        );
      } else {
        _showSnack('未能重整《${latest.title}》，原内容保持不变');
      }
    }
  }

  Future<void> _confirmResetProgress(Book book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          backgroundColor: theme.colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('重置阅读进度'),
          content: Text(
            '确定要清除《${book.title}》的阅读进度吗？\n之后将从第一章重新开始。',
            style: const TextStyle(fontSize: 13.5, height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('重置'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await widget.library.resetProgress(book.id);
    if (!mounted) return;
    _showSnack('已重置《${book.title}》的阅读进度');
  }

  Future<void> _confirmDelete(Book book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          backgroundColor: theme.colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('移出书架'),
          content: Text(
            '将从本地书库删除《${book.title}》及应用内的副本。\n原始文件不会被删除。',
            style: const TextStyle(fontSize: 13.5, height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
              ),
              child: const Text('删除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await widget.library.deleteBook(book);
    if (!mounted) return;
    _showSnack('已将《${book.title}》移出书架');
  }

  Future<void> _openJourneySheet() async {
    await showAdaptivePanel<void>(
      context: context,
      placement: AdaptivePanelPlacement.bottomOrCenteredDialog,
      maxDialogWidth: 780,
      maxDialogHeight: 620,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      builder: (panelContext) => ReadingJourneySheet(
        statsRepo: _stats,
        asDialog: MediaQuery.sizeOf(panelContext).width >= 600,
      ),
    );
  }

  Future<void> _openFontSettings() async {
    await showAdaptivePanel<void>(
      context: context,
      placement: AdaptivePanelPlacement.bottomOrCenteredDialog,
      maxDialogWidth: 520,
      maxDialogHeight: 600,
      barrierColor: Colors.black.withValues(alpha: 0.28),
      builder: (panelContext) => FontSettingsSheet(
        settingsRepo: widget.settings,
        asDialog: MediaQuery.sizeOf(panelContext).width >= 600,
      ),
    );
  }

  Future<void> _showAboutDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AnimatedBuilder(
        animation: widget.library,
        builder: (context, _) => _AboutShijuanDialog(
          bookCount: widget.library.books.length,
          storageBytes: widget.library.storageBytes,
          legacyUncompressedCount: widget.library.legacyUncompressedCount,
          dataDir: widget.library.booksDirectory.parent.path,
          onCompressLegacy: _compressLegacyBooks,
        ),
      ),
    );
  }

  Future<void> _showFailures(List<ImportFailure> failures) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) {
        final surface = Theme.of(context).extension<AppSurface>()!;
        return AlertDialog(
          backgroundColor: Theme.of(context).colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text('部分文件未能导入'),
          content: SizedBox(
            width: 440,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: failures.length,
                separatorBuilder: (context, index) =>
                    Divider(height: 16, color: surface.hairline),
                itemBuilder: (context, index) {
                  final failure = failures[index];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        failure.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        failure.message,
                        style: TextStyle(fontSize: 11.5, color: surface.muted),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _listenable,
      builder: (context, _) {
        final theme = Theme.of(context);
        final surface = theme.extension<AppSurface>()!;
        _ensureShelfCache();
        final allSorted = _cachedSorted;
        final filtered = _getFilteredBooks();
        final spotlight = _activeSpotlight();
        final totalChars = _cachedTotalChars;
        final counts = _cachedCounts;
        final viewMode = widget.settings.settings.shelfView;
        final adaptive = AppAdaptive.of(context);
        final windowWidth = adaptive.width;
        final horizontalInset = math.max(
          adaptive.pagePadding,
          (windowWidth - AppAdaptive.shelfMaxWidth) / 2,
        );
        final contentWidth = math.max(240.0, windowWidth - horizontalInset * 2);
        final columns = adaptive.shelfGridColumns(contentWidth);
        final gridCoverWidth =
            ((contentWidth - adaptive.gridGap * (columns - 1)) / columns)
                .clamp(96.0, 280.0);
        final isSearching = _searchQuery.trim().isNotEmpty;
        final selecting = _selectionMode && allSorted.isNotEmpty;
        final listBottomPadding = selecting ? 96.0 : 36.0;

        return CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.keyF, control: true):
                () {
              if (allSorted.isNotEmpty && !_searchOpen) _toggleSearch();
            },
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_selectionMode) {
                _toggleSelectionMode(false);
              } else if (_searchOpen) {
                _toggleSearch();
              } else if (_statusFilter != _ShelfStatusFilter.all) {
                setState(() => _statusFilter = _ShelfStatusFilter.all);
              }
            },
          },
          child: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [surface.canvasTop, surface.canvasBottom],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: -170,
                  right: -110,
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: Container(
                        width: 460,
                        height: 460,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              theme.colorScheme.primary.withValues(alpha: 0.08),
                              theme.colorScheme.primary.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  child: Scrollbar(
                    controller: _scrollController,
                    interactive: true,
                    child: CustomScrollView(
                      controller: _scrollController,
                      scrollCacheExtent: ScrollCacheExtent.pixels(
                        adaptive.isCompact ? 420 : 620,
                      ),
                      slivers: [
                        SliverToBoxAdapter(
                          child: _buildHeader(
                            theme: theme,
                            surface: surface,
                            allBooks: allSorted,
                            visibleBooks: filtered,
                            totalChars: totalChars,
                            adaptive: adaptive,
                            horizontalInset: horizontalInset,
                          ),
                        ),
                        if (!isSearching)
                          if (spotlight != null && adaptive.showSplitShelfHero)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: EdgeInsets.fromLTRB(
                                  horizontalInset,
                                  18,
                                  horizontalInset,
                                  4,
                                ),
                                child: IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Expanded(
                                        flex: 7,
                                        child: _ContinueReadingBanner(
                                          book: spotlight,
                                          theme: theme,
                                          surface: surface,
                                          compact: false,
                                          horizontalPadding: 0,
                                          topPadding: 0,
                                          onOpen: () => _openBook(spotlight),
                                          onInfo: () =>
                                              _showBookInfo(spotlight),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        flex: 4,
                                        child: _ReadingJourneyHeroCard(
                                          statsRepo: _stats,
                                          theme: theme,
                                          surface: surface,
                                          onTap: _openJourneySheet,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else
                            SliverToBoxAdapter(
                              child: _ReadingJourneyStrip(
                                statsRepo: _stats,
                                theme: theme,
                                surface: surface,
                                compact: adaptive.isCompact ||
                                    adaptive.isShortLandscapePhone,
                                dense: adaptive.denseBookshelf,
                                horizontalInset: horizontalInset,
                                onTap: _openJourneySheet,
                              ),
                            ),
                        if (_searchOpen && allSorted.isNotEmpty)
                          SliverToBoxAdapter(
                            child: _buildSearchStrip(
                              theme,
                              surface,
                              horizontalInset,
                            ),
                          ),
                        if (allSorted.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: _EmptyShelf(
                              surface: surface,
                              onImport: _openImportBrowser,
                            ),
                          )
                        else ...[
                          if (!isSearching &&
                              spotlight != null &&
                              !adaptive.showSplitShelfHero)
                            SliverToBoxAdapter(
                              child: _ContinueReadingBanner(
                                book: spotlight,
                                theme: theme,
                                surface: surface,
                                compact: adaptive.isCompact ||
                                    adaptive.isShortLandscapePhone,
                                dense: adaptive.denseBookshelf,
                                horizontalPadding: horizontalInset,
                                topPadding: adaptive.denseBookshelf ? 6 : 14,
                                onOpen: () => _openBook(spotlight),
                                onInfo: () => _showBookInfo(spotlight),
                              ),
                            ),
                          if (allSorted.length > 2)
                            SliverToBoxAdapter(
                              child: _buildStatusFilterStrip(
                                theme: theme,
                                surface: surface,
                                counts: counts,
                                horizontalInset: horizontalInset,
                                dense: adaptive.denseBookshelf,
                              ),
                            ),
                          if (filtered.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _EmptySearch(
                                query: _searchQuery,
                                filterLabel:
                                    _statusFilter == _ShelfStatusFilter.all
                                        ? null
                                        : _statusFilter.label,
                                surface: surface,
                                onClear: _clearSearchAndFilters,
                              ),
                            )
                          else if (viewMode == ShelfViewMode.grid)
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalInset,
                                adaptive.denseBookshelf ? 8 : 16,
                                horizontalInset,
                                listBottomPadding,
                              ),
                              sliver: SliverGrid(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  mainAxisSpacing: adaptive.gridMainGap,
                                  crossAxisSpacing: adaptive.gridGap,
                                  childAspectRatio:
                                      adaptive.shelfGridAspectRatio,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final book = filtered[index];
                                    return BookCard(
                                      key: ValueKey(book.id),
                                      book: book,
                                      selectionMode: selecting,
                                      selected: _selectedIds.contains(book.id),
                                      preferredCoverWidth: gridCoverWidth,
                                      dense: adaptive.denseBookshelf,
                                      onToggleSelect: () =>
                                          _toggleSelectBook(book.id),
                                      onOpen: () => _openBook(book),
                                      onInfo: () => _showBookInfo(book),
                                      onResetProgress: () =>
                                          _confirmResetProgress(book),
                                      onDelete: () => _confirmDelete(book),
                                    );
                                  },
                                  childCount: filtered.length,
                                  addAutomaticKeepAlives: false,
                                ),
                              ),
                            )
                          else if (adaptive.useTwoColumnShelfList)
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalInset,
                                adaptive.denseBookshelf ? 8 : 16,
                                horizontalInset,
                                listBottomPadding,
                              ),
                              sliver: SliverGrid(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  mainAxisSpacing:
                                      adaptive.denseBookshelf ? 8 : 14,
                                  crossAxisSpacing:
                                      adaptive.denseBookshelf ? 10 : 16,
                                  mainAxisExtent:
                                      adaptive.shelfTwoColumnListExtent,
                                ),
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final book = filtered[index];
                                    return BookListTile(
                                      key: ValueKey('list_${book.id}'),
                                      book: book,
                                      selectionMode: selecting,
                                      selected: _selectedIds.contains(book.id),
                                      dense: adaptive.denseBookshelf,
                                      onToggleSelect: () =>
                                          _toggleSelectBook(book.id),
                                      onOpen: () => _openBook(book),
                                      onInfo: () => _showBookInfo(book),
                                      onResetProgress: () =>
                                          _confirmResetProgress(book),
                                      onDelete: () => _confirmDelete(book),
                                    );
                                  },
                                  childCount: filtered.length,
                                  addAutomaticKeepAlives: false,
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalInset,
                                adaptive.denseBookshelf ? 8 : 16,
                                horizontalInset,
                                listBottomPadding,
                              ),
                              sliver: SliverFixedExtentList(
                                itemExtent: adaptive.shelfListItemExtent,
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final book = filtered[index];
                                    return Padding(
                                      padding: EdgeInsets.only(
                                        bottom:
                                            adaptive.denseBookshelf ? 6 : 12,
                                      ),
                                      child: BookListTile(
                                        key: ValueKey('list_${book.id}'),
                                        book: book,
                                        selectionMode: selecting,
                                        selected:
                                            _selectedIds.contains(book.id),
                                        dense: adaptive.denseBookshelf,
                                        onToggleSelect: () =>
                                            _toggleSelectBook(book.id),
                                        onOpen: () => _openBook(book),
                                        onInfo: () => _showBookInfo(book),
                                        onResetProgress: () =>
                                            _confirmResetProgress(book),
                                        onDelete: () => _confirmDelete(book),
                                      ),
                                    );
                                  },
                                  childCount: filtered.length,
                                  addAutomaticKeepAlives: false,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                ValueListenableBuilder<bool>(
                  valueListenable: _showBackToTop,
                  builder: (context, visible, _) {
                    if (!visible || allSorted.length <= 24) {
                      return const SizedBox.shrink();
                    }
                    return Positioned(
                      right: horizontalInset,
                      bottom: (selecting ? 90.0 : 20.0) +
                          MediaQuery.paddingOf(context).bottom,
                      child: Material(
                        color: surface.card,
                        elevation: 6,
                        shadowColor: Colors.black.withValues(alpha: 0.16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                          side: BorderSide(color: surface.hairline),
                        ),
                        child: InkWell(
                          onTap: _scrollToTop,
                          borderRadius: BorderRadius.circular(22),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 9,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.vertical_align_top_rounded,
                                  size: 16,
                                  color: theme.colorScheme.primary,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '顶部',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                if (selecting)
                  Positioned(
                    left: horizontalInset,
                    right: horizontalInset,
                    bottom: MediaQuery.paddingOf(context).bottom + 14,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: _BatchSelectionBar(
                          selectedCount: _selectedIds.length,
                          allVisibleSelected: filtered.isNotEmpty &&
                              filtered.length <= _selectedIds.length &&
                              filtered.every((b) => _selectedIds.contains(b.id)),
                          theme: theme,
                          surface: surface,
                          onToggleSelectAll: () =>
                              _toggleSelectAllBooks(filtered),
                          onReset: () => _confirmBatchReset(allSorted),
                          onDelete: () => _confirmBatchDelete(allSorted),
                          onDone: () => _toggleSelectionMode(false),
                        ),
                      ),
                    ),
                  ),
                ValueListenableBuilder<_ImportProgressState?>(
                  valueListenable: _importState,
                  builder: (context, state, _) {
                    if (state == null) return const SizedBox.shrink();
                    return Positioned.fill(
                      child: _ImportOverlay(
                        state: state,
                        surface: surface,
                        theme: theme,
                        onCancel: _cancelImport,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader({
    required ThemeData theme,
    required AppSurface surface,
    required List<Book> allBooks,
    required List<Book> visibleBooks,
    required int totalChars,
    required AppAdaptive adaptive,
    required double horizontalInset,
  }) {
    final currentSort = widget.settings.settings.bookSort;
    final viewMode = widget.settings.settings.shelfView;
    final themePref = widget.settings.settings.themePreference;
    final narrow = adaptive.isCompact;
    final tight = adaptive.width < 380;
    final dense = adaptive.denseBookshelf;
    final storageNote = widget.library.storageBytes > 0
        ? ' · 占用 ${Fmt.fileSize(widget.library.storageBytes)}'
        : '';

    final subtitle = allBooks.isEmpty
        ? '你的私人离线书库'
        : (_searchQuery.trim().isNotEmpty ||
                _statusFilter != _ShelfStatusFilter.all
            ? '显示 ${Fmt.number(visibleBooks.length)} / ${Fmt.number(allBooks.length)} 本'
            : '${Fmt.number(allBooks.length)} 本藏书 · 共 ${Fmt.charCount(totalChars)}$storageNote');

    final themeIcon = switch (themePref) {
      AppThemePreference.system => Icons.brightness_auto_rounded,
      AppThemePreference.light => Icons.light_mode_rounded,
      AppThemePreference.dark => Icons.dark_mode_rounded,
    };
    final controlGap = adaptive.isMedium || tight ? 6.0 : 8.0;

    final hasCustomFontScale =
        (widget.settings.settings.uiFontScale - 1.0).abs() > 0.01 ||
            (widget.settings.settings.reader.fontSize - 19.0).abs() > 0.1;

    final utilityControls = <Widget>[
      if (allBooks.isNotEmpty) ...[
        _HeaderIconButton(
          tooltip: _searchOpen ? '收起搜索' : '搜索书架',
          icon: _searchOpen ? Icons.search_off_rounded : Icons.search_rounded,
          active: _searchOpen,
          dense: dense,
          surface: surface,
          theme: theme,
          onTap: _toggleSearch,
        ),
        SizedBox(width: controlGap),
        _HeaderIconButton(
          tooltip: _selectionMode ? '退出批量管理' : '批量管理',
          icon: Icons.checklist_rounded,
          active: _selectionMode,
          dense: dense,
          surface: surface,
          theme: theme,
          onTap: _toggleSelectionMode,
        ),
        SizedBox(width: controlGap),
        _HeaderIconButton(
          tooltip:
              viewMode == ShelfViewMode.grid ? '切换为书目列表' : '切换为封面网格',
          icon: viewMode == ShelfViewMode.grid
              ? Icons.view_agenda_outlined
              : Icons.grid_view_rounded,
          dense: dense,
          surface: surface,
          theme: theme,
          onTap: _toggleViewMode,
        ),
        SizedBox(width: controlGap),
      ],
      _HeaderIconButton(
        tooltip: '字体大小设置',
        icon: Icons.format_size_rounded,
        active: hasCustomFontScale,
        dense: dense,
        surface: surface,
        theme: theme,
        onTap: _openFontSettings,
      ),
      SizedBox(width: controlGap),
      _HeaderIconButton(
        tooltip: '外观：${themePref.label}（点击切换）',
        icon: themeIcon,
        dense: dense,
        surface: surface,
        theme: theme,
        onTap: _cycleTheme,
      ),
      SizedBox(width: controlGap),
      PopupMenuButton<BookSort>(
        tooltip: '排序：${currentSort.label}',
        initialValue: currentSort,
        position: PopupMenuPosition.under,
        color: theme.colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        onSelected: widget.settings.updateSort,
        itemBuilder: (context) => [
          for (final sort in BookSort.values)
            PopupMenuItem<BookSort>(
              value: sort,
              child: Row(
                children: [
                  Text(
                    sort.label,
                    style: TextStyle(
                      fontSize: 13,
                      color: sort == currentSort
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                  const Spacer(),
                  if (sort == currentSort)
                    Icon(
                      Icons.check_rounded,
                      size: 17,
                      color: theme.colorScheme.primary,
                    ),
                ],
              ),
            ),
        ],
        child: Container(
          width: dense ? 34 : 38,
          height: dense ? 34 : 38,
          decoration: BoxDecoration(
            color: surface.card,
            borderRadius: BorderRadius.circular(dense ? 10 : 11),
            border: Border.all(color: surface.hairline),
          ),
          child: Icon(
            Icons.swap_vert_rounded,
            size: dense ? 17 : 19,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.74),
          ),
        ),
      ),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalInset,
        dense ? 6 : (narrow ? 16 : 22),
        horizontalInset,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              InkWell(
                onTap: _showAboutDialog,
                borderRadius: BorderRadius.circular(14),
                child: Tooltip(
                  message: '关于拾卷',
                  child: ShijuanLogo(
                    size: dense ? 35 : (narrow ? 38 : 42),
                    variant: ShijuanLogoVariant.emblem,
                  ),
                ),
              ),
              SizedBox(width: tight ? 10 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          '书架',
                          style: AppTheme.serif(
                            narrow ? (dense ? 23 : 25) : (adaptive.isMedium ? 27 : 30),
                            color: theme.colorScheme.onSurface,
                            letterSpacing: 1.4,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: surface.sealSoft,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: surface.seal.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Text(
                            '拾卷',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: surface.seal,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: dense ? 3 : 5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: dense ? 11.5 : 12,
                        color: surface.muted,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (!narrow) ...[
                ...utilityControls,
                SizedBox(width: adaptive.isMedium ? 8 : 10),
              ],
              FilledButton.icon(
                onPressed: _openImportBrowser,
                style: FilledButton.styleFrom(
                  tapTargetSize:
                      dense ? MaterialTapTargetSize.shrinkWrap : null,
                  padding: EdgeInsets.symmetric(
                    horizontal: tight ? 12 : (narrow ? 14 : 18),
                    vertical: dense ? 9 : 12,
                  ),
                ),
                icon: Icon(Icons.add_rounded, size: dense ? 17 : 19),
                label: const Text('导入书籍'),
              ),
            ],
          ),
          if (narrow) ...[
            SizedBox(height: dense ? 6 : 14),
            Row(
              children: [
                ...utilityControls,
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      currentSort.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: surface.muted),
                    ),
                  ),
                ),
              ],
            ),
          ],
          SizedBox(height: dense ? 7 : 18),
          Divider(height: 1, color: surface.hairline),
        ],
      ),
    );
  }

  Widget _buildSearchStrip(
    ThemeData theme,
    AppSurface surface,
    double horizontalInset,
  ) {
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalInset, 14, horizontalInset, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: TextField(
            controller: _searchController,
            focusNode: _searchFocus,
            style: TextStyle(fontSize: 13.5, color: theme.colorScheme.onSurface),
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              isDense: true,
              hintText: '搜索书名、作者或最近读到的章节…',
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 19,
                color: surface.muted,
              ),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      tooltip: '清空',
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: surface.muted,
                      ),
                      onPressed: () {
                        _searchDebounce?.cancel();
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusFilterStrip({
    required ThemeData theme,
    required AppSurface surface,
    required _ShelfCounts counts,
    required double horizontalInset,
    bool dense = false,
  }) {
    final items = <({_ShelfStatusFilter filter, int count})>[
      (filter: _ShelfStatusFilter.all, count: counts.all),
      (filter: _ShelfStatusFilter.reading, count: counts.reading),
      (filter: _ShelfStatusFilter.unread, count: counts.unread),
      (filter: _ShelfStatusFilter.finished, count: counts.finished),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalInset,
        dense ? 6 : 14,
        horizontalInset,
        0,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) SizedBox(width: dense ? 6 : 8),
              _StatusFilterChip(
                label: '${items[i].filter.label} · ${Fmt.number(items[i].count)}',
                selected: _statusFilter == items[i].filter,
                dense: dense,
                theme: theme,
                surface: surface,
                onTap: () {
                  if (_statusFilter == items[i].filter) return;
                  setState(() => _statusFilter = items[i].filter);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusFilterChip extends StatelessWidget {
  const _StatusFilterChip({
    required this.label,
    required this.selected,
    required this.theme,
    required this.surface,
    required this.onTap,
    this.dense = false,
  });

  final String label;
  final bool selected;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? theme.colorScheme.primary.withValues(alpha: 0.12)
          : surface.card,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: dense ? 10 : 12,
            vertical: dense ? 4 : 6,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary.withValues(alpha: 0.45)
                  : surface.hairline,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? theme.colorScheme.primary : surface.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.tooltip,
    required this.icon,
    required this.surface,
    required this.theme,
    required this.onTap,
    this.active = false,
    this.dense = false,
  });

  final String tooltip;
  final IconData icon;
  final AppSurface surface;
  final ThemeData theme;
  final VoidCallback onTap;
  final bool active;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final boxSize = dense ? 34.0 : 38.0;
    final radius = dense ? 10.0 : 11.0;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? theme.colorScheme.primaryContainer : surface.card,
        borderRadius: BorderRadius.circular(radius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(radius),
          child: Container(
            width: boxSize,
            height: boxSize,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: active
                    ? theme.colorScheme.primary.withValues(alpha: 0.4)
                    : surface.hairline,
              ),
            ),
            child: Icon(
              icon,
              size: dense ? 17 : 18,
              color: active
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurface.withValues(alpha: 0.74),
            ),
          ),
        ),
      ),
    );
  }
}

/// Spotlight card highlighting the book currently being read.
class _ContinueReadingBanner extends StatelessWidget {
  const _ContinueReadingBanner({
    required this.book,
    required this.theme,
    required this.surface,
    required this.compact,
    this.dense = false,
    this.horizontalPadding = 20,
    this.topPadding = 14,
    required this.onOpen,
    required this.onInfo,
  });

  final Book book;
  final ThemeData theme;
  final AppSurface surface;
  final bool compact;
  final bool dense;
  final double horizontalPadding;
  final double topPadding;
  final VoidCallback onOpen;
  final VoidCallback onInfo;

  @override
  Widget build(BuildContext context) {
    final progress = book.progress.percent.clamp(0.0, 1.0);
    final remainingChars =
        ((1.0 - progress) * book.charCount).round().clamp(0, book.charCount);
    final isFinished = progress >= 0.999;
    final slimBanner = compact && dense;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding,
        horizontalPadding,
        topPadding == 0 ? 0 : 4,
      ),
      child: Material(
        color: surface.card,
        borderRadius: BorderRadius.circular(slimBanner ? 16 : 20),
        child: InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(slimBanner ? 16 : 20),
          child: Container(
            padding: EdgeInsets.all(slimBanner ? 11 : (compact ? 16 : 20)),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(slimBanner ? 16 : 20),
              border: Border.all(color: surface.hairline),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  surface.elevated,
                  surface.tint.withValues(alpha: 0.42),
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              children: [
                SizedBox(
                  width: slimBanner ? 50 : (compact ? 64 : 76),
                  height: slimBanner ? 68 : (compact ? 88 : 104),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(slimBanner ? 9 : 11),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.20),
                          blurRadius: slimBanner ? 8 : 12,
                          offset: Offset(0, slimBanner ? 3 : 5),
                        ),
                      ],
                    ),
                    child: BookCoverArt(
                      book: book,
                      compact: true,
                      showWatermark: false,
                      showTitle: !compact,
                      borderRadius: slimBanner ? 9 : 11,
                    ),
                  ),
                ),
                SizedBox(width: slimBanner ? 12 : (compact ? 14 : 20)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: surface.sealSoft,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              isFinished ? '最近读完' : '案头续读',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: surface.seal,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              book.displayAuthor,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: surface.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: slimBanner ? 4 : 8),
                      Text(
                        book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.serif(
                          book.title.trim().runes.length > 24
                              ? (slimBanner ? 13.5 : (compact ? 15.5 : 18.5))
                              : (book.title.trim().runes.length > 14
                                  ? (slimBanner ? 14.5 : (compact ? 16.5 : 19.5))
                                  : (slimBanner ? 16 : (compact ? 18 : 21))),
                          color: theme.colorScheme.onSurface,
                          height: 1.2,
                          letterSpacing:
                              book.title.trim().runes.length > 18 ? 0.2 : 0.5,
                        ),
                      ),
                      SizedBox(height: slimBanner ? 2 : 4),
                      Text(
                        book.lastChapterTitle.isEmpty
                            ? '第 ${book.progress.chapterIndex + 1} / ${book.chapterCount} 章'
                            : '读至：${book.lastChapterTitle}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: slimBanner ? 11.5 : 12,
                          color: theme.colorScheme.onSurface
                              .withValues(alpha: 0.72),
                        ),
                      ),
                      SizedBox(height: slimBanner ? 6 : 10),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 4.5,
                                backgroundColor: theme.colorScheme.primary
                                    .withValues(alpha: 0.12),
                                color: isFinished
                                    ? surface.seal
                                    : theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            isFinished
                                ? '100%'
                                : '${Fmt.percent(progress)} · 还需${Fmt.remainingTime(remainingChars)}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isFinished
                                  ? surface.seal
                                  : theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 20),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FilledButton.icon(
                        onPressed: onOpen,
                        icon: const Icon(Icons.menu_book_rounded, size: 17),
                        label: Text(isFinished ? '重温本书' : '继续阅读'),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: onInfo,
                        child: Text(
                          '书籍详情',
                          style: TextStyle(fontSize: 12, color: surface.muted),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf({required this.surface, required this.onImport});

  final AppSurface surface;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: surface.tint.withValues(alpha: 0.55),
                border: Border.all(color: surface.hairline),
              ),
              child: const Center(
                child: ShijuanLogo(
                  size: 74,
                  variant: ShijuanLogoVariant.mark,
                ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              '书架还是空的',
              style: AppTheme.serif(
                24,
                color: theme.colorScheme.onSurface,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '支持导入本地 TXT、EPUB、MOBI、PDF、Word 文档\n自动识别编码、拆分目录并压缩保存在书库中',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.7,
                color: surface.muted,
              ),
            ),
            const SizedBox(height: 26),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.folder_open_rounded, size: 18),
              label: const Text('选择本地书籍'),
            ),
            const SizedBox(height: 22),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _FeatureChip(label: 'TXT · EPUB · MOBI', surface: surface),
                _FeatureChip(label: 'PDF · Word 支持', surface: surface),
                _FeatureChip(label: '压缩存储 · 纯净离线', surface: surface),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.label, required this.surface});

  final String label;
  final AppSurface surface;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: surface.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: surface.hairline),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, color: surface.muted),
      ),
    );
  }
}

class _EmptySearch extends StatelessWidget {
  const _EmptySearch({
    required this.query,
    required this.surface,
    required this.onClear,
    this.filterLabel,
  });

  final String query;
  final String? filterLabel;
  final AppSurface surface;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trimmed = query.trim();
    final message = trimmed.isNotEmpty
        ? '没有找到「$trimmed」相关的书籍'
        : '当前「${filterLabel ?? '筛选'}」分类暂无书籍';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off_rounded, size: 42, color: surface.muted),
            const SizedBox(height: 14),
            Text(
              message,
              style: TextStyle(fontSize: 15, color: theme.colorScheme.onSurface),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: onClear,
              child: Text(trimmed.isNotEmpty ? '清空搜索' : '查看全部书籍'),
            ),
          ],
        ),
      ),
    );
  }
}

enum _AndroidImportMode { files, folder }

class _AndroidImportOptionTile extends StatelessWidget {
  const _AndroidImportOptionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.theme,
    required this.surface,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: surface.tint.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: surface.hairline),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 11.5, color: surface.muted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 19, color: surface.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportOverlay extends StatelessWidget {
  const _ImportOverlay({
    required this.state,
    required this.surface,
    required this.theme,
    required this.onCancel,
  });

  final _ImportProgressState state;
  final AppSurface surface;
  final ThemeData theme;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final pct = state.progress == null
        ? ''
        : ' (${(state.progress!.clamp(0.0, 1.0) * 100).round()}%)';
    return Stack(
      children: [
        Positioned.fill(
          child: ModalBarrier(
            dismissible: false,
            color: Colors.black.withValues(alpha: 0.24),
          ),
        ),
        Center(
          child: Material(
            color: surface.card,
            elevation: 14,
            shadowColor: Colors.black.withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              width: math.min(368, MediaQuery.sizeOf(context).width - 48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const ShijuanLogo(
                          size: 38,
                          variant: ShijuanLogoVariant.emblem,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                state.total == 0 && state.progress == null
                                    ? '正在嗅探目录'
                                    : '正在导入书库',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                              if (state.total > 1)
                                Text(
                                  '已完成 ${Fmt.number(state.completed)} / ${Fmt.number(state.total)}$pct',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: theme.colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      state.status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: surface.muted),
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: state.progress,
                        minHeight: 4,
                        backgroundColor:
                            theme.colorScheme.primary.withValues(alpha: 0.12),
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '多线程解析、自动分章并压缩存入本地书库',
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.4,
                              color: surface.muted.withValues(alpha: 0.9),
                            ),
                          ),
                        ),
                        if (state.total > 4 || state.cancellable) ...[
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: state.cancelling ? null : onCancel,
                            child: Text(
                              state.total == 0
                                  ? (state.cancelling ? '取消中…' : '取消')
                                  : (state.cancelling ? '停止中…' : '停止导入'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

enum _BookInfoResult { read, reset, reformat }

class _BookInfoDialog extends StatelessWidget {
  const _BookInfoDialog({required this.book});

  final Book book;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    final progress = book.progress.percent.clamp(0.0, 1.0);
    final remainingChars =
        ((1.0 - progress) * book.charCount).round().clamp(0, book.charCount);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      backgroundColor: surface.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 66,
                    height: 90,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: BookCoverArt(
                        book: book,
                        compact: true,
                        showWatermark: false,
                        showTitle: false,
                        borderRadius: 10,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          book.title,
                          style: AppTheme.serif(
                            book.title.trim().runes.length > 22 ? 17 : 20,
                            color: theme.colorScheme.onSurface,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          book.displayAuthor,
                          style: TextStyle(fontSize: 12.5, color: surface.muted),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _FeatureChip(
                              label: '${book.chapterCount} 章',
                              surface: surface,
                            ),
                            _FeatureChip(
                              label: Fmt.charCount(book.charCount),
                              surface: surface,
                            ),
                            _FeatureChip(
                              label: book.encoding,
                              surface: surface,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: surface.tint.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: surface.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          book.progress.isStarted ? '当前阅读进度' : '尚未开始阅读',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          book.progress.isStarted
                              ? Fmt.percent(progress)
                              : '0%',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 4,
                        backgroundColor:
                            theme.colorScheme.primary.withValues(alpha: 0.12),
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      book.progress.isStarted
                          ? '${book.lastChapterTitle.isEmpty ? '第 ${book.progress.chapterIndex + 1} 章' : book.lastChapterTitle} · ${Fmt.remainingTime(remainingChars)}'
                          : '全书约需 ${Fmt.remainingTime(book.charCount)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: surface.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _InfoRow(label: '原始文件', value: book.fileName),
              _InfoRow(label: '文件大小', value: Fmt.fileSize(book.fileSize)),
              _InfoRow(label: '导入时间', value: Fmt.dateTime(book.importedAt)),
              if (book.progress.updatedAt != null)
                _InfoRow(
                  label: '最近阅读',
                  value: Fmt.dateTime(book.progress.updatedAt!),
                ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () => Navigator.of(context).pop(_BookInfoResult.reformat),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: surface.tint.withValues(alpha: 0.38),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: surface.hairline),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_fix_high_rounded,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '重整章节与排版',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                            Text(
                              '合并错乱断行 · 净化水印 · 智能修复漏分章节',
                              style: TextStyle(
                                fontSize: 10.5,
                                color: surface.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: surface.muted,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  if (book.progress.isStarted)
                    TextButton(
                      onPressed: () =>
                          Navigator.of(context).pop(_BookInfoResult.reset),
                      child: Text(
                        '重置进度',
                        style: TextStyle(color: surface.muted),
                      ),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('关闭'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(_BookInfoResult.read),
                    child: Text(book.progress.isStarted ? '继续阅读' : '开始阅读'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AboutShijuanDialog extends StatelessWidget {
  const _AboutShijuanDialog({
    required this.bookCount,
    required this.storageBytes,
    required this.legacyUncompressedCount,
    required this.dataDir,
    required this.onCompressLegacy,
  });

  final int bookCount;
  final int storageBytes;
  final int legacyUncompressedCount;
  final String dataDir;
  final VoidCallback onCompressLegacy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      backgroundColor: surface.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(26, 28, 26, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ShijuanLogo(size: 70, variant: ShijuanLogoVariant.emblem),
              const SizedBox(height: 16),
              Text(
                '拾卷 · ShiJuan Reader',
                style: AppTheme.serif(
                  21,
                  color: theme.colorScheme.onSurface,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '静心离线 · 多格式本地书库阅读器',
                style: TextStyle(fontSize: 12.5, color: surface.muted),
              ),
              const SizedBox(height: 18),
              Divider(height: 1, color: surface.hairline),
              const SizedBox(height: 14),
              _InfoRow(
                label: '当前藏书',
                value:
                    '$bookCount 本 · 占用 ${Fmt.fileSize(storageBytes)}（Gzip 压缩存储）',
              ),
              _InfoRow(
                label: '支持格式',
                value: 'TXT · EPUB · MOBI · AZW3 · PDF · Word',
              ),
              _InfoRow(label: '书库目录', value: dataDir),
              _InfoRow(
                label: '内置字体',
                value: '文楷 / 宋体 / 黑体（SIL OFL 1.1）',
              ),
              _InfoRow(
                label: '阅读快捷键',
                value: '← → 空格翻页 · M 菜单 · T 目录 · S 排版 · N 日夜',
              ),
              if (legacyUncompressedCount > 0) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: surface.tint,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: surface.hairline),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '检测到 $legacyUncompressedCount 本旧版未压缩书籍，可一键压缩以节省约 50% 空间',
                          style: TextStyle(
                            fontSize: 12,
                            color: surface.muted,
                            height: 1.45,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          onCompressLegacy();
                        },
                        child: const Text('一键压缩'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('知道了'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BatchSelectionBar extends StatelessWidget {
  const _BatchSelectionBar({
    required this.selectedCount,
    required this.allVisibleSelected,
    required this.theme,
    required this.surface,
    required this.onToggleSelectAll,
    required this.onReset,
    required this.onDelete,
    required this.onDone,
  });

  final int selectedCount;
  final bool allVisibleSelected;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onToggleSelectAll;
  final VoidCallback onReset;
  final VoidCallback onDelete;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final cs = theme.colorScheme;
    final hasSelection = selectedCount > 0;

    List<Widget> buildActionButtons({required bool includeDone}) {
      return [
        OutlinedButton.icon(
          onPressed: onToggleSelectAll,
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
          icon: Icon(
            allVisibleSelected
                ? Icons.deselect_rounded
                : Icons.select_all_rounded,
            size: 16,
          ),
          label: Text(allVisibleSelected ? '取消全选' : '全选'),
        ),
        OutlinedButton.icon(
          onPressed: hasSelection ? onReset : null,
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          ),
          icon: const Icon(Icons.restart_alt_rounded, size: 16),
          label: const Text('重置进度'),
        ),
        FilledButton.tonalIcon(
          onPressed: hasSelection ? onDelete : null,
          style: FilledButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            foregroundColor: hasSelection ? cs.error : null,
            backgroundColor: hasSelection
                ? cs.errorContainer.withValues(alpha: 0.65)
                : null,
          ),
          icon: const Icon(Icons.delete_outline_rounded, size: 16),
          label: const Text('移出书架'),
        ),
        if (includeDone)
          TextButton(
            onPressed: onDone,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            child: const Text('完成'),
          ),
      ];
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: surface.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.primary.withValues(alpha: 0.25)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final status = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.checklist_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  selectedCount == 0 ? '点击书籍卡片多选' : '已选择 $selectedCount 本',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          );

          if (constraints.maxWidth >= 580) {
            return Row(
              children: [
                Expanded(child: status),
                const SizedBox(width: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: buildActionButtons(includeDone: true),
                ),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: status),
                  TextButton(
                    onPressed: onDone,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    child: const Text('退出管理'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: buildActionButtons(includeDone: false),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).extension<AppSurface>()!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: TextStyle(fontSize: 11.5, color: surface.muted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurface,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact reading journey summary strip connecting bookshelf & milestones.
class _ReadingJourneyStrip extends StatelessWidget {
  const _ReadingJourneyStrip({
    required this.statsRepo,
    required this.theme,
    required this.surface,
    required this.compact,
    this.dense = false,
    required this.horizontalInset,
    required this.onTap,
  });

  final StatsRepository statsRepo;
  final ThemeData theme;
  final AppSurface surface;
  final bool compact;
  final bool dense;
  final double horizontalInset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final stats = statsRepo.stats;
    final todayMins = statsRepo.todayReadingSeconds ~/ 60;
    final goalProgress = statsRepo.todayGoalProgress;
    final unlockedCount =
        StampId.values.where((s) => stats.isUnlocked(s)).length;
    final latestUnlocked = StampId.values.lastWhere(
      (s) => stats.isUnlocked(s),
      orElse: () => StampId.firstOpen,
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalInset,
        dense ? 6 : 14,
        horizontalInset,
        0,
      ),
      child: Material(
        color: surface.card,
        borderRadius: BorderRadius.circular(dense ? 12 : 15),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(dense ? 12 : 15),
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: dense ? 12 : 14,
              vertical: dense ? 6 : 10,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: surface.hairline),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 28,
                  height: 28,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CircularProgressIndicator(
                        value: goalProgress,
                        strokeWidth: 3,
                        strokeCap: StrokeCap.round,
                        backgroundColor:
                            theme.colorScheme.primary.withValues(alpha: 0.12),
                        color: goalProgress >= 1.0
                            ? surface.seal
                            : theme.colorScheme.primary,
                      ),
                      if (unlockedCount > 0)
                        SealStampBadge(
                          stamp: latestUnlocked,
                          unlocked: true,
                          size: 16,
                        )
                      else
                        Icon(
                          Icons.auto_stories_outlined,
                          size: 13,
                          color: surface.muted,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    todayMins > 0
                        ? '今日已读 $todayMins / ${stats.dailyGoalMinutes} 分钟'
                            '${stats.streakDays > 0 ? ' · 连续 ${stats.streakDays} 天' : ''}'
                        : (stats.streakDays > 0
                            ? '连续拾卷 ${stats.streakDays} 天 · 今日尚未展卷'
                            : '拾卷印记 · 每日阅读 ${stats.dailyGoalMinutes} 分钟目标'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
                if (!compact && stats.totalPagesTurned > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    '累计翻阅 ${Fmt.number(stats.totalPagesTurned)} 页',
                    style: TextStyle(fontSize: 11, color: surface.muted),
                  ),
                ],
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: unlockedCount > 0
                        ? surface.sealSoft
                        : surface.tint.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '印章 $unlockedCount/${StampId.values.length}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: unlockedCount > 0 ? surface.seal : surface.muted,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: surface.muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Companion card rendered alongside the spotlight banner on landscape tablets
/// and wide desktop screens.
class _ReadingJourneyHeroCard extends StatelessWidget {
  const _ReadingJourneyHeroCard({
    required this.statsRepo,
    required this.theme,
    required this.surface,
    required this.onTap,
  });

  final StatsRepository statsRepo;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final stats = statsRepo.stats;
    final todayMins = statsRepo.todayReadingSeconds ~/ 60;
    final goalProgress = statsRepo.todayGoalProgress;
    final unlockedStamps =
        StampId.values.where((s) => stats.isUnlocked(s)).toList();
    final unlockedCount = unlockedStamps.length;
    final latestUnlocked =
        unlockedStamps.isNotEmpty ? unlockedStamps.last : StampId.firstOpen;

    return Material(
      color: surface.card,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: surface.hairline),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                surface.card,
                surface.tint.withValues(alpha: 0.36),
              ],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 42,
                    height: 42,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 40,
                          height: 40,
                          child: CircularProgressIndicator(
                            value: goalProgress,
                            strokeWidth: 4,
                            strokeCap: StrokeCap.round,
                            backgroundColor: theme.colorScheme.primary
                                .withValues(alpha: 0.12),
                            color: goalProgress >= 1.0
                                ? surface.seal
                                : theme.colorScheme.primary,
                          ),
                        ),
                        if (unlockedCount > 0)
                          SealStampBadge(
                            stamp: latestUnlocked,
                            unlocked: true,
                            size: 22,
                          )
                        else
                          Icon(
                            Icons.auto_stories_outlined,
                            size: 16,
                            color: surface.muted,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '拾卷印记',
                              style: AppTheme.serif(
                                16,
                                color: theme.colorScheme.onSurface,
                                height: 1.2,
                              ),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: unlockedCount > 0
                                    ? surface.sealSoft
                                    : surface.tint.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '印章 $unlockedCount/${StampId.values.length}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: unlockedCount > 0
                                      ? surface.seal
                                      : surface.muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          todayMins > 0
                              ? '今日已读 $todayMins / ${stats.dailyGoalMinutes} 分钟'
                              : (stats.streakDays > 0
                                  ? '连续拾卷 ${stats.streakDays} 天'
                                  : '每日阅读 ${stats.dailyGoalMinutes} 分钟目标'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: surface.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (unlockedStamps.isEmpty)
                    Text(
                      '展卷阅读即可集朱砂印章',
                      style: TextStyle(fontSize: 11.5, color: surface.muted),
                    )
                  else
                    for (final s in unlockedStamps.take(5))
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: SealStampBadge(
                          stamp: s,
                          unlocked: true,
                          size: 22,
                        ),
                      ),
                  const Spacer(),
                  Text(
                    stats.streakDays > 0 ? '连读 ${stats.streakDays} 天' : '印章墙',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Presents [ImportManifestPage] for a scanned Android SAF folder session and
/// returns the subset of entries confirmed by the user, or `null` if cancelled.
Future<List<AndroidImportEntry>?> reviewAndroidFolderEntries({
  required BuildContext context,
  required LibraryRepository library,
  required String sourceLabel,
  required List<AndroidImportEntry> entries,
}) async {
  final manifestEntries = ImportManifestEntry.buildList(
    items: [
      for (final item in entries)
        (
          name: item.name,
          size: item.size,
          relativeDir: item.relativeDir,
          path: null,
          token: item.token,
        ),
    ],
    knownBookKeys: library.buildDedupKeySet(),
    keyFor: LibraryRepository.dedupKeyFor,
  );

  final confirmed = await Navigator.of(context).push<List<ImportManifestEntry>>(
    MaterialPageRoute<List<ImportManifestEntry>>(
      builder: (_) => ImportManifestPage(
        sourceLabel: sourceLabel,
        entries: manifestEntries,
      ),
    ),
  );
  if (confirmed == null || confirmed.isEmpty) return null;

  return [
    for (final entry in confirmed)
      if (entry.token != null)
        AndroidImportEntry(
          token: entry.token!,
          name: entry.name,
          size: entry.size,
          relativeDir: entry.relativeDir,
        ),
  ];
}
