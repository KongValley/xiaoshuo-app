import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shijuan_reader/app.dart';
import 'package:shijuan_reader/core/theme.dart';
import 'package:shijuan_reader/data/library_repository.dart';
import 'package:shijuan_reader/data/settings_repository.dart';
import 'package:shijuan_reader/features/bookshelf/about_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'AboutPage displays GitHub profile, repo links, library info, and actions',
      (tester) async {
    late Directory root;
    late LibraryRepository library;
    late String clipboardText;

    await tester.runAsync(() async {
      root = Directory.systemTemp.createTempSync('shijuan_about_test_');
      library = LibraryRepository(root: root, parseInIsolate: false);
      await library.init();
    });

    clipboardText = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        clipboardText = args['text'] as String? ?? '';
      }
      return null;
    });

    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
      library.dispose();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    final openedUris = <Uri>[];
    var shouldLaunchSucceed = true;
    var compressTriggered = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AboutPage(
          library: library,
          onCompressLegacy: () => compressTriggered = true,
          onOpenUrl: (uri) async {
            openedUris.add(uri);
            return shouldLaunchSucceed;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('img_github_avatar')), findsOneWidget);
    expect(find.text(AboutPage.githubName), findsOneWidget);
    expect(find.text('@${AboutPage.githubUsername}'), findsOneWidget);
    expect(find.text(AboutPage.githubBio), findsOneWidget);
    expect(find.text(AboutPage.githubLocation), findsOneWidget);
    expect(find.text('${AboutPage.githubPublicRepos} 个公开仓库'), findsOneWidget);
    expect(find.text(AboutPage.appName), findsOneWidget);
    expect(find.text(AboutPage.appVersion), findsOneWidget);
    expect(find.text(AboutPage.repoUrl), findsOneWidget);
    expect(find.text(AboutPage.releasesUrl), findsOneWidget);

    await tester.tap(find.byKey(const Key('btn_open_github_profile')));
    await tester.pumpAndSettle();
    expect(openedUris.last.toString(), AboutPage.githubProfileUrl);

    await tester.tap(find.byKey(const Key('btn_copy_github_profile')));
    await tester.pumpAndSettle();
    expect(clipboardText, AboutPage.githubProfileUrl);
    expect(find.textContaining('已复制GitHub 链接'), findsOneWidget);

    shouldLaunchSucceed = false;
    await tester.scrollUntilVisible(
      find.text('本项目仓库 · xiaoshuo-app'),
      200,
    );
    await tester.tap(find.text('本项目仓库 · xiaoshuo-app'));
    await tester.pumpAndSettle();
    expect(clipboardText, AboutPage.repoUrl);
    expect(find.textContaining('无法直接打开项目仓库'), findsOneWidget);

    expect(compressTriggered, isFalse);
  });

  testWidgets('Bookshelf opens AboutPage via info button and pops on Escape',
      (tester) async {
    late Directory root;
    late LibraryRepository library;
    late SettingsRepository settings;

    await tester.runAsync(() async {
      root = Directory.systemTemp.createTempSync('shijuan_about_nav_');
      library = LibraryRepository(root: root, parseInIsolate: false);
      settings = SettingsRepository(root: root);
      await library.init();
      await settings.init();
    });
    addTearDown(() {
      library.dispose();
      settings.dispose();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ShijuanApp(library: library, settings: settings));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('btn_open_about')));
    await tester.pumpAndSettle();
    expect(find.byType(AboutPage), findsOneWidget);
    expect(find.text('@KongValley'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AboutPage), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
