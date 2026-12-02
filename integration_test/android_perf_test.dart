import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:shijuan_reader/app.dart';
import 'package:shijuan_reader/data/library_repository.dart';
import 'package:shijuan_reader/data/native_paths.dart';
import 'package:shijuan_reader/data/settings_repository.dart';
import 'package:shijuan_reader/data/stats_repository.dart';

class _FrameStats {
  final List<double> buildMs = <double>[];
  final List<double> rasterMs = <double>[];
  final List<double> totalMs = <double>[];
  final List<double> vsyncGapMs = <double>[];
  int? _lastVsyncUs;
  bool recording = false;

  void reset() {
    buildMs.clear();
    rasterMs.clear();
    totalMs.clear();
    vsyncGapMs.clear();
    _lastVsyncUs = null;
  }

  void onTimings(List<FrameTiming> timings) {
    if (!recording) return;
    for (final t in timings) {
      buildMs.add(t.buildDuration.inMicroseconds / 1000.0);
      rasterMs.add(t.rasterDuration.inMicroseconds / 1000.0);
      totalMs.add(t.totalSpan.inMicroseconds / 1000.0);
      final vsyncUs = t.timestampInMicroseconds(FramePhase.vsyncStart);
      if (_lastVsyncUs != null && vsyncUs > _lastVsyncUs!) {
        final gapMs = (vsyncUs - _lastVsyncUs!) / 1000.0;
        if (gapMs < 150.0) {
          vsyncGapMs.add(gapMs);
        }
      }
      _lastVsyncUs = vsyncUs;
    }
  }

  String summarize(String label) {
    if (totalMs.isEmpty) {
      return '[PERF][$label] frames=0';
    }
    final bSorted = List<double>.from(buildMs)..sort();
    final rSorted = List<double>.from(rasterMs)..sort();
    final tSorted = List<double>.from(totalMs)..sort();
    double pct(List<double> s, double q) =>
        s[((s.length - 1) * q).round().clamp(0, s.length - 1)];

    final jank16 = totalMs.where((v) => v > 16.67).length;
    final jank33 = totalMs.where((v) => v > 33.33).length;
    final n = totalMs.length;
    final jankPct = (jank16 * 100.0 / n).toStringAsFixed(1);
    final jank33Pct = (jank33 * 100.0 / n).toStringAsFixed(1);

    final fpsText = vsyncGapMs.isEmpty
        ? 'n/a'
        : (1000.0 /
                (vsyncGapMs.reduce((a, b) => a + b) / vsyncGapMs.length))
            .toStringAsFixed(1);
    final droppedVsync = vsyncGapMs.where((g) => g > 24.0).length;

    return '[PERF][$label] frames=$n fps=$fpsText droppedVsync=$droppedVsync/${vsyncGapMs.length} | '
        'build(p50=${pct(bSorted, 0.5).toStringAsFixed(2)}ms, '
        'p90=${pct(bSorted, 0.9).toStringAsFixed(2)}ms, '
        'p99=${pct(bSorted, 0.99).toStringAsFixed(2)}ms, '
        'max=${bSorted.last.toStringAsFixed(2)}ms) | '
        'raster(p50=${pct(rSorted, 0.5).toStringAsFixed(2)}ms, '
        'p90=${pct(rSorted, 0.9).toStringAsFixed(2)}ms, '
        'p99=${pct(rSorted, 0.99).toStringAsFixed(2)}ms, '
        'max=${rSorted.last.toStringAsFixed(2)}ms) | '
        'total(p50=${pct(tSorted, 0.5).toStringAsFixed(2)}ms, '
        'p90=${pct(tSorted, 0.9).toStringAsFixed(2)}ms, '
        'max=${tSorted.last.toStringAsFixed(2)}ms) | '
        'jank>16.7ms=$jank16/$n ($jankPct%), '
        'jank>33.3ms=$jank33/$n ($jank33Pct%)';
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'Android 5000+ books import, reload, scroll, filter, search, and batch perf',
    (tester) async {
      final perfLines = <String>[];
      void logPerf(String line) {
        perfLines.add(line);
        // ignore: avoid_print
        print(line);
      }

      final frameStats = _FrameStats();
      WidgetsBinding.instance.addTimingsCallback(frameStats.onTimings);
      addTearDown(
        () => WidgetsBinding.instance.removeTimingsCallback(frameStats.onTimings),
      );

      final baseDir =
          (Platform.isAndroid ? await NativePaths.filesDir() : null) ??
          Directory.systemTemp.path;
      final benchRoot = Directory(
        p.join(baseDir, 'perf_bench_${DateTime.now().millisecondsSinceEpoch}'),
      )..createSync(recursive: true);
      final dataDir = Directory(p.join(benchRoot.path, 'data'))..createSync();
      final srcDir = Directory(p.join(benchRoot.path, 'src'))..createSync();

      LibraryRepository? library;
      LibraryRepository? reloadRepo;
      SettingsRepository? settings;
      StatsRepository? stats;

      addTearDown(() async {
        library?.dispose();
        reloadRepo?.dispose();
        settings?.dispose();
        stats?.dispose();
        if (benchRoot.existsSync()) {
          benchRoot.deleteSync(recursive: true);
        }
      });

      final fileCreateSw = Stopwatch()..start();
      const bookCount = 5000;
      const sampleText =
          '第一章 初入江湖\n\n风起青萍之末，少年背负长剑踏出山门。\n\n第二章 苍山问道\n\n夜色渐浓，远处孤灯如豆。\n';
      final paths = List<String>.generate(bookCount, (i) {
        final file = File(
          p.join(srcDir.path, 'android_novel_${i.toString().padLeft(4, '0')}.txt'),
        );
        file.writeAsStringSync(sampleText);
        return file.path;
      });
      fileCreateSw.stop();
      logPerf('[PERF][setup] generated $bookCount txt files in ${fileCreateSw.elapsedMilliseconds}ms');

      library = LibraryRepository(root: dataDir);
      await library.init();

      final importSw = Stopwatch()..start();
      final importResult = await library.importPaths(paths);
      importSw.stop();
      logPerf(
        '[PERF][import] count=${importResult.added.length} '
        'elapsed=${importSw.elapsedMilliseconds}ms '
        'rss=${(ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(1)}MB',
      );
      expect(importResult.added.length, bookCount);

      final dedupSw = Stopwatch()..start();
      final dedupResult = await library.importPaths(paths);
      dedupSw.stop();
      logPerf(
        '[PERF][dedup] skipped=${dedupResult.skipped.length} '
        'elapsed=${dedupSw.elapsedMilliseconds}ms',
      );
      expect(dedupResult.skipped.length, bookCount);

      // Seed mixed reading statuses so spotlight + filter chips work realistically.
      final seedBooks = library.books;
      for (var i = 0; i < math.min(120, seedBooks.length); i++) {
        final b = seedBooks[i];
        library.saveProgress(
          b.id,
          chapterIndex: i % 2 == 0 ? 0 : 1,
          charOffset: i % 3 == 0 ? b.charCount : 24,
          percent: i % 3 == 0 ? 1.0 : 0.45,
          chapterTitle: i % 2 == 0 ? '第一章 初入江湖' : '第二章 苍山问道',
        );
      }
      await library.flush();
      library.dispose();
      library = null;

      reloadRepo = LibraryRepository(root: dataDir);
      final reloadSw = Stopwatch()..start();
      await reloadRepo.init();
      reloadSw.stop();
      logPerf(
        '[PERF][reload] books=${reloadRepo.books.length} '
        'elapsed=${reloadSw.elapsedMilliseconds}ms '
        'rss=${(ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(1)}MB',
      );
      expect(reloadRepo.books.length, bookCount);

      settings = SettingsRepository(root: dataDir);
      stats = StatsRepository(root: dataDir);
      await Future.wait([settings.init(), stats.init()]);

      // Switch to list view first to benchmark SliverFixedExtentList on mobile.
      settings.updateShelfView(ShelfViewMode.list);
      await settings.flush();

      final mountSw = Stopwatch()..start();
      await tester.pumpWidget(
        ShijuanApp(
          library: reloadRepo,
          settings: settings,
          stats: stats,
        ),
      );
      await tester.pumpAndSettle();
      mountSw.stop();
      logPerf('[PERF][mount_list] elapsed=${mountSw.elapsedMilliseconds}ms');

      final scrollFinder = find.byType(CustomScrollView).first;
      expect(scrollFinder, findsOneWidget);

      // Phase A: List View high-speed fling benchmark
      frameStats.reset();
      frameStats.recording = true;
      for (var i = 0; i < 12; i++) {
        await tester.fling(scrollFinder, const Offset(0, -1800), 3200);
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tester.pumpAndSettle();
      frameStats.recording = false;
      logPerf(frameStats.summarize('list_fling_down_x12'));

      // Back to top button check & timing
      final topButton = find.text('顶部');
      if (topButton.evaluate().isNotEmpty) {
        frameStats.reset();
        frameStats.recording = true;
        final topSw = Stopwatch()..start();
        await tester.tap(topButton);
        await tester.pumpAndSettle();
        topSw.stop();
        frameStats.recording = false;
        logPerf(
          '[PERF][back_to_top] elapsed=${topSw.elapsedMilliseconds}ms | '
          '${frameStats.summarize('back_to_top_anim')}',
        );
      }

      // Phase B: Switch to Grid View and fling benchmark
      final gridToggle = find.byTooltip('切换为封面网格');
      expect(gridToggle, findsOneWidget);
      final switchSw = Stopwatch()..start();
      await tester.tap(gridToggle);
      await tester.pumpAndSettle();
      switchSw.stop();
      logPerf('[PERF][switch_to_grid] elapsed=${switchSw.elapsedMilliseconds}ms');

      frameStats.reset();
      frameStats.recording = true;
      for (var i = 0; i < 12; i++) {
        await tester.fling(scrollFinder, const Offset(0, -1800), 3200);
        await tester.pump(const Duration(milliseconds: 250));
      }
      await tester.pumpAndSettle();
      frameStats.recording = false;
      logPerf(frameStats.summarize('grid_fling_down_x12'));

      final gridTopButton = find.text('顶部');
      if (gridTopButton.evaluate().isNotEmpty) {
        frameStats.reset();
        frameStats.recording = true;
        final topSw = Stopwatch()..start();
        await tester.tap(gridTopButton);
        await tester.pumpAndSettle();
        topSw.stop();
        frameStats.recording = false;
        logPerf(
          '[PERF][grid_back_to_top] elapsed=${topSw.elapsedMilliseconds}ms | '
          '${frameStats.summarize('grid_back_to_top_anim')}',
        );
      }

      // Phase C: Status filter chips + Sort + Search
      final readingChip = find.textContaining('在读 ·');
      expect(readingChip, findsOneWidget);
      final filterSw = Stopwatch()..start();
      await tester.tap(readingChip);
      await tester.pumpAndSettle();
      filterSw.stop();
      logPerf('[PERF][filter_reading] elapsed=${filterSw.elapsedMilliseconds}ms');

      final allChip = find.textContaining('全部 ·');
      final allFilterSw = Stopwatch()..start();
      await tester.tap(allChip);
      await tester.pumpAndSettle();
      allFilterSw.stop();
      logPerf('[PERF][filter_all_5000] elapsed=${allFilterSw.elapsedMilliseconds}ms');

      // Sort change
      final sortBtn = find.byTooltip(RegExp(r'^排序：'));
      expect(sortBtn, findsOneWidget);
      await tester.tap(sortBtn);
      await tester.pumpAndSettle();
      final byTitleItem = find.text('书名').last;
      final sortSw = Stopwatch()..start();
      await tester.tap(byTitleItem);
      await tester.pumpAndSettle();
      sortSw.stop();
      logPerf('[PERF][sort_5000_title] elapsed=${sortSw.elapsedMilliseconds}ms');

      // Search open + enter query + clear
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      final searchBtn = find.byTooltip('搜索书架');
      await tester.tap(searchBtn);
      await tester.pumpAndSettle();
      final searchField = find.byType(TextField);
      expect(searchField, findsOneWidget);
      final searchSw = Stopwatch()..start();
      await tester.enterText(searchField, 'android novel 4999');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      searchSw.stop();
      logPerf('[PERF][search_5000_query] elapsed=${searchSw.elapsedMilliseconds}ms');
      expect(find.textContaining('android novel 4999'), findsWidgets);

      final closeSearch = find.byTooltip('收起搜索');
      await tester.tap(closeSearch);
      await tester.pumpAndSettle();

      // Phase D: Batch management select all 5000
      final batchBtn = find.byTooltip('批量管理');
      await tester.tap(batchBtn);
      await tester.pumpAndSettle();
      final selectAllBtn = find.text('全选');
      expect(selectAllBtn, findsOneWidget);
      final selectAllSw = Stopwatch()..start();
      await tester.tap(selectAllBtn);
      await tester.pumpAndSettle();
      selectAllSw.stop();
      logPerf(
        '[PERF][batch_select_all_5000] elapsed=${selectAllSw.elapsedMilliseconds}ms '
        'rss=${(ProcessInfo.currentRss / (1024 * 1024)).toStringAsFixed(1)}MB '
        'maxRss=${(ProcessInfo.maxRss / (1024 * 1024)).toStringAsFixed(1)}MB',
      );
      expect(find.text('已选择 $bookCount 本'), findsOneWidget);

      await tester.tap(find.byTooltip('退出批量管理'));
      await tester.pumpAndSettle();

      await settings.flush();
      await stats.flush();

      binding.reportData = <String, dynamic>{'lines': perfLines};
    },
  );
}
