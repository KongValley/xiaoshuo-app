import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shijuan_reader/app.dart';
import 'package:shijuan_reader/core/theme.dart';
import 'package:shijuan_reader/data/library_repository.dart';
import 'package:shijuan_reader/data/models/book.dart';
import 'package:shijuan_reader/data/models/chapter.dart';
import 'package:shijuan_reader/data/settings_repository.dart';
import 'package:shijuan_reader/data/stats_repository.dart';
import 'package:shijuan_reader/features/import/file_browser_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'imports, deduplicates, reloads, and batch-deletes 5000 books via worker pool',
    () async {
      final root = Directory.systemTemp.createTempSync('shijuan_5k_lib_');
      final srcDir = Directory.systemTemp.createTempSync('shijuan_5k_src_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
        if (srcDir.existsSync()) srcDir.deleteSync(recursive: true);
      });

      const count = 5000;
      final paths = <String>[];
      for (var i = 0; i < count; i++) {
        final file = File(p.join(srcDir.path, 'book_${i.toString().padLeft(4, '0')}.txt'));
        file.writeAsStringSync(
          '第一章 初见卷$i\n　　山风拂过松林，书页微动，记下第$i卷的开端。\n',
        );
        paths.add(file.path);
      }

      final library = LibraryRepository(root: root, parseInIsolate: true);
      await library.init();
      try {
        var libraryNotifications = 0;
        library.addListener(() => libraryNotifications++);

        var progressCalls = 0;
        final importWatch = Stopwatch()..start();
        final summary = await library.importPaths(
          paths,
          onProgress: (completed, total, _) {
            progressCalls++;
          },
        );
        importWatch.stop();

        expect(summary.added, hasLength(count));
        expect(summary.failures, isEmpty);
        expect(summary.skipped, isEmpty);
        expect(summary.cancelled, isFalse);
        expect(library.books, hasLength(count));
        // Batch import must notify the bookshelf once instead of 5,000 times.
        expect(libraryNotifications, 1);
        expect(progressCalls, lessThan(count));

        // Re-importing the exact same 5,000 files must deduplicate in O(1)/file.
        final dupWatch = Stopwatch()..start();
        final dupSummary = await library.importPaths(paths);
        dupWatch.stop();
        expect(dupSummary.added, isEmpty);
        expect(dupSummary.skipped, hasLength(count));
        expect(library.books, hasLength(count));

        // Startup init() on 5,000 books reloads via background isolate cleanly.
        final reloadWatch = Stopwatch()..start();
        final reopened = LibraryRepository(root: root, parseInIsolate: true);
        await reopened.init();
        reloadWatch.stop();
        try {
          expect(reopened.books, hasLength(count));
          expect(reopened.storageBytes, greaterThan(0));
          expect(reopened.recovery.hasRecovery, isFalse);

          // Batch delete all 5,000 books in background.
          await reopened.deleteBooks(reopened.books);
          expect(reopened.books, isEmpty);
        } finally {
          reopened.dispose();
        }
        // ignore: avoid_print
        print(
          '[5k bench] import=${importWatch.elapsedMilliseconds}ms '
          'dedup=${dupWatch.elapsedMilliseconds}ms '
          'reload=${reloadWatch.elapsedMilliseconds}ms',
        );
      } finally {
        library.dispose();
      }
    },
  );

  test(
    'Android SAF streaming session skips duplicates without staging and supports cancellation',
    () async {
      final root = Directory.systemTemp.createTempSync('shijuan_saf_lib_');
      final safDir = Directory.systemTemp.createTempSync('shijuan_saf_cache_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
        if (safDir.existsSync()) safDir.deleteSync(recursive: true);
      });

      final library = LibraryRepository(root: root, parseInIsolate: true);
      await library.init();
      try {
        // Pre-seed 20 existing books so SAF pre-filtering skips them before copy.
        final existingFiles = <String>[];
        for (var i = 0; i < 20; i++) {
          final f = File(p.join(safDir.path, 'existing_$i.txt'))
            ..writeAsStringSync('第一章 旧卷$i\n　　已有正文内容。\n');
          existingFiles.add(f.path);
        }
        final seedRes = await library.importPaths(existingFiles);
        expect(seedRes.added, hasLength(20));

        const totalSaf = 120;
        final stagedTokens = <int>[];
        final tempPathsCreated = <String>[];

        final entries = [
          for (var i = 0; i < 20; i++)
            AndroidImportEntry(
              token: i,
              name: 'existing_$i.txt',
              size: File(existingFiles[i]).lengthSync(),
            ),
          for (var i = 20; i < totalSaf; i++)
            AndroidImportEntry(
              token: i,
              name: 'saf_novel_$i.txt',
              size: 64 + i,
            ),
        ];

        final summary = await library.importAndroidSession(
          totalCount: totalSaf,
          listEntries: (offset, limit) async {
            final end = (offset + limit).clamp(0, entries.length);
            if (offset >= end) return const [];
            return entries.sublist(offset, end);
          },
          stageBatch: (tokens) async {
            stagedTokens.addAll(tokens);
            final out = <AndroidStagedFile>[];
            for (final token in tokens) {
              final e = entries[token];
              final temp = File(p.join(safDir.path, 'staged_$token.txt'))
                ..writeAsStringSync('第一章 新卷$token\n　　流式分批导入测试正文第$token卷。\n');
              tempPathsCreated.add(temp.path);
              out.add(
                AndroidStagedFile(
                  token: token,
                  name: e.name,
                  size: temp.lengthSync(),
                  path: temp.path,
                ),
              );
            }
            return out;
          },
        );

        expect(summary.skipped, hasLength(20));
        expect(summary.added, hasLength(100));
        expect(summary.failures, isEmpty);
        // Existing duplicates must never be copied into cacheDir.
        expect(stagedTokens.any((t) => t < 20), isFalse);
        // Every staged temporary cache file must be deleted right after parsing.
        for (final path in tempPathsCreated) {
          expect(File(path).existsSync(), isFalse);
        }

        // Cooperative cancellation stops staging subsequent batches cleanly.
        final cancelToken = ImportCancelToken();
        var stageBatchCalls = 0;
        final cancelEntries = [
          for (var i = 0; i < 80; i++)
            AndroidImportEntry(
              token: i,
              name: 'cancel_novel_$i.txt',
              size: 100 + i,
            ),
        ];
        final cancelledSummary = await library.importAndroidSession(
          totalCount: 80,
          cancelToken: cancelToken,
          listEntries: (offset, limit) async {
            final end = (offset + limit).clamp(0, cancelEntries.length);
            if (offset >= end) return const [];
            return cancelEntries.sublist(offset, end);
          },
          stageBatch: (tokens) async {
            stageBatchCalls++;
            if (stageBatchCalls == 1) {
              // Cancel after first batch of 24.
              Future<void>.delayed(Duration.zero, cancelToken.cancel);
            }
            return [
              for (final token in tokens)
                AndroidStagedFile(
                  token: token,
                  name: cancelEntries[token].name,
                  size: 40,
                  path: (File(p.join(safDir.path, 'c_$token.txt'))
                        ..writeAsStringSync('第一章 取消测试$token\n　　正文内容。\n'))
                      .path,
                ),
            ];
          },
        );
        expect(cancelledSummary.cancelled, isTrue);
        expect(cancelledSummary.added.length, lessThan(80));
        expect(stageBatchCalls, lessThanOrEqualTo(2));
      } finally {
        library.dispose();
      }
    },
  );

  testWidgets(
    'Bookshelf renders, filters, sorts, scrolls, and batch-selects 5200 books smoothly',
    (tester) async {
      late final Directory root;
      late final LibraryRepository library;
      late final SettingsRepository settings;
      late final StatsRepository stats;

      const totalBooks = 5200;
      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('shijuan_5200_ui_');
        final booksDir = Directory(p.join(root.path, 'books'))
          ..createSync(recursive: true);

        final now = DateTime(2026, 12, 1, 12);
        final books = <Map<String, dynamic>>[];
        for (var i = 0; i < totalBooks; i++) {
          final id = 'b_$i';
          final isReading = i % 10 == 0;
          final isFinished = i % 25 == 1;
          final percent = isFinished ? 1.0 : (isReading ? 0.35 : 0.0);
          books.add(
            Book(
              id: id,
              title: '书目_${i.toString().padLeft(4, '0')}',
              author: '作者${i % 40}',
              fileName: 'book_$i.txt',
              encoding: 'UTF-8',
              charCount: 120000 + i,
              chapterCount: 40,
              fileSize: 320000,
              importedAt: now.subtract(Duration(minutes: totalBooks - i)),
              lastOpenedAt: now.subtract(Duration(minutes: totalBooks - i)),
              lastChapterTitle: '第 1 章 起点',
              progress: ReadingProgress(
                chapterIndex: isFinished ? 39 : (isReading ? 12 : 0),
                charOffset: isReading ? 1000 : 0,
                percent: percent,
                updatedAt: (isReading || isFinished) ? now : null,
              ),
            ).toJson(),
          );
          final dir = Directory(p.join(booksDir.path, id))..createSync();
          File(p.join(dir.path, 'content.txt.gz'))
              .writeAsBytesSync(gzip.encode(utf8.encode('正文')));
          File(p.join(dir.path, 'chapters.json')).writeAsStringSync(
            jsonEncode(
              ChapterIndex(
                totalChars: 2,
                chapters: const [Chapter(title: '第 1 章', start: 0, end: 2)],
              ).toJson(),
            ),
          );
        }

        File(p.join(root.path, 'library.json')).writeAsStringSync(
          jsonEncode({'version': 1, 'books': books}),
        );

        library = LibraryRepository(root: root, parseInIsolate: true);
        settings = SettingsRepository(root: root);
        stats = StatsRepository(root: root);
        await Future.wait([library.init(), settings.init(), stats.init()]);
      });
      addTearDown(() {
        library.dispose();
        settings.dispose();
        stats.dispose();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ShijuanApp(library: library, settings: settings, stats: stats),
      );
      await tester.pumpAndSettle();

      expect(library.books, hasLength(totalBooks));
      expect(find.textContaining('5,200 本藏书'), findsOneWidget);
      expect(find.text('全部 · 5,200'), findsOneWidget);

      // Jump deep into the 5,200-book grid and verify back-to-top button appears.
      final scrollable =
          tester.state<ScrollableState>(find.byType(Scrollable).first);
      scrollable.position.jumpTo(15000);
      await tester.pump();
      expect(find.text('顶部'), findsOneWidget);

      await tester.tap(find.text('顶部'));
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, closeTo(0, 1));

      // Filter by status chip.
      await tester.tap(find.textContaining('已读完 · '));
      await tester.pumpAndSettle();
      expect(find.textContaining('显示 208 / 5,200 本'), findsOneWidget);

      await tester.tap(find.text('全部 · 5,200'));
      await tester.pumpAndSettle();

      // Batch select all 5,200 books in O(1) without quadratic stall.
      await tester.tap(find.byTooltip('批量管理'));
      await tester.pumpAndSettle();
      final selectAllWatch = Stopwatch()..start();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      selectAllWatch.stop();
      expect(find.text('已选择 5200 本'), findsOneWidget);
      expect(selectAllWatch.elapsedMilliseconds, lessThan(1500));

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // Switch to mobile viewport + list view and scroll smoothly.
      tester.view.physicalSize = const Size(390, 844);
      await tester.tap(find.byTooltip('切换为书目列表'));
      await tester.pumpAndSettle();
      tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(24000);
      await tester.pump();
      expect(find.text('顶部'), findsOneWidget);

      await tester.runAsync(settings.flush);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'FileBrowserPage handles 5000 files in one folder without jank',
    (tester) async {
      late final Directory dir;
      await tester.runAsync(() async {
        dir = Directory.systemTemp.createTempSync('shijuan_5k_browser_');
        for (var i = 0; i < 5000; i++) {
          File(p.join(dir.path, 'novel_${i.toString().padLeft(4, '0')}.txt'))
              .writeAsStringSync('a');
        }
      });
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      tester.view.physicalSize = const Size(980, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: FileBrowserPage(initialDirectory: dir.path),
        ),
      );
      for (var i = 0; i < 160; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find.text('全选本页 (5000)').evaluate().isNotEmpty) break;
      }

      expect(find.text('全选本页 (5000)'), findsOneWidget);
      final watch = Stopwatch()..start();
      await tester.tap(find.text('全选本页 (5000)'));
      await tester.pumpAndSettle();
      watch.stop();

      expect(find.text('导入 5000 个'), findsOneWidget);
      expect(find.textContaining('已选择 5000 个：'), findsOneWidget);
      expect(watch.elapsedMilliseconds, lessThan(1500));

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
