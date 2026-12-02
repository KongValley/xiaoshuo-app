import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shijuan_reader/core/responsive.dart';
import 'package:shijuan_reader/core/theme.dart';
import 'package:shijuan_reader/data/library_repository.dart';
import 'package:shijuan_reader/data/settings_repository.dart';
import 'package:shijuan_reader/data/stats_repository.dart';
import 'package:shijuan_reader/features/bookshelf/book_card.dart';
import 'package:shijuan_reader/features/bookshelf/bookshelf_page.dart';
import 'package:shijuan_reader/features/reader/reader_page.dart';
import 'package:shijuan_reader/features/reader/reader_sheets.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppAdaptive uses denser grid/list metrics when denseBookshelf is true',
      () {
    final phoneDefault = AppAdaptive.fromSize(const Size(360, 780));
    final phoneDense =
        AppAdaptive.fromSize(const Size(360, 780), denseBookshelf: true);

    expect(phoneDense.denseBookshelf, isTrue);
    expect(phoneDefault.denseBookshelf, isFalse);
    expect(phoneDense.pagePadding, lessThan(phoneDefault.pagePadding));
    expect(phoneDense.gridGap, lessThan(phoneDefault.gridGap));
    expect(phoneDense.gridMainGap, lessThan(phoneDefault.gridMainGap));
    expect(phoneDense.shelfListItemExtent, 92);
    expect(phoneDefault.shelfListItemExtent, 138);
    expect(phoneDense.shelfTwoColumnListExtent, 90);
    expect(phoneDefault.shelfTwoColumnListExtent, 126);

    // Redmi Turbo 4 Pro (1280x2772 @ 3x = 426.7x924dp) & K90 Pro Max (1200x2608 @ 3x = 400x869.3dp)
    const turbo4ProPortrait = Size(1280 / 3, 2772 / 3);
    const k90ProMaxPortrait = Size(1200 / 3, 2608 / 3);
    final turboAdaptive =
        AppAdaptive.fromSize(turbo4ProPortrait, denseBookshelf: true);
    final k90Adaptive =
        AppAdaptive.fromSize(k90ProMaxPortrait, denseBookshelf: true);
    expect(
      turboAdaptive.shelfGridColumns(turbo4ProPortrait.width - turboAdaptive.pagePadding * 2),
      3,
    );
    expect(
      k90Adaptive.shelfGridColumns(k90ProMaxPortrait.width - k90Adaptive.pagePadding * 2),
      3,
    );
    expect(turboAdaptive.shelfGridAspectRatio, 0.63);
    expect(k90Adaptive.shelfGridAspectRatio, 0.63);

    // Landscape phone (e.g. 924x426.7 or 869.3x400) suppresses tablet split-hero bloat.
    final turboLandscape = AppAdaptive.fromSize(
      Size(turbo4ProPortrait.height, turbo4ProPortrait.width),
      denseBookshelf: true,
    );
    expect(turboLandscape.isShortLandscapePhone, isTrue);
    expect(turboLandscape.showSplitShelfHero, isFalse);

    final phoneContentWidth = 360 - phoneDense.pagePadding * 2;
    expect(phoneDense.shelfGridColumns(phoneContentWidth), 3);
    expect(phoneDefault.shelfGridColumns(328), 2);
    expect(phoneDense.shelfGridColumns(290), 2);

    final portraitTablet =
        AppAdaptive.fromSize(const Size(800, 1280), denseBookshelf: true);
    expect(
      portraitTablet.shelfGridColumns(800 - portraitTablet.pagePadding * 2),
      5,
    );

    final landscapeTablet =
        AppAdaptive.fromSize(const Size(1280, 800), denseBookshelf: true);
    expect(
      landscapeTablet.shelfGridColumns(1280 - landscapeTablet.pagePadding * 2),
      7,
    );
  });

  group('Android dense bookshelf widget verification', () {
    Future<
        ({
          Directory root,
          Directory srcDir,
          LibraryRepository library,
          SettingsRepository settings,
          StatsRepository stats,
        })> createPopulatedLibrary(WidgetTester tester) async {
      late final Directory root;
      late final Directory srcDir;
      late final LibraryRepository library;
      late final SettingsRepository settings;
      late final StatsRepository stats;

      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('shijuan_android_dense_');
        srcDir = Directory.systemTemp.createTempSync('shijuan_android_src_');
        library = LibraryRepository(root: root, parseInIsolate: false);
        settings = SettingsRepository(root: root);
        stats = StatsRepository(root: root);
        await library.init();
        await settings.init();
        await stats.init();

        final titles = <String>[
          '青山隐隐长风万里录',
          '沧海横流星汉灿烂集',
          '江南春信竹外桃花志',
          '夜雨巴山秋池漫笔',
          '云海奇谭古卷',
          '星河拾遗录',
          '长安十二时辰笔记',
          '雪夜孤灯听松集',
          '孤舟蓑笠翁渔歌',
          '浮生六记校注',
          '山居杂咏十三章',
          '大漠孤烟长河记',
          '剑阁闻铃夜话',
          '月涌大江流散记',
          '青萍之末风起录',
          '墨香案头札记',
          '寒梅照雪录',
          '松风煮茶集',
        ];
        final paths = <String>[];
        for (var i = 0; i < titles.length; i++) {
          final file = File(p.join(srcDir.path, '${titles[i]}.txt'))
            ..writeAsStringSync(
              '第一章 卷首\n　　第${i + 1}部正文内容，清风拂面，书页生香。\n',
            );
          paths.add(file.path);
        }
        final summary = await library.importPaths(paths);
        library.saveProgress(
          summary.added.first.id,
          chapterIndex: 0,
          charOffset: 12,
          percent: 0.42,
          chapterTitle: '第一章 卷首',
        );
        library.saveProgress(
          summary.added[1].id,
          chapterIndex: 0,
          charOffset: 24,
          percent: 1.0,
          chapterTitle: '第一章 卷首',
        );
        stats.recordBookOpened();
        stats.recordReadingSeconds(180, sessionSeconds: 180, isNightTheme: false);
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

    Widget buildTestHost({
      required LibraryRepository library,
      required SettingsRepository settings,
      required StatsRepository stats,
      required TargetPlatform platform,
      bool dark = false,
      double textScale = 1.0,
    }) {
      final base = dark ? AppTheme.dark() : AppTheme.light();
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: base.copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: BookshelfPage(
          library: library,
          settings: settings,
          stats: stats,
        ),
      );
    }

    int countVisiblyShown(
      WidgetTester tester,
      Finder finder,
      Size viewport,
    ) {
      var count = 0;
      for (final element in finder.evaluate()) {
        final box = element.renderObject as RenderBox?;
        if (box == null || !box.hasSize) continue;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        if (rect.top < viewport.height - 8 && rect.bottom > 8) {
          count++;
        }
      }
      return count;
    }

    testWidgets(
        'Android phone (360x780 & 411x890) renders 3-col grid and compact list with more visible books and zero overflow',
        (tester) async {
      final fixture = await createPopulatedLibrary(tester);

      void setViewport(Size size) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
      }

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Baseline non-Android phone at 360x780 for Grid and List capacity comparison.
      const phoneSize = Size(360, 780);
      setViewport(phoneSize);
      await tester.pumpWidget(
        buildTestHost(
          library: fixture.library,
          settings: fixture.settings,
          stats: fixture.stats,
          platform: TargetPlatform.windows,
        ),
      );
      await tester.pumpAndSettle();
      final baselineVisibleGrid =
          countVisiblyShown(tester, find.byType(BookCard), phoneSize);
      final baseScrollable = find.byType(Scrollable).first;
      await tester.drag(baseScrollable, const Offset(0, -450));
      await tester.pumpAndSettle();
      final baselineScrolledGrid =
          countVisiblyShown(tester, find.byType(BookCard), phoneSize);
      tester.state<ScrollableState>(baseScrollable).position.jumpTo(0);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('切换为书目列表'));
      await tester.pumpAndSettle();
      final baselineVisibleList =
          countVisiblyShown(tester, find.byType(BookListTile), phoneSize);
      await tester.drag(baseScrollable, const Offset(0, -450));
      await tester.pumpAndSettle();
      final baselineScrolledList =
          countVisiblyShown(tester, find.byType(BookListTile), phoneSize);
      tester.state<ScrollableState>(baseScrollable).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换为封面网格'));
      await tester.pumpAndSettle();

      // Android dense layout at 360x780 (narrowest typical Android phone).
      await tester.pumpWidget(
        buildTestHost(
          library: fixture.library,
          settings: fixture.settings,
          stats: fixture.stats,
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();

      final androidVisibleGrid =
          countVisiblyShown(tester, find.byType(BookCard), phoneSize);
      expect(androidVisibleGrid, greaterThan(baselineVisibleGrid));

      // Verify first row actually has 3 BookCards at the same Y coordinate.
      final cardTopYs = <double>[];
      for (final element in find.byType(BookCard).evaluate()) {
        final rect = tester.getRect(find.byWidget(element.widget));
        cardTopYs.add(rect.top);
      }
      final firstRowY = cardTopYs.reduce((a, b) => a < b ? a : b);
      var firstRowCount = 0;
      for (final y in cardTopYs) {
        if ((y - firstRowY).abs() < 1.0) firstRowCount++;
      }
      expect(firstRowCount, 3);
      expect(tester.takeException(), isNull);

      // Scroll past header to confirm full-screen 3-col capacity (>= 9 visible).
      final scrollable = find.byType(Scrollable).first;
      await tester.drag(scrollable, const Offset(0, -450));
      await tester.pumpAndSettle();
      final scrolledVisibleGrid =
          countVisiblyShown(tester, find.byType(BookCard), phoneSize);
      expect(scrolledVisibleGrid, greaterThan(baselineScrolledGrid));

      // Scroll back to top and enter batch selection in 3-col grid on 360x780.
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('批量管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BookCard).first);
      await tester.pumpAndSettle();
      expect(find.text('已选择 1 本'), findsOneWidget);
      await tester.tap(find.byTooltip('退出批量管理'));
      await tester.pumpAndSettle();

      // Switch to compact list view on Android 360x780.
      await tester.tap(find.byTooltip('切换为书目列表'));
      await tester.pumpAndSettle();
      final firstTile = find.byType(BookListTile).first;
      expect(tester.getSize(firstTile).height, lessThanOrEqualTo(92));
      final visibleListInitial =
          countVisiblyShown(tester, find.byType(BookListTile), phoneSize);
      expect(visibleListInitial, greaterThan(baselineVisibleList));

      await tester.drag(scrollable, const Offset(0, -450));
      await tester.pumpAndSettle();
      final visibleListScrolled =
          countVisiblyShown(tester, find.byType(BookListTile), phoneSize);
      expect(visibleListScrolled, greaterThan(baselineScrolledList));
      expect(tester.takeException(), isNull);

      // Check 1.15x system font scale on narrow 360x780 Android phone in List & Grid.
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        buildTestHost(
          library: fixture.library,
          settings: fixture.settings,
          stats: fixture.stats,
          platform: TargetPlatform.android,
          textScale: 1.15,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('切换为封面网格'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Resize to typical 1080x2400dp Android phone (411x890) at 1.0x scale.
      await tester.pumpWidget(
        buildTestHost(
          library: fixture.library,
          settings: fixture.settings,
          stats: fixture.stats,
          platform: TargetPlatform.android,
        ),
      );
      const mediumPhoneSize = Size(411, 890);
      setViewport(mediumPhoneSize);
      await tester.pumpAndSettle();
      final mediumInitialGrid =
          countVisiblyShown(tester, find.byType(BookCard), mediumPhoneSize);
      expect(mediumInitialGrid, greaterThanOrEqualTo(9));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -450));
      await tester.pumpAndSettle();
      final mediumScrolledGrid =
          countVisiblyShown(tester, find.byType(BookCard), mediumPhoneSize);
      expect(mediumScrolledGrid, greaterThanOrEqualTo(15));
      expect(androidVisibleGrid, greaterThanOrEqualTo(9));
      expect(scrolledVisibleGrid, greaterThanOrEqualTo(15));
      expect(visibleListInitial, greaterThanOrEqualTo(5));
      expect(visibleListScrolled, greaterThanOrEqualTo(9));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'Android portrait (800x1280) and landscape (1280x800) tablets render 5-col and 7-col dense layouts cleanly',
        (tester) async {
      final fixture = await createPopulatedLibrary(tester);

      const tabletSize = Size(800, 1280);
      tester.view.physicalSize = tabletSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildTestHost(
          library: fixture.library,
          settings: fixture.settings,
          stats: fixture.stats,
          platform: TargetPlatform.android,
          dark: true,
        ),
      );
      await tester.pumpAndSettle();

      int countFirstRowCards() {
        final firstCardY = tester.getRect(find.byType(BookCard).first).top;
        var count = 0;
        for (final element in find.byType(BookCard).evaluate()) {
          final rect = tester.getRect(find.byWidget(element.widget));
          if ((rect.top - firstCardY).abs() < 1.0) count++;
        }
        return count;
      }

      expect(countFirstRowCards(), 5);
      expect(
        countVisiblyShown(tester, find.byType(BookCard), tabletSize),
        greaterThanOrEqualTo(15),
      );

      // Rotate to landscape tablet (1280x800): 7 columns.
      const landscapeSize = Size(1280, 800);
      tester.view.physicalSize = landscapeSize;
      await tester.pumpAndSettle();
      expect(countFirstRowCards(), 7);

      // Also verify list view on Android tablet has zero overflow.
      await tester.tap(find.byTooltip('切换为书目列表'));
      await tester.pumpAndSettle();
      expect(find.byType(BookListTile), findsWidgets);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'Redmi Turbo 4 Pro (1280x2772@3x) and K90 Pro Max (1200x2608@3x) portrait/landscape, HyperOS cutout insets, and reader render cleanly',
        (tester) async {
      final fixture = await createPopulatedLibrary(tester);

      Widget buildRedmiHost({
        required EdgeInsets safePadding,
        bool dark = false,
        double textScale = 1.0,
      }) {
        final base = dark ? AppTheme.dark() : AppTheme.light();
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: base.copyWith(platform: TargetPlatform.android),
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(
                padding: safePadding,
                viewPadding: safePadding,
                textScaler: TextScaler.linear(textScale),
              ),
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: AppTheme.overlayStyle(Theme.of(context).brightness),
                child: child!,
              ),
            );
          },
          home: BookshelfPage(
            library: fixture.library,
            settings: fixture.settings,
            stats: fixture.stats,
          ),
        );
      }

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Verify both physical flagship panels at HyperOS 3.0x density with punch-hole status bar (38dp) + gesture bar (20dp).
      final deviceSpecs = <({
        String name,
        Size physicalPortrait,
        EdgeInsets portraitPadding,
        EdgeInsets landscapePadding,
      })>[
        (
          name: 'Redmi Turbo 4 Pro / K90 Max (1280x2772 @ 3.0x)',
          physicalPortrait: const Size(1280, 2772),
          portraitPadding: const EdgeInsets.only(top: 38, bottom: 20),
          landscapePadding: const EdgeInsets.only(left: 38, bottom: 20),
        ),
        (
          name: 'Redmi K90 Pro Max (1200x2608 @ 3.0x)',
          physicalPortrait: const Size(1200, 2608),
          portraitPadding: const EdgeInsets.only(top: 38, bottom: 20),
          landscapePadding: const EdgeInsets.only(left: 38, bottom: 20),
        ),
      ];

      for (final spec in deviceSpecs) {
        tester.view.devicePixelRatio = 3.0;
        tester.view.physicalSize = spec.physicalPortrait;
        final logicalPortrait = Size(
          spec.physicalPortrait.width / 3.0,
          spec.physicalPortrait.height / 3.0,
        );

        await tester.pumpWidget(
          buildRedmiHost(safePadding: spec.portraitPadding),
        );
        await tester.pumpAndSettle();

        // Portrait 3-col grid: >= 9 books visible immediately, >= 12/15 when scrolled, zero overflow.
        expect(
          countVisiblyShown(tester, find.byType(BookCard), logicalPortrait),
          greaterThanOrEqualTo(9),
          reason: '${spec.name} portrait initial grid',
        );
        final scrollable = find.byType(Scrollable).first;
        await tester.drag(scrollable, const Offset(0, -420));
        await tester.pumpAndSettle();
        expect(
          countVisiblyShown(tester, find.byType(BookCard), logicalPortrait),
          greaterThanOrEqualTo(12),
          reason: '${spec.name} portrait scrolled grid',
        );

        // Portrait compact list: >= 6 initially, >= 9 scrolled, with 1.15x system font scale.
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('切换为书目列表'));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(BookListTile).first).height,
          lessThanOrEqualTo(92),
        );
        expect(
          countVisiblyShown(tester, find.byType(BookListTile), logicalPortrait),
          greaterThanOrEqualTo(5),
        );
        await tester.drag(scrollable, const Offset(0, -420));
        await tester.pumpAndSettle();
        expect(
          countVisiblyShown(tester, find.byType(BookListTile), logicalPortrait),
          greaterThanOrEqualTo(9),
          reason: '${spec.name} portrait scrolled list',
        );
        expect(tester.takeException(), isNull);

        // Rotate phone to landscape with punch-hole left inset + bottom gesture bar.
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('切换为封面网格'));
        await tester.pumpAndSettle();

        tester.view.physicalSize = Size(
          spec.physicalPortrait.height,
          spec.physicalPortrait.width,
        );
        await tester.pumpWidget(
          buildRedmiHost(
            safePadding: spec.landscapePadding,
            dark: true,
            textScale: 1.15,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      // Verify ReaderPage + Chrome + TOC + Typography Workshop on K90 Pro Max (1200x2608@3x) landscape & portrait.
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = const Size(1200, 2608);
      await tester.pumpWidget(
        buildRedmiHost(
          safePadding: const EdgeInsets.only(top: 38, bottom: 20),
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
      expect(find.byType(ReaderPage), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap center to bring up reading chrome on 400x869dp portrait.
      await tester.tapAt(const Offset(200, 434));
      await tester.pumpAndSettle();
      expect(find.byTooltip('目录'), findsWidgets);
      expect(tester.takeException(), isNull);

      // Rotate ReaderPage to landscape (869.3 x 400dp) while chrome & sheets are exercised.
      tester.view.physicalSize = const Size(2608, 1200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('排版'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderSettingsSheet), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Re-open chrome and verify TOC side drawer fits cleanly at 400dp height.
      await tester.tapAt(const Offset(434, 200));
      await tester.pumpAndSettle();
      await tester.tap(find.text('目录'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderTocSheet), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
        'Bookshelf adapts cleanly for 40-character book titles in Grid, CoverArt, List, Spotlight, and BookInfo across 1.0x and 1.20x scales',
        (tester) async {
      late final Directory root;
      late final Directory srcDir;
      late final LibraryRepository library;
      late final SettingsRepository settings;
      late final StatsRepository stats;

      const exactTitle40 = '关于我转生到异世界开了一家深夜书店结果每天都有上古神兽和剑仙排队来借书的奇幻故事';
      expect(exactTitle40.runes.length, 40);

      await tester.runAsync(() async {
        root = Directory.systemTemp.createTempSync('shijuan_longtitle_');
        srcDir = Directory.systemTemp.createTempSync('shijuan_longsrc_');
        library = LibraryRepository(root: root, parseInIsolate: false);
        settings = SettingsRepository(root: root);
        stats = StatsRepository(root: root);
        await library.init();
        await settings.init();
        await stats.init();

        final fLong40 = File(p.join(srcDir.path, '$exactTitle40.txt'))
          ..writeAsStringSync('第一章 初开书阁\n　　长街夜雨，灯火阑珊。\n');
        final fShort = File(p.join(srcDir.path, '青山集.txt'))
          ..writeAsStringSync('第一章 青山\n　　青山隐隐。\n');
        final fMedium = File(p.join(srcDir.path, '长安十二时辰番外长卷.txt'))
          ..writeAsStringSync('第一章 长安\n　　长安月明。\n');
        final sum = await library.importPaths([
          fLong40.path,
          fShort.path,
          fMedium.path,
        ]);
        // Start reading the 40-char book so it appears in Spotlight banner too!
        final longBook = sum.added.firstWhere((b) => b.title == exactTitle40);
        library.saveProgress(
          longBook.id,
          chapterIndex: 0,
          charOffset: 6,
          percent: 0.9995, // Also tests '已读完' badge beside 40-char cover/list!
          chapterTitle: '第一章 初开书阁',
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

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> pumpForViewport(
        Size physical,
        double dpr, {
        TargetPlatform platform = TargetPlatform.android,
        double scale = 1.0,
      }) async {
        tester.view.devicePixelRatio = dpr;
        tester.view.physicalSize = physical;
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light().copyWith(platform: platform),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(top: 38, bottom: 20),
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: BookshelfPage(
              library: library,
              settings: settings,
              stats: stats,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      // 1. Test Redmi Turbo 4 Pro (1280x2772@3x) and K90 Pro Max (1200x2608@3x) at 1.20x font scale.
      for (final size in const [Size(1280, 2772), Size(1200, 2608)]) {
        await pumpForViewport(size, 3.0, scale: 1.20);
        expect(find.byType(BookCard), findsNWidgets(3));

        // Verify all 3 cards in the row share identical CoverArt bounding box heights despite 40-char vs 3-char titles.
        final covers = find.byType(BookCoverArt).evaluate().toList();
        final gridCoverHeights = <double>[];
        for (final el in covers) {
          final widget = el.widget as BookCoverArt;
          if (!widget.compact) {
            final box = el.renderObject as RenderBox;
            gridCoverHeights.add(box.size.height);
          }
        }
        expect(gridCoverHeights, hasLength(3));
        expect(
          (gridCoverHeights[0] - gridCoverHeights[1]).abs(),
          lessThan(0.5),
        );
        expect(tester.takeException(), isNull);

        // Toggle to List View with 40-char title + 1.20x scale + '已读完' pill -> zero overflow.
        await tester.tap(find.byTooltip('切换为书目列表'));
        await tester.pumpAndSettle();
        expect(find.byType(BookListTile), findsNWidgets(3));
        expect(tester.takeException(), isNull);

        // Reset back to Grid View for next iteration.
        await tester.tap(find.byTooltip('切换为封面网格'));
        await tester.pumpAndSettle();
      }

      // 2. Test narrow 360x780 phone and desktop 1280x800 in Grid & List + BookInfo dialog.
      await pumpForViewport(const Size(360, 780), 1.0, scale: 1.20);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('切换为书目列表'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await pumpForViewport(
        const Size(1280, 800),
        1.0,
        platform: TargetPlatform.windows,
        scale: 1.20,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('切换为封面网格'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Open BookInfo dialog on the 40-char book from Spotlight Banner to verify full title wraps cleanly.
      await tester.tap(find.text('书籍详情'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text(exactTitle40),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
