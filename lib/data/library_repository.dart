import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/formatters.dart';
import '../data/models/book.dart';
import '../data/models/chapter.dart';
import '../data/models/reader_settings.dart';
import '../data/models/reading_stats.dart';
import 'formats/document_parser.dart';
import 'txt/parser.dart';
import 'txt/reflower.dart';

class BookText {
  const BookText({required this.content, required this.chapters});

  final String content;
  final List<Chapter> chapters;
}

class ImportFailure {
  const ImportFailure(this.fileName, this.message);

  final String fileName;
  final String message;
}

class ImportSummary {
  const ImportSummary({
    required this.added,
    required this.skipped,
    required this.failures,
    this.cancelled = false,
  });

  final List<Book> added;
  final List<String> skipped;
  final List<ImportFailure> failures;
  final bool cancelled;

  bool get isEmpty => added.isEmpty && skipped.isEmpty && failures.isEmpty;
}

/// Cooperative cancellation token for long-running batch imports.
class ImportCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

/// Lightweight metadata entry for a staged Android SAF document before copying
/// its bytes into cache.
class AndroidImportEntry {
  const AndroidImportEntry({
    required this.token,
    required this.name,
    required this.size,
    this.relativeDir = '',
  });

  final int token;
  final String name;
  final int size;
  final String relativeDir;
}

/// Result of staging a small batch of Android SAF documents into temporary local
/// files for parallel parsing.
class AndroidStagedFile {
  const AndroidStagedFile({
    required this.token,
    required this.name,
    required this.size,
    this.path,
    this.error,
  });

  final int token;
  final String name;
  final int size;
  final String? path;
  final String? error;
}

/// What [LibraryRepository.init] had to repair. The shelf mentions it once so
/// a recovered library is never a silent surprise.
class RecoveryReport {
  const RecoveryReport({
    this.usedBackupIndex = false,
    this.recoveredBooks = 0,
  });

  /// The main index could not be read and the backup copy was used instead.
  final bool usedBackupIndex;

  /// Book folders that were on disk but missing from the index.
  final int recoveredBooks;

  bool get hasRecovery => usedBackupIndex || recoveredBooks > 0;
}

/// The local book library. Books are copied & compressed into the app's own
/// data folder (`content.txt.gz`) so they remain available offline even if the
/// original file is moved or deleted, while keeping disk footprint small.
class LibraryRepository extends ChangeNotifier {
  LibraryRepository({
    required Directory root,
    this.parseInIsolate = true,
  })  : _root = root,
        _booksDir = Directory(p.join(root.path, 'books'));

  static const int _checkpointInterval = 500;
  static const int _androidStageBatchSize = 24;
  static const int _androidListPageSize = 1000;
  static const Duration _progressInterval = Duration(milliseconds: 65);

  final Directory _root;
  final Directory _booksDir;
  final bool parseInIsolate;

  final List<Book> _books = [];
  final Map<String, int> _bookIndexById = {};
  final Set<String> _dirtyBooks = {};
  Timer? _saveTimer;
  Future<void> _writeChain = Future<void>.value();
  Future<void>? _metricsInFlight;
  bool _metricsPending = false;
  bool _loaded = false;
  bool _disposed = false;
  int _revision = 0;
  int _persistedRevision = -1;
  int _idSeq = 0;
  RecoveryReport _recovery = const RecoveryReport();
  int _storageBytes = 0;
  int _legacyUncompressedCount = 0;

  List<Book> get books => List<Book>.unmodifiable(_books);

  /// Monotonically incremented whenever [_books] or any book's metadata changes.
  /// UI layers can key memoized sorting/filtering caches on this integer.
  int get revision => _revision;

  Directory get booksDirectory => _booksDir;

  RecoveryReport get recovery => _recovery;

  int get storageBytes => _storageBytes;

  int get legacyUncompressedCount => _legacyUncompressedCount;

  Future<void> init() async {
    final rootPath = _root.path;
    final scan = parseInIsolate
        ? await _initScanIsolate(rootPath)
        : _initScanSync(rootPath);

    _books
      ..clear()
      ..addAll(scan.books);
    _rebuildIndexMap();
    _dirtyBooks
      ..clear()
      ..addAll(scan.dirtyIds);
    _recovery = RecoveryReport(
      usedBackupIndex: scan.usedBackupIndex,
      recoveredBooks: scan.recoveredBooks,
    );
    _storageBytes = scan.storageBytes;
    _legacyUncompressedCount = scan.legacyUncompressedCount;
    _revision = 1;
    _loaded = true;

    if (scan.needsIndexPersist || _dirtyBooks.isNotEmpty) {
      await _persistNow();
    } else {
      _persistedRevision = _revision;
    }
    _notifyIfAlive();
  }

  Book? bookById(String id) {
    final index = _bookIndexById[id];
    if (index == null || index < 0 || index >= _books.length) return null;
    return _books[index];
  }

  File _contentFile(String id) => File(p.join(_booksDir.path, id, 'content.txt'));

  File _compressedContentFile(String id) =>
      File(p.join(_booksDir.path, id, 'content.txt.gz'));

  File _chaptersFile(String id) => File(p.join(_booksDir.path, id, 'chapters.json'));

  File _bookmarksFile(String id) =>
      File(p.join(_booksDir.path, id, 'bookmarks.json'));

  Future<BookText> loadBookText(Book book) async {
    final gzFile = _compressedContentFile(book.id);
    final String content;
    if (await gzFile.exists()) {
      final compressed = await gzFile.readAsBytes();
      if (parseInIsolate && compressed.length > 131072) {
        content = await _decompressUtf8Isolate(compressed);
      } else {
        content = utf8.decode(gzip.decode(compressed));
      }
    } else {
      content = await _contentFile(book.id).readAsString(encoding: utf8);
    }
    final index = await _readChapterIndex(_chaptersFile(book.id));
    return BookText(content: content, chapters: index?.chapters ?? const []);
  }

  Future<List<BookBookmark>> loadBookmarks(String bookId) async {
    try {
      final file = _bookmarksFile(bookId);
      if (!await file.exists()) return const [];
      final raw = await file.readAsString(encoding: utf8);
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map) BookBookmark.fromJson(item.cast<String, dynamic>()),
      ]..sort((a, b) => a.charOffset.compareTo(b.charOffset));
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveBookmarks(String bookId, List<BookBookmark> bookmarks) async {
    try {
      final file = _bookmarksFile(bookId);
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode([for (final item in bookmarks) item.toJson()]),
        encoding: utf8,
        flush: true,
      );
      unawaited(_refreshStorageMetrics(notify: true));
    } catch (_) {
      // Non-fatal if bookmark write fails.
    }
  }

  /// Imports supported book files (TXT / EPUB / MOBI / AZW3 / Word / PDF).
  ///
  /// Uses pre-filtering in a background isolate plus a bounded pool of
  /// persistent worker isolates that parse, gzip-compress, and write each book's
  /// files directly on disk so 5,000+ books import without UI freezes or O(N²)
  /// index serialization.
  Future<ImportSummary> importPaths(
    List<String> paths, {
    void Function(int completed, int total, String fileName)? onProgress,
    ImportCancelToken? cancelToken,
  }) async {
    if (paths.isEmpty) {
      return const ImportSummary(added: [], skipped: [], failures: []);
    }

    final totalInput = paths.length;
    onProgress?.call(0, totalInput, '');

    final knownKeys = _buildDedupSet();
    final prescan = (parseInIsolate && paths.length >= 32)
        ? await _prescanPathsIsolate(paths, knownKeys)
        : _prescanPathsSync(paths, knownKeys);

    final skipped = List<String>.from(prescan.skipped);
    final failures = List<ImportFailure>.from(prescan.failures);
    final candidates = prescan.candidates;

    if (candidates.isEmpty || (cancelToken?.isCancelled ?? false)) {
      onProgress?.call(totalInput, totalInput, '');
      return ImportSummary(
        added: const [],
        skipped: skipped,
        failures: failures,
        cancelled: cancelToken?.isCancelled ?? false,
      );
    }

    final now = DateTime.now();
    final nowIso = now.toIso8601String();
    final flushPerBook = candidates.length <= 8;
    final jobs = <_ImportJob>[
      for (final c in candidates)
        _buildJob(
          sourcePath: c.path,
          fileName: c.fileName,
          sourceBytes: c.size,
          nowIso: nowIso,
          flushFiles: flushPerBook,
          deleteSourceAfterImport: false,
        ),
    ];

    final added = <Book>[];
    final processedPrefix = skipped.length + failures.length;
    final clock = Stopwatch()..start();
    var lastProgressMs = -1000;
    var processedJobs = 0;

    void emitProgress(String currentName, {bool force = false}) {
      if (onProgress == null) return;
      final elapsed = clock.elapsedMilliseconds;
      if (!force && elapsed - lastProgressMs < _progressInterval.inMilliseconds) {
        return;
      }
      lastProgressMs = elapsed;
      onProgress(
        min(totalInput, processedPrefix + processedJobs),
        totalInput,
        currentName,
      );
    }

    emitProgress(jobs.first.fileName, force: true);

    await _executeJobs(
      jobs: jobs,
      cancelToken: cancelToken,
      onJobDone: (job, result) {
        processedJobs++;
        if (result.book != null) {
          _appendBookInMemory(result.book!);
          added.add(result.book!);
          if (added.length % _checkpointInterval == 0) {
            unawaited(_persistNow());
          }
        } else if (result.error != null) {
          failures.add(ImportFailure(job.fileName, result.error!));
        }
        emitProgress(job.fileName);
      },
    );

    final cancelled = cancelToken?.isCancelled ?? false;
    onProgress?.call(
      cancelled ? min(totalInput, processedPrefix + processedJobs) : totalInput,
      totalInput,
      '',
    );

    if (added.isNotEmpty) {
      await _persistNow();
      if (!_disposed) {
        await _refreshStorageMetrics(notify: false);
        _notifyIfAlive();
      }
    }

    return ImportSummary(
      added: added,
      skipped: skipped,
      failures: failures,
      cancelled: cancelled,
    );
  }

  /// Imports books from a staged Android SAF session in bounded batches so
  /// 5,000+ books never block the Android UI thread, overflow Binder limits, or
  /// duplicate the full dataset in `cacheDir` at once.
  Future<ImportSummary> importAndroidSession({
    required int totalCount,
    required Future<List<AndroidImportEntry>> Function(int offset, int limit)
        listEntries,
    required Future<List<AndroidStagedFile>> Function(List<int> tokens)
        stageBatch,
    void Function(int completed, int total, String fileName)? onProgress,
    ImportCancelToken? cancelToken,
  }) async {
    if (totalCount <= 0) {
      return const ImportSummary(added: [], skipped: [], failures: []);
    }

    onProgress?.call(0, totalCount, '');

    final knownKeys = _buildDedupSet();
    final pendingEntries = <AndroidImportEntry>[];
    final skipped = <String>[];
    final failures = <ImportFailure>[];

    // Page metadata cleanly without touching file bytes yet so existing books
    // are skipped immediately.
    var offset = 0;
    while (offset < totalCount && !(cancelToken?.isCancelled ?? false)) {
      final page = await listEntries(offset, _androidListPageSize);
      if (page.isEmpty) break;
      offset += page.length;

      for (final entry in page) {
        _classifyAndroidEntry(
          entry,
          knownKeys: knownKeys,
          pendingEntries: pendingEntries,
          skipped: skipped,
          failures: failures,
        );
      }
    }

    return _importPendingAndroidEntries(
      totalCount: totalCount,
      knownKeys: knownKeys,
      pendingEntries: pendingEntries,
      skipped: skipped,
      failures: failures,
      stageBatch: stageBatch,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  /// Imports a pre-confirmed list of Android SAF entries without re-paging
  /// metadata from native code.
  Future<ImportSummary> importAndroidEntries({
    required List<AndroidImportEntry> entries,
    required Future<List<AndroidStagedFile>> Function(List<int> tokens)
        stageBatch,
    void Function(int completed, int total, String fileName)? onProgress,
    ImportCancelToken? cancelToken,
  }) async {
    final totalCount = entries.length;
    if (totalCount <= 0) {
      return const ImportSummary(added: [], skipped: [], failures: []);
    }

    onProgress?.call(0, totalCount, '');

    final knownKeys = _buildDedupSet();
    final pendingEntries = <AndroidImportEntry>[];
    final skipped = <String>[];
    final failures = <ImportFailure>[];

    for (final entry in entries) {
      if (cancelToken?.isCancelled ?? false) break;
      _classifyAndroidEntry(
        entry,
        knownKeys: knownKeys,
        pendingEntries: pendingEntries,
        skipped: skipped,
        failures: failures,
      );
    }

    return _importPendingAndroidEntries(
      totalCount: totalCount,
      knownKeys: knownKeys,
      pendingEntries: pendingEntries,
      skipped: skipped,
      failures: failures,
      stageBatch: stageBatch,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  void _classifyAndroidEntry(
    AndroidImportEntry entry, {
    required HashSet<String> knownKeys,
    required List<AndroidImportEntry> pendingEntries,
    required List<String> skipped,
    required List<ImportFailure> failures,
  }) {
    final name = entry.name;
    if (!Fmt.isSupportedBookFile(name)) {
      failures.add(ImportFailure(name, '暂不支持此文件格式'));
      return;
    }
    if (entry.size > 0) {
      final key = _dedupKey(name, entry.size);
      if (!knownKeys.add(key)) {
        skipped.add(name);
        return;
      }
    }
    pendingEntries.add(entry);
  }

  Future<ImportSummary> _importPendingAndroidEntries({
    required int totalCount,
    required HashSet<String> knownKeys,
    required List<AndroidImportEntry> pendingEntries,
    required List<String> skipped,
    required List<ImportFailure> failures,
    required Future<List<AndroidStagedFile>> Function(List<int> tokens)
        stageBatch,
    void Function(int completed, int total, String fileName)? onProgress,
    ImportCancelToken? cancelToken,
  }) async {

    if (pendingEntries.isEmpty || (cancelToken?.isCancelled ?? false)) {
      onProgress?.call(totalCount, totalCount, '');
      return ImportSummary(
        added: const [],
        skipped: skipped,
        failures: failures,
        cancelled: cancelToken?.isCancelled ?? false,
      );
    }

    final added = <Book>[];
    final nowIso = DateTime.now().toIso8601String();
    final flushPerBook = pendingEntries.length <= 8;
    final clock = Stopwatch()..start();
    var lastProgressMs = -1000;
    var handled = skipped.length + failures.length;

    void emitProgress(String name, {bool force = false}) {
      if (onProgress == null) return;
      final elapsed = clock.elapsedMilliseconds;
      if (!force && elapsed - lastProgressMs < _progressInterval.inMilliseconds) {
        return;
      }
      lastProgressMs = elapsed;
      onProgress(min(totalCount, handled), totalCount, name);
    }

    emitProgress(pendingEntries.first.name, force: true);

    for (var i = 0;
        i < pendingEntries.length && !(cancelToken?.isCancelled ?? false);
        i += _androidStageBatchSize) {
      final end = min(i + _androidStageBatchSize, pendingEntries.length);
      final slice = pendingEntries.sublist(i, end);
      final staged = await stageBatch([for (final e in slice) e.token]);

      final jobs = <_ImportJob>[];
      for (final item in staged) {
        if (cancelToken?.isCancelled ?? false) {
          _tryDeleteFile(item.path);
          continue;
        }
        if (item.error != null || item.path == null || item.path!.isEmpty) {
          handled++;
          failures.add(ImportFailure(item.name, item.error ?? '无法读取所选文件'));
          _tryDeleteFile(item.path);
          continue;
        }
        final file = File(item.path!);
        int size = item.size;
        if (size <= 0) {
          try {
            size = file.lengthSync();
          } catch (_) {
            size = 0;
          }
        }
        if (item.size <= 0 && size > 0) {
          final key = _dedupKey(item.name, size);
          if (!knownKeys.add(key)) {
            handled++;
            skipped.add(item.name);
            _tryDeleteFile(item.path);
            continue;
          }
        }
        jobs.add(
          _buildJob(
            sourcePath: item.path!,
            fileName: item.name,
            sourceBytes: size,
            nowIso: nowIso,
            flushFiles: flushPerBook,
            deleteSourceAfterImport: true,
          ),
        );
      }

      if (jobs.isNotEmpty) {
        await _executeJobs(
          jobs: jobs,
          cancelToken: cancelToken,
          onJobDone: (job, result) {
            handled++;
            if (result.book != null) {
              _appendBookInMemory(result.book!);
              added.add(result.book!);
              if (added.length % _checkpointInterval == 0) {
                unawaited(_persistNow());
              }
            } else if (result.error != null) {
              failures.add(ImportFailure(job.fileName, result.error!));
            }
            emitProgress(job.fileName);
          },
        );
      } else {
        emitProgress(slice.last.name);
      }
    }

    final cancelled = cancelToken?.isCancelled ?? false;
    onProgress?.call(
      cancelled ? min(totalCount, handled) : totalCount,
      totalCount,
      '',
    );

    if (added.isNotEmpty) {
      await _persistNow();
      if (!_disposed) {
        await _refreshStorageMetrics(notify: false);
        _notifyIfAlive();
      }
    }

    return ImportSummary(
      added: added,
      skipped: skipped,
      failures: failures,
      cancelled: cancelled,
    );
  }

  Future<void> _executeJobs({
    required List<_ImportJob> jobs,
    required ImportCancelToken? cancelToken,
    required void Function(_ImportJob job, _ImportJobResult result) onJobDone,
  }) async {
    if (jobs.isEmpty) return;

    if (!parseInIsolate) {
      for (var i = 0; i < jobs.length; i++) {
        if (_disposed || (cancelToken?.isCancelled ?? false)) break;
        final job = jobs[i];
        final result = _runSingleJobSync(job);
        onJobDone(job, result);
        if (i % 16 == 15) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      return;
    }

    if (jobs.length == 1) {
      if (_disposed || (cancelToken?.isCancelled ?? false)) return;
      final job = jobs.single;
      final map = await _runSingleJobIsolate(job.toMap());
      onJobDone(job, _ImportJobResult.fromMap(map));
      return;
    }

    final cpus = max(1, Platform.numberOfProcessors);
    final maxWorkers = Platform.isAndroid
        ? min(3, max(2, cpus ~/ 2))
        : min(4, max(2, cpus - 1));
    final workerCount = min(jobs.length, maxWorkers);

    var nextIndex = 0;
    var activeWorkers = 0;
    final doneCompleter = Completer<void>();

    Future<void> spawnWorker() async {
      final receive = ReceivePort();
      late final Isolate isolate;
      SendPort? workerPort;
      StreamSubscription<dynamic>? sub;
      var closed = false;
      _ImportJob? inFlight;

      void finishWorker() {
        if (closed) return;
        closed = true;
        sub?.cancel();
        receive.close();
        try {
          workerPort?.send(null);
        } catch (_) {
          // Ignore already closed isolate port.
        }
        activeWorkers--;
        if (activeWorkers == 0 && !doneCompleter.isCompleted) {
          doneCompleter.complete();
        }
      }

      void dispatchNext() {
        if (closed) return;
        if (_disposed ||
            (cancelToken?.isCancelled ?? false) ||
            nextIndex >= jobs.length) {
          finishWorker();
          return;
        }
        final job = jobs[nextIndex++];
        inFlight = job;
        workerPort!.send(job.toMap());
      }

      activeWorkers++;
      try {
        isolate = await Isolate.spawn(
          _importWorkerMain,
          receive.sendPort,
          errorsAreFatal: true,
          onError: receive.sendPort,
          onExit: receive.sendPort,
        );
      } catch (error) {
        // Fallback if isolate spawn fails on constrained platforms.
        closed = true;
        receive.close();
        activeWorkers--;
        while (nextIndex < jobs.length &&
            !_disposed &&
            !(cancelToken?.isCancelled ?? false)) {
          final job = jobs[nextIndex++];
          onJobDone(job, _runSingleJobSync(job));
        }
        if (activeWorkers == 0 && !doneCompleter.isCompleted) {
          doneCompleter.complete();
        }
        return;
      }

      sub = receive.listen(
        (message) {
          if (message is SendPort) {
            workerPort = message;
            dispatchNext();
            return;
          }
          if (message is Map) {
            final finishedJob = inFlight;
            inFlight = null;
            if (finishedJob != null) {
              onJobDone(
                finishedJob,
                _ImportJobResult.fromMap(message.cast<String, dynamic>()),
              );
            }
            dispatchNext();
            return;
          }
          // `onExit` emits `null`, and `onError` emits `[error, stackTrace]`.
          if (inFlight != null) {
            final job = inFlight!;
            inFlight = null;
            onJobDone(job, const _ImportJobResult(error: '导入工作线程意外中止'));
          }
          finishWorker();
        },
        onDone: () {
          if (inFlight != null) {
            final job = inFlight!;
            inFlight = null;
            onJobDone(job, const _ImportJobResult(error: '导入工作线程意外中止'));
          }
          finishWorker();
        },
      );

      // Ensure isolate tears down when finished.
      unawaited(doneCompleter.future.whenComplete(() {
        sub?.cancel();
        isolate.kill(priority: Isolate.beforeNextEvent);
      }));
    }

    await Future.wait([
      for (var i = 0; i < workerCount; i++) spawnWorker(),
    ]);
    if (activeWorkers == 0 && !doneCompleter.isCompleted) {
      doneCompleter.complete();
    }
    await doneCompleter.future;
  }

  /// Compresses any legacy uncompressed `content.txt` books to `content.txt.gz`.
  Future<({int converted, int savedBytes})> compressLegacyBooks() async {
    final ids = [for (final book in _books) book.id];
    final booksDirPath = _booksDir.path;
    final res = parseInIsolate
        ? await _compressLegacyIsolate(booksDirPath, ids)
        : _compressLegacySync(booksDirPath, ids);
    await _refreshStorageMetrics(notify: true);
    return res;
  }

  /// Re-cleans, reflows paragraphs, and re-runs robust chapter detection on
  /// an already-imported book in place, remapping its reading progress.
  Future<Book?> reformatBook(
    Book book, {
    ParagraphReflowMode mode = ParagraphReflowMode.smart,
  }) async {
    final idx = _bookIndexById[book.id];
    if (idx == null || idx < 0 || idx >= _books.length) return null;
    final current = _books[idx];
    final bookDirPath = p.join(_booksDir.path, current.id);
    final res = parseInIsolate
        ? await _reformatBookIsolate(
            bookDirPath: bookDirPath,
            fileName: current.fileName.isEmpty
                ? '${current.title}.txt'
                : current.fileName,
            title: current.title,
            author: current.author,
            encoding: current.encoding,
            sourceBytes: current.fileSize,
            mode: mode,
          )
        : _reformatBookSync(
            bookDirPath: bookDirPath,
            fileName: current.fileName.isEmpty
                ? '${current.title}.txt'
                : current.fileName,
            title: current.title,
            author: current.author,
            encoding: current.encoding,
            sourceBytes: current.fileSize,
            mode: mode,
          );
    if (res == null || _disposed) return null;

    final newChapters = res.chapters;
    final newLen = res.totalChars;
    ReadingProgress updatedProgress = current.progress;
    var updatedChapterTitle = newChapters.first.title;
    if (current.progress.isStarted && newLen > 0) {
      final frac = current.progress.percent.clamp(0.0, 1.0);
      final targetOffset = (frac * newLen).floor().clamp(0, max(0, newLen - 1)).toInt();
      var targetChapterIdx = 0;
      for (var i = 0; i < newChapters.length; i++) {
        if (newChapters[i].start <= targetOffset) {
          targetChapterIdx = i;
        } else {
          break;
        }
      }
      updatedChapterTitle = newChapters[targetChapterIdx].title;
      updatedProgress = current.progress.copyWith(
        chapterIndex: targetChapterIdx,
        charOffset: targetOffset,
      );
    }

    final liveIdx = _bookIndexById[current.id];
    if (liveIdx == null) return null;
    final updatedBook = _books[liveIdx].copyWith(
      author: _books[liveIdx].author.isNotEmpty
          ? _books[liveIdx].author
          : res.author,
      charCount: newLen,
      chapterCount: newChapters.length,
      lastChapterTitle: updatedChapterTitle,
      progress: updatedProgress,
    );
    _books[liveIdx] = updatedBook;
    _dirtyBooks.add(updatedBook.id);
    _revision++;
    _notifyIfAlive();
    await _persistNow();
    if (!_disposed) {
      await _refreshStorageMetrics(notify: true);
    }
    return updatedBook;
  }

  Future<void> markOpened(Book book) async {
    final index = _bookIndexById[book.id];
    if (index == null || index < 0 || index >= _books.length) return;
    _books[index] = _books[index].copyWith(lastOpenedAt: DateTime.now());
    _dirtyBooks.add(book.id);
    _revision++;
    notifyListeners();
    _schedulePersist();
  }

  void saveProgress(
    String bookId, {
    required int chapterIndex,
    required int charOffset,
    required double percent,
    required String chapterTitle,
  }) {
    final index = _bookIndexById[bookId];
    if (index == null || index < 0 || index >= _books.length) return;
    final book = _books[index];
    final progress = ReadingProgress(
      chapterIndex: chapterIndex,
      charOffset: charOffset,
      percent: percent.clamp(0.0, 1.0),
      updatedAt: DateTime.now(),
    );
    _books[index] = book.copyWith(
      progress: progress,
      lastChapterTitle: chapterTitle,
      lastOpenedAt: DateTime.now(),
    );
    _dirtyBooks.add(bookId);
    _revision++;
    notifyListeners();
    _schedulePersist();
  }

  Future<void> resetProgress(String bookId) async =>
      resetBooksProgress([bookId]);

  Future<void> resetBooksProgress(Iterable<String> bookIds) async {
    final idSet = bookIds.toSet();
    if (idSet.isEmpty) return;
    var changed = false;
    for (final id in idSet) {
      final index = _bookIndexById[id];
      if (index == null || index < 0 || index >= _books.length) continue;
      final book = _books[index];
      _books[index] = book.copyWith(
        progress: const ReadingProgress(),
        lastChapterTitle: book.lastChapterTitle,
      );
      _dirtyBooks.add(id);
      changed = true;
    }
    if (!changed) return;
    _revision++;
    _notifyIfAlive();
    await _persistNow();
  }

  Future<void> deleteBook(Book book) async => deleteBooks([book]);

  Future<void> deleteBooks(Iterable<Book> booksToDelete) async {
    final ids = <String>{for (final b in booksToDelete) b.id};
    if (ids.isEmpty) return;
    final beforeLen = _books.length;
    _books.removeWhere((item) => ids.contains(item.id));
    if (_books.length == beforeLen) return;
    _rebuildIndexMap();
    _dirtyBooks.removeAll(ids);
    _revision++;
    _notifyIfAlive();
    await _persistNow();

    final booksDirPath = _booksDir.path;
    final idList = ids.toList(growable: false);
    if (parseInIsolate && idList.length >= 8) {
      await _deleteBookDirsIsolate(booksDirPath, idList);
    } else {
      for (final id in idList) {
        await _deleteDirectory(Directory(p.join(booksDirPath, id)));
      }
    }
    if (!_disposed) {
      await _refreshStorageMetrics(notify: true);
    }
  }

  Future<void> _refreshStorageMetrics({required bool notify}) async {
    if (_disposed) return;
    if (_metricsInFlight != null) {
      _metricsPending = true;
      await _metricsInFlight;
      return;
    }

    final completer = Completer<void>();
    _metricsInFlight = completer.future;
    try {
      do {
        if (_disposed) break;
        _metricsPending = false;
        final rootPath = _root.path;
        final metrics = parseInIsolate
            ? await _computeStorageMetricsIsolate(rootPath)
            : _computeStorageMetricsSync(rootPath);
        if (_disposed) break;
        _storageBytes = metrics.totalBytes;
        _legacyUncompressedCount = metrics.legacyUncompressedCount;
        if (notify) _notifyIfAlive();
      } while (_metricsPending && !_disposed);
    } catch (_) {
      // Keep prior storage metrics on transient I/O errors.
    } finally {
      _metricsInFlight = null;
      completer.complete();
    }
  }

  Future<void> _deleteDirectory(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // Best effort cleanup.
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  void _rebuildIndexMap() {
    _bookIndexById.clear();
    for (var i = 0; i < _books.length; i++) {
      _bookIndexById[_books[i].id] = i;
    }
  }

  void _appendBookInMemory(Book book) {
    _bookIndexById[book.id] = _books.length;
    _books.add(book);
    _revision++;
  }

  /// Returns an O(1) lookup set of `fileName\0fileSize` keys for books already
  /// present in the library.
  Set<String> buildDedupKeySet() => _buildDedupSet();

  /// Computes the deduplication key used for `(fileName, fileSize)` checks.
  static String dedupKeyFor(String fileName, int fileSize) =>
      _dedupKey(fileName, fileSize);

  HashSet<String> _buildDedupSet() {
    final set = HashSet<String>();
    for (final book in _books) {
      set.add(_dedupKey(book.fileName, book.fileSize));
    }
    return set;
  }

  _ImportJob _buildJob({
    required String sourcePath,
    required String fileName,
    required int sourceBytes,
    required String nowIso,
    required bool flushFiles,
    required bool deleteSourceAfterImport,
  }) {
    final id = _newId();
    return _ImportJob(
      id: id,
      sourcePath: sourcePath,
      bookDirPath: p.join(_booksDir.path, id),
      fileName: fileName,
      sourceBytes: sourceBytes,
      nowIso: nowIso,
      flushFiles: flushFiles,
      deleteSourceAfterImport: deleteSourceAfterImport,
    );
  }

  // ---------------------------------------------------------------------------
  // Persistence
  // ---------------------------------------------------------------------------

  void _schedulePersist() {
    if (!_loaded || _disposed) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), _persistNow);
  }

  Future<void> _persistNow() async {
    _saveTimer?.cancel();
    _saveTimer = null;

    final indexChanged = _persistedRevision != _revision;
    if (!indexChanged && _dirtyBooks.isEmpty) {
      await _writeChain;
      return;
    }

    final snapshotBooks = indexChanged
        ? List<Book>.unmodifiable(_books)
        : const <Book>[];
    final dirtySidecars = <Book>[
      for (final id in _dirtyBooks)
        if (bookById(id) != null) bookById(id)!,
    ];
    _dirtyBooks.clear();
    final targetRevision = _revision;
    final rootPath = _root.path;
    final useIsolate = parseInIsolate &&
        (snapshotBooks.length > 64 || dirtySidecars.length > 16);

    _writeChain = _writeChain.then((_) async {
      try {
        if (useIsolate) {
          await _persistSnapshotIsolate(
            rootPath: rootPath,
            writeIndex: indexChanged,
            books: snapshotBooks,
            dirtySidecars: dirtySidecars,
          );
        } else {
          _persistSnapshotSync(
            rootPath: rootPath,
            writeIndex: indexChanged,
            books: snapshotBooks,
            dirtySidecars: dirtySidecars,
          );
        }
        if (indexChanged && _persistedRevision < targetRevision) {
          _persistedRevision = targetRevision;
        }
      } catch (_) {
        // Keep the in-memory library usable.
      }
    });
    await _writeChain;
  }

  Future<void> flush() => _persistNow();

  /// Returns null when the chapter index is missing, broken or empty.
  Future<ChapterIndex?> _readChapterIndex(File file) async {
    try {
      final raw = await file.readAsString(encoding: utf8);
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final index = ChapterIndex.fromJson(decoded.cast<String, dynamic>());
      return index.chapters.isEmpty ? null : index;
    } catch (_) {
      return null;
    }
  }

  String _newId() {
    final seq = (_idSeq++ & 0xFFFF).toRadixString(36);
    final random = _fastRng.nextInt(0xFFFFFF).toRadixString(16);
    final stamp = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    return '$stamp$seq$random';
  }

  static final Random _fastRng = Random();

  void _notifyIfAlive() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    super.dispose();
  }
}

Future<_InitScanResult> _initScanIsolate(String rootPath) =>
    Isolate.run(() => _initScanSync(rootPath));

Future<String> _decompressUtf8Isolate(List<int> compressed) =>
    Isolate.run(() => utf8.decode(gzip.decode(compressed)));

Future<_PrescanResult> _prescanPathsIsolate(
  List<String> paths,
  Set<String> knownKeys,
) =>
    Isolate.run(() => _prescanPathsSync(paths, knownKeys));

Future<Map<String, dynamic>> _runSingleJobIsolate(Map<String, dynamic> job) =>
    Isolate.run(() => _runSingleJobMap(job));

Future<({int converted, int savedBytes})> _compressLegacyIsolate(
  String booksDirPath,
  List<String> ids,
) =>
    Isolate.run(() => _compressLegacySync(booksDirPath, ids));

Future<
    ({
      int totalChars,
      String author,
      List<Chapter> chapters,
    })?> _reformatBookIsolate({
  required String bookDirPath,
  required String fileName,
  required String title,
  required String author,
  required String encoding,
  required int sourceBytes,
  required ParagraphReflowMode mode,
}) =>
    Isolate.run(
      () => _reformatBookSync(
        bookDirPath: bookDirPath,
        fileName: fileName,
        title: title,
        author: author,
        encoding: encoding,
        sourceBytes: sourceBytes,
        mode: mode,
      ),
    );

Future<void> _deleteBookDirsIsolate(String booksDirPath, List<String> ids) =>
    Isolate.run(() => _deleteBookDirsSync(booksDirPath, ids));

Future<({int totalBytes, int legacyUncompressedCount})>
    _computeStorageMetricsIsolate(String rootPath) =>
        Isolate.run(() => _computeStorageMetricsSync(rootPath));

Future<void> _persistSnapshotIsolate({
  required String rootPath,
  required bool writeIndex,
  required List<Book> books,
  required List<Book> dirtySidecars,
}) =>
    Isolate.run(
      () => _persistSnapshotSync(
        rootPath: rootPath,
        writeIndex: writeIndex,
        books: books,
        dirtySidecars: dirtySidecars,
      ),
    );

String _dedupKey(String fileName, int fileSize) => '$fileName\u0000$fileSize';

void _tryDeleteFile(String? path) {
  if (path == null || path.isEmpty) return;
  try {
    final f = File(path);
    if (f.existsSync()) f.deleteSync();
  } catch (_) {
    // Best effort temp cleanup.
  }
}

class _PrescanCandidate {
  const _PrescanCandidate({
    required this.path,
    required this.fileName,
    required this.size,
  });

  final String path;
  final String fileName;
  final int size;
}

class _PrescanResult {
  const _PrescanResult({
    required this.candidates,
    required this.skipped,
    required this.failures,
  });

  final List<_PrescanCandidate> candidates;
  final List<String> skipped;
  final List<ImportFailure> failures;
}

_PrescanResult _prescanPathsSync(
  List<String> paths,
  Set<String> knownKeys,
) {
  final candidates = <_PrescanCandidate>[];
  final skipped = <String>[];
  final failures = <ImportFailure>[];
  final seen = HashSet<String>.from(knownKeys);
  final seenPaths = HashSet<String>();

  for (final path in paths) {
    final normalizedPath = p.normalize(path);
    final fileName = p.basename(normalizedPath);
    if (!seenPaths.add(normalizedPath)) {
      skipped.add(fileName);
      continue;
    }
    if (!Fmt.isSupportedBookFile(normalizedPath)) {
      failures.add(ImportFailure(fileName, '暂不支持此文件格式'));
      continue;
    }
    try {
      final stat = File(normalizedPath).statSync();
      if (stat.type != FileSystemEntityType.file) {
        failures.add(ImportFailure(fileName, '文件不存在'));
        continue;
      }
      final key = _dedupKey(fileName, stat.size);
      if (!seen.add(key)) {
        skipped.add(fileName);
        continue;
      }
      candidates.add(
        _PrescanCandidate(
          path: normalizedPath,
          fileName: fileName,
          size: stat.size,
        ),
      );
    } catch (_) {
      failures.add(ImportFailure(fileName, '文件不存在'));
    }
  }

  return _PrescanResult(
    candidates: candidates,
    skipped: skipped,
    failures: failures,
  );
}

class _InitScanResult {
  const _InitScanResult({
    required this.books,
    required this.dirtyIds,
    required this.usedBackupIndex,
    required this.recoveredBooks,
    required this.needsIndexPersist,
    required this.storageBytes,
    required this.legacyUncompressedCount,
  });

  final List<Book> books;
  final List<String> dirtyIds;
  final bool usedBackupIndex;
  final int recoveredBooks;
  final bool needsIndexPersist;
  final int storageBytes;
  final int legacyUncompressedCount;
}

_InitScanResult _initScanSync(String rootPath) {
  final root = Directory(rootPath);
  final booksDir = Directory(p.join(rootPath, 'books'));
  booksDir.createSync(recursive: true);

  final indexFile = File(p.join(rootPath, 'library.json'));
  final backupFile = File(p.join(rootPath, 'library.json.bak'));

  var books = <Book>[];
  var usedBackup = false;
  var indexExists = indexFile.existsSync();
  var prunedAny = false;

  List<Book> readIndexFile(File file) {
    final raw = file.readAsStringSync(encoding: utf8);
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['books'] is! List) {
      throw const FormatException('书库索引格式不正确');
    }
    final parsed = <Book>[];
    for (final item in decoded['books'] as List) {
      if (item is! Map) continue;
      final book = Book.fromJson(item.cast<String, dynamic>());
      if (book.id.isNotEmpty) parsed.add(book);
    }
    return parsed;
  }

  try {
    books = readIndexFile(indexFile);
  } catch (_) {
    try {
      books = readIndexFile(backupFile);
      usedBackup = true;
    } catch (_) {
      // Both copies unreadable; recover from folders below.
    }
  }

  // Scan the `books/` directory in one pass so we avoid 20,000+ individual
  // stat/exists syscalls at startup on 5,000-book libraries.
  final folderEntries = booksDir.listSync(followLinks: false);
  final folderIds = <String>[];
  final validBookIds = HashSet<String>();
  final hasSidecarIds = HashSet<String>();
  var legacyUncompressedCount = 0;
  var totalBytes = 0;

  try {
    if (indexFile.existsSync()) totalBytes += indexFile.lengthSync();
  } catch (_) {}
  try {
    if (backupFile.existsSync()) totalBytes += backupFile.lengthSync();
  } catch (_) {}

  for (final entity in folderEntries) {
    if (entity is! Directory) {
      if (entity is File) {
        try {
          totalBytes += entity.lengthSync();
        } catch (_) {}
      }
      continue;
    }
    final id = p.basename(entity.path);
    folderIds.add(id);

    var hasGz = false;
    var hasPlain = false;
    var hasChapters = false;
    var hasSidecar = false;
    try {
      for (final child in entity.listSync(recursive: true, followLinks: false)) {
        if (child is! File) continue;
        try {
          totalBytes += child.lengthSync();
        } catch (_) {}
        final name = p.basename(child.path);
        if (name == 'content.txt.gz') {
          hasGz = true;
        } else if (name == 'content.txt') {
          hasPlain = true;
        } else if (name == 'chapters.json') {
          hasChapters = true;
        } else if (name == 'book.json') {
          hasSidecar = true;
        }
      }
    } catch (_) {}

    if ((hasGz || hasPlain) && hasChapters) {
      validBookIds.add(id);
      if (hasPlain && !hasGz) {
        legacyUncompressedCount++;
      }
    }
    if (hasSidecar) {
      hasSidecarIds.add(id);
    }
  }

  final known = HashSet<String>();
  final kept = <Book>[];
  for (final book in books) {
    if (!validBookIds.contains(book.id)) {
      prunedAny = true;
      continue;
    }
    if (known.add(book.id)) {
      kept.add(book);
    }
  }

  folderIds.sort();
  var recovered = 0;
  final dirtyIds = <String>[];

  for (final id in folderIds) {
    if (known.contains(id) || !validBookIds.contains(id)) continue;
    final book = _recoverBookSync(booksDir.path, id, ++recovered);
    if (book == null) {
      recovered--;
      continue;
    }
    kept.add(book);
    known.add(id);
    dirtyIds.add(id);
  }

  for (final book in kept) {
    if (!hasSidecarIds.contains(book.id) && !dirtyIds.contains(book.id)) {
      dirtyIds.add(book.id);
    }
  }

  // Ensure parent dir exists for downstream writes.
  if (!root.existsSync()) {
    root.createSync(recursive: true);
  }

  final needsPersist =
      !indexExists || usedBackup || recovered > 0 || prunedAny;

  return _InitScanResult(
    books: kept,
    dirtyIds: dirtyIds,
    usedBackupIndex: usedBackup,
    recoveredBooks: recovered,
    needsIndexPersist: needsPersist,
    storageBytes: totalBytes,
    legacyUncompressedCount: legacyUncompressedCount,
  );
}

Book? _recoverBookSync(String booksDirPath, String id, int sequence) {
  Book? book;
  final sidecar = File(p.join(booksDirPath, id, 'book.json'));
  try {
    if (sidecar.existsSync()) {
      final raw = sidecar.readAsStringSync(encoding: utf8);
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final candidate = Book.fromJson(decoded.cast<String, dynamic>());
        if (candidate.chapterCount > 0) book = candidate;
      }
    }
  } catch (_) {}

  if (book == null) {
    final chaptersFile = File(p.join(booksDirPath, id, 'chapters.json'));
    try {
      final raw = chaptersFile.readAsStringSync(encoding: utf8);
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final index = ChapterIndex.fromJson(decoded.cast<String, dynamic>());
      if (index.chapters.isEmpty) return null;

      final gz = File(p.join(booksDirPath, id, 'content.txt.gz'));
      final legacy = File(p.join(booksDirPath, id, 'content.txt'));
      final target = gz.existsSync() ? gz : legacy;
      final size = target.lengthSync();
      final stamp = target.lastModifiedSync();
      book = Book(
        id: id,
        title: sequence == 1 ? '找回的书籍' : '找回的书籍 $sequence',
        author: '',
        fileName: '',
        encoding: '未知',
        charCount: index.totalChars,
        chapterCount: index.chapters.length,
        fileSize: size,
        importedAt: stamp,
        lastOpenedAt: stamp,
        lastChapterTitle: index.chapters.first.title,
        progress: const ReadingProgress(),
      );
    } catch (_) {
      return null;
    }
  }

  return book.id == id ? book : book.copyWith(id: id);
}

({int totalBytes, int legacyUncompressedCount}) _computeStorageMetricsSync(
  String rootPath,
) {
  var total = 0;
  var legacyCount = 0;
  final indexFile = File(p.join(rootPath, 'library.json'));
  final backupFile = File(p.join(rootPath, 'library.json.bak'));
  final booksDir = Directory(p.join(rootPath, 'books'));

  try {
    if (indexFile.existsSync()) total += indexFile.lengthSync();
  } catch (_) {}
  try {
    if (backupFile.existsSync()) total += backupFile.lengthSync();
  } catch (_) {}

  if (!booksDir.existsSync()) {
    return (totalBytes: 0, legacyUncompressedCount: 0);
  }

  for (final entity in booksDir.listSync(followLinks: false)) {
    if (entity is File) {
      try {
        total += entity.lengthSync();
      } catch (_) {}
      continue;
    }
    if (entity is! Directory) continue;
    var hasGz = false;
    var hasPlain = false;
    try {
      for (final child in entity.listSync(recursive: true, followLinks: false)) {
        if (child is! File) continue;
        try {
          total += child.lengthSync();
        } catch (_) {}
        final name = p.basename(child.path);
        if (name == 'content.txt.gz') {
          hasGz = true;
        } else if (name == 'content.txt') {
          hasPlain = true;
        }
      }
    } catch (_) {}
    if (hasPlain && !hasGz) legacyCount++;
  }

  return (totalBytes: total, legacyUncompressedCount: legacyCount);
}

({int converted, int savedBytes}) _compressLegacySync(
  String booksDirPath,
  List<String> ids,
) {
  var converted = 0;
  var savedBytes = 0;
  for (final id in ids) {
    final legacy = File(p.join(booksDirPath, id, 'content.txt'));
    final gz = File(p.join(booksDirPath, id, 'content.txt.gz'));
    if (!legacy.existsSync() || gz.existsSync()) continue;
    try {
      final rawBytes = legacy.readAsBytesSync();
      final compressed = gzip.encode(rawBytes);
      final temp = File('${gz.path}.tmp');
      temp.writeAsBytesSync(compressed, flush: true);
      temp.renameSync(gz.path);
      legacy.deleteSync();
      converted++;
      savedBytes += max(0, rawBytes.length - compressed.length);
    } catch (_) {
      // Leave the uncompressed copy untouched if conversion failed.
    }
  }
  return (converted: converted, savedBytes: savedBytes);
}

({int totalChars, String author, List<Chapter> chapters})? _reformatBookSync({
  required String bookDirPath,
  required String fileName,
  required String title,
  required String author,
  required String encoding,
  required int sourceBytes,
  required ParagraphReflowMode mode,
}) {
  final gz = File(p.join(bookDirPath, 'content.txt.gz'));
  final plain = File(p.join(bookDirPath, 'content.txt'));
  final chaptersFile = File(p.join(bookDirPath, 'chapters.json'));
  if (!gz.existsSync() && !plain.existsSync()) return null;

  try {
    final content = gz.existsSync()
        ? utf8.decode(gzip.decode(gz.readAsBytesSync()))
        : plain.readAsStringSync(encoding: utf8);
    if (content.isEmpty) return null;

    ChapterIndex? index;
    if (chaptersFile.existsSync()) {
      final decoded = jsonDecode(chaptersFile.readAsStringSync(encoding: utf8));
      if (decoded is Map) {
        index = ChapterIndex.fromJson(decoded.cast<String, dynamic>());
      }
    }

    final reconstructed = StringBuffer();
    final chapters = index?.chapters ?? const <Chapter>[];
    if (chapters.isEmpty) {
      reconstructed.write(content);
    } else {
      final pseudoTitle = RegExp(r'^(?:全文|开篇|正文前页|第 \d+ 节)$');
      for (final ch in chapters) {
        final s = ch.start.clamp(0, content.length).toInt();
        final e = ch.end.clamp(0, content.length).toInt();
        if (e <= s) continue;
        final heading = ch.title.trim();
        final isContinuation = RegExp(r'（续 \d+）$').hasMatch(heading);
        if (heading.isNotEmpty &&
            !pseudoTitle.hasMatch(heading) &&
            !isContinuation) {
          reconstructed.writeln(heading);
        }
        reconstructed.write(content.substring(s, e));
        if (!content.substring(s, e).endsWith('\n')) {
          reconstructed.writeln();
        }
      }
    }

    final paragraphs = ParagraphReflower.extractParagraphs(
      reconstructed.toString(),
      isHeadingLine: TxtParser.looksLikeHeadingCandidate,
      mode: mode,
    );
    final parsed = TxtParser.parseParagraphs(
      paragraphs,
      fileName: fileName,
      encoding: encoding,
      sourceBytes: sourceBytes,
      titleOverride: title,
      authorOverride: author,
    );
    if (parsed.content.isEmpty || parsed.chapters.isEmpty) return null;

    final compressed = gzip.encode(utf8.encode(parsed.content));
    final gzTmp = File('${gz.path}.tmp');
    gzTmp.writeAsBytesSync(compressed, flush: true);
    try {
      gzTmp.renameSync(gz.path);
    } on FileSystemException {
      gz.writeAsBytesSync(compressed, flush: true);
      try {
        if (gzTmp.existsSync()) gzTmp.deleteSync();
      } catch (_) {}
    }
    if (plain.existsSync()) {
      try {
        plain.deleteSync();
      } catch (_) {}
    }

    final newIndex = ChapterIndex(
      totalChars: parsed.content.length,
      chapters: parsed.chapters,
    );
    final chTmp = File('${chaptersFile.path}.tmp');
    final chJson = jsonEncode(newIndex.toJson());
    chTmp.writeAsStringSync(chJson, encoding: utf8, flush: true);
    try {
      chTmp.renameSync(chaptersFile.path);
    } on FileSystemException {
      chaptersFile.writeAsStringSync(chJson, encoding: utf8, flush: true);
      try {
        if (chTmp.existsSync()) chTmp.deleteSync();
      } catch (_) {}
    }

    return (
      totalChars: parsed.content.length,
      author: parsed.author,
      chapters: parsed.chapters,
    );
  } catch (_) {
    return null;
  }
}

void _deleteBookDirsSync(String booksDirPath, List<String> ids) {
  for (final id in ids) {
    final dir = Directory(p.join(booksDirPath, id));
    try {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

void _persistSnapshotSync({
  required String rootPath,
  required bool writeIndex,
  required List<Book> books,
  required List<Book> dirtySidecars,
}) {
  final root = Directory(rootPath);
  if (!root.existsSync()) root.createSync(recursive: true);

  if (writeIndex) {
    final libraryFile = File(p.join(rootPath, 'library.json'));
    final backupFile = File(p.join(rootPath, 'library.json.bak'));
    final payload = jsonEncode(<String, dynamic>{
      'version': 1,
      'books': [for (final book in books) book.toJson()],
    });
    final temp = File('${libraryFile.path}.tmp');
    temp.writeAsStringSync(payload, encoding: utf8, flush: true);
    try {
      temp.renameSync(libraryFile.path);
    } on FileSystemException {
      libraryFile.writeAsStringSync(payload, encoding: utf8, flush: true);
      try {
        if (temp.existsSync()) temp.deleteSync();
      } catch (_) {}
    }
    try {
      libraryFile.copySync(backupFile.path);
    } catch (_) {}
  }

  for (final book in dirtySidecars) {
    try {
      final sidecar = File(p.join(rootPath, 'books', book.id, 'book.json'));
      if (!sidecar.parent.existsSync()) {
        sidecar.parent.createSync(recursive: true);
      }
      sidecar.writeAsStringSync(
        jsonEncode(book.toJson()),
        encoding: utf8,
        flush: true,
      );
    } catch (_) {
      // The index is the primary record; a stale copy is tolerable.
    }
  }
}

class _ImportJob {
  const _ImportJob({
    required this.id,
    required this.sourcePath,
    required this.bookDirPath,
    required this.fileName,
    required this.sourceBytes,
    required this.nowIso,
    required this.flushFiles,
    required this.deleteSourceAfterImport,
  });

  final String id;
  final String sourcePath;
  final String bookDirPath;
  final String fileName;
  final int sourceBytes;
  final String nowIso;
  final bool flushFiles;
  final bool deleteSourceAfterImport;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'id': id,
        'sourcePath': sourcePath,
        'bookDirPath': bookDirPath,
        'fileName': fileName,
        'sourceBytes': sourceBytes,
        'nowIso': nowIso,
        'flushFiles': flushFiles,
        'deleteSourceAfterImport': deleteSourceAfterImport,
      };
}

class _ImportJobResult {
  const _ImportJobResult({this.book, this.error});

  final Book? book;
  final String? error;

  factory _ImportJobResult.fromMap(Map<String, dynamic> map) {
    final bookMap = map['book'];
    return _ImportJobResult(
      book: bookMap is Map
          ? Book.fromJson(bookMap.cast<String, dynamic>())
          : null,
      error: map['error'] as String?,
    );
  }
}

void _importWorkerMain(SendPort mainPort) {
  final receive = ReceivePort();
  mainPort.send(receive.sendPort);
  receive.listen((message) {
    if (message == null) {
      receive.close();
      return;
    }
    if (message is Map) {
      final result = _runSingleJobMap(message.cast<String, dynamic>());
      mainPort.send(result);
    }
  });
}

_ImportJobResult _runSingleJobSync(_ImportJob job) {
  final map = _runSingleJobMap(job.toMap());
  return _ImportJobResult.fromMap(map);
}

Map<String, dynamic> _runSingleJobMap(Map<String, dynamic> job) {
  final id = job['id'] as String;
  final sourcePath = job['sourcePath'] as String;
  final bookDirPath = job['bookDirPath'] as String;
  final fileName = job['fileName'] as String;
  final nowIso = job['nowIso'] as String;
  final flushFiles = job['flushFiles'] as bool? ?? false;
  final deleteSource = job['deleteSourceAfterImport'] as bool? ?? false;

  final bookDir = Directory(bookDirPath);
  var createdDir = false;
  try {
    final parsed = DocumentParser.parseFile(sourcePath);
    if (parsed.content.trim().isEmpty || parsed.chapters.isEmpty) {
      return const <String, dynamic>{'error': '没有找到可阅读的正文'};
    }

    final compressed = gzip.encode(utf8.encode(parsed.content));
    bookDir.createSync(recursive: true);
    createdDir = true;

    File(p.join(bookDirPath, 'content.txt.gz'))
        .writeAsBytesSync(compressed, flush: flushFiles);

    final index = ChapterIndex(
      totalChars: parsed.content.length,
      chapters: parsed.chapters,
    );
    File(p.join(bookDirPath, 'chapters.json')).writeAsStringSync(
      jsonEncode(index.toJson()),
      encoding: utf8,
      flush: flushFiles,
    );

    final stamp = DateTime.parse(nowIso);
    final book = Book(
      id: id,
      title: parsed.title,
      author: parsed.author,
      fileName: fileName,
      encoding: parsed.encoding,
      charCount: parsed.content.length,
      chapterCount: parsed.chapters.length,
      fileSize: parsed.sourceBytes,
      importedAt: stamp,
      lastOpenedAt: stamp,
      lastChapterTitle: parsed.chapters.first.title,
      progress: const ReadingProgress(),
    );

    File(p.join(bookDirPath, 'book.json')).writeAsStringSync(
      jsonEncode(book.toJson()),
      encoding: utf8,
      flush: flushFiles,
    );

    return <String, dynamic>{'book': book.toJson()};
  } catch (error) {
    if (createdDir) {
      try {
        if (bookDir.existsSync()) bookDir.deleteSync(recursive: true);
      } catch (_) {}
    }
    return <String, dynamic>{'error': _friendlyImportError(error)};
  } finally {
    if (deleteSource) {
      _tryDeleteFile(sourcePath);
    }
  }
}

String _friendlyImportError(Object error) {
  if (error is FormatException && error.message.trim().isNotEmpty) {
    return error.message;
  }
  final text = error.toString();
  if (text.contains('FileSystemException')) return '无法读取文件';
  if (text.contains('FormatException')) return '文件编码或格式无法识别';
  if (text.length > 120) return text.substring(0, 120);
  return text;
}
