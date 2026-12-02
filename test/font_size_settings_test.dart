import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shijuan_reader/app.dart';
import 'package:shijuan_reader/core/responsive.dart';
import 'package:shijuan_reader/data/library_repository.dart';
import 'package:shijuan_reader/data/models/reader_settings.dart';
import 'package:shijuan_reader/data/settings_repository.dart';
import 'package:shijuan_reader/data/stats_repository.dart';
import 'package:shijuan_reader/features/bookshelf/book_card.dart';
import 'package:shijuan_reader/features/bookshelf/font_settings_sheet.dart';
import 'package:shijuan_reader/features/reader/reader_page.dart';
import 'package:shijuan_reader/features/reader/reader_sheets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppSettings.uiFontScale and ReaderSettings.fontSize persist and clamp',
      () async {
    final root = Directory.systemTemp.createTempSync('shijuan_fontsize_repo_');
    addTearDown(() => root.deleteSync(recursive: true));

    final repo = SettingsRepository(root: root);
    await repo.init();
    expect(repo.settings.uiFontScale, 1.0);
    expect(repo.settings.reader.fontSize, 19.0);

    repo.updateUiFontScale(1.16);
    repo.updateReader(repo.settings.reader.copyWith(fontSize: 28));
    expect(repo.settings.uiFontScale, 1.16);
    expect(repo.settings.reader.fontSize, 28.0);
    await repo.flush();
    repo.dispose();

    final reloaded = SettingsRepository(root: root);
    await reloaded.init();
    expect(reloaded.settings.uiFontScale, 1.16);
    expect(reloaded.settings.reader.fontSize, 28.0);
    reloaded.dispose();

    // Clamping checks for out-of-range persisted/copyWith values.
    final clampedUiLow = AppSettings.fromJson(const {'uiFontScale': 0.4});
    final clampedUiHigh = AppSettings.fromJson(const {'uiFontScale': 2.5});
    expect(clampedUiLow.uiFontScale, AppSettings.minUiFontScale);
    expect(clampedUiHigh.uiFontScale, AppSettings.maxUiFontScale);

    final clampedReaderLow = ReaderSettings.fromJson(const {'fontSize': 6});
    final clampedReaderHigh = ReaderSettings.fromJson(const {'fontSize': 80});
    expect(clampedReaderLow.fontSize, ReaderSettings.minFontSize);
    expect(clampedReaderHigh.fontSize, ReaderSettings.maxFontSize);

    // AppAdaptive expands list extent cleanly when uiFontScale > 1.
    final normal =
        AppAdaptive.fromSize(const Size(400, 869), denseBookshelf: true);
    final enlarged = AppAdaptive.fromSize(
      const Size(400, 869),
      denseBookshelf: true,
      textScale: 1.20,
    );
    expect(enlarged.shelfListItemExtent, greaterThan(normal.shelfListItemExtent));
    expect(
      enlarged.shelfTwoColumnListExtent,
      greaterThan(normal.shelfTwoColumnListExtent),
    );
    expect(
      enlarged.shelfGridAspectRatio,
      lessThan(normal.shelfGridAspectRatio),
    );
  });

  group('Font size UI controls and layout verification', () {
    Future<
        ({
          Directory root,
          Directory srcDir,
          LibraryRepository library,
          SettingsRepository settings,
          StatsRepository stats,
        })> createFixture(WidgetTester tester) async {
      late final Directory root;
      late final Directory srcDir;
      late final LibraryRepository library;
      late final SettingsRepository settings;
      late final StatsRepository stats;

      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('shijuan_font_ui_');
        srcDir = Directory.systemTemp.createTempSync('shijuan_font_src_');
        library = LibraryRepository(root: root, parseInIsolate: false);
        settings = SettingsRepository(root: root);
        stats = StatsRepository(root: root);
        await library.init();
        await settings.init();
        await stats.init();

        final titles = ['云海奇谭', '青山隐隐', '江南春信', '沧海横流', '雪夜听松', '山居杂记'];
        final paths = <String>[];
        for (final t in titles) {
          final f = File(p.join(srcDir.path, '$t.txt'))
            ..writeAsStringSync(
              '第一章 卷首\n${'　　风起青萍之末，云卷沧海之间。案头一盏清茶，手边半卷古书。\n' * 14}',
            );
          paths.add(f.path);
        }
        final sum = await library.importPaths(paths);
        library.saveProgress(
          sum.added.first.id,
          chapterIndex: 0,
          charOffset: 10,
          percent: 0.25,
          chapterTitle: '第一章 卷首',
        );
        await library.flush();
      });

      addTearDown(() {
        library.dispose();
        settings.dispose();
        stats.dispose();
        try {
          if (root.existsSync()) root.deleteSync(recursive: true);
          if (srcDir.existsSync()) srcDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      return (
        root: root,
        srcDir: srcDir,
        library: library,
        settings: settings,
        stats: stats,
      );
    }

    testWidgets(
        'Bookshelf FontSettingsSheet updates UI scale & reader size on Redmi Android & Desktop without overflow',
        (tester) async {
      final fixture = await createFixture(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = const Size(1280, 2772);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ShijuanApp(
          library: fixture.library,
          settings: fixture.settings,
          stats: fixture.stats,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('字体大小设置'));
      await tester.pumpAndSettle();

      final phoneSheet =
          tester.widget<FontSettingsSheet>(find.byType(FontSettingsSheet));
      expect(phoneSheet.asDialog, isFalse);
      expect(find.text('100%'), findsWidgets);
      expect(find.text('19 pt'), findsWidgets);

      // Select large UI font preset ('大字' 1.20x) and reader preset ('26 pt').
      await tester.tap(find.text('大字'));
      await tester.pumpAndSettle();
      expect(fixture.settings.settings.uiFontScale, 1.20);
      expect(find.text('120%'), findsWidgets);

      await tester.tap(find.text('26 pt'));
      await tester.pumpAndSettle();
      expect(fixture.settings.settings.reader.fontSize, 26.0);

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // Switch to list and grid views at 1.20x UI font scale across K90 Pro Max (400dp) and 360dp narrow phone.
      await tester.tap(find.byTooltip('切换为书目列表'));
      await tester.pumpAndSettle();
      expect(find.byType(BookListTile), findsWidgets);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(1200, 2608);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 780);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('切换为封面网格'));
      await tester.pumpAndSettle();
      expect(find.byType(BookCard), findsWidgets);
      expect(tester.takeException(), isNull);

      // Verify reset restores defaults cleanly and desktop shows dialog mode.
      tester.view.physicalSize = const Size(1180, 820);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('字体大小设置'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FontSettingsSheet>(find.byType(FontSettingsSheet)).asDialog,
        isTrue,
      );
      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();
      expect(fixture.settings.settings.uiFontScale, 1.0);
      expect(fixture.settings.settings.reader.fontSize, 19.0);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
        'Reader quick A-/A+ chrome bar and 12-36pt workshop presets update ReaderSettings cleanly across portrait & landscape',
        (tester) async {
      final fixture = await createFixture(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = const Size(1200, 2608);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ShijuanApp(
          library: fixture.library,
          settings: fixture.settings,
          stats: fixture.stats,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(BookCard).first);
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
        if (find.byType(ReaderPage).evaluate().isNotEmpty &&
            find.byType(CircularProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }

      // Open chrome on 400x869dp portrait and adjust font size quickly with A+ / A-.
      await tester.tapAt(const Offset(200, 434));
      await tester.pumpAndSettle();
      expect(find.text('19 pt'), findsOneWidget);

      await tester.tap(find.byTooltip('增大字号'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('增大字号'));
      await tester.pumpAndSettle();
      expect(fixture.settings.settings.reader.fontSize, 21.0);
      expect(find.text('21 pt'), findsOneWidget);

      await tester.tap(find.byTooltip('减小字号'));
      await tester.pumpAndSettle();
      expect(fixture.settings.settings.reader.fontSize, 20.0);
      expect(find.text('20 pt'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Rotate to landscape (869.3 x 400dp) and pick 28 pt preset in workshop.
      tester.view.physicalSize = const Size(2608, 1200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('打开排版工坊'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderSettingsSheet), findsOneWidget);
      await tester.ensureVisible(find.text('28pt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('28pt'));
      await tester.pumpAndSettle();
      expect(fixture.settings.settings.reader.fontSize, 28.0);
      await tester.ensureVisible(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
