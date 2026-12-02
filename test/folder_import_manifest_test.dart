import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shijuan_reader/core/theme.dart';
import 'package:shijuan_reader/data/library_repository.dart';
import 'package:shijuan_reader/features/bookshelf/bookshelf_page.dart';
import 'package:shijuan_reader/features/import/file_browser_page.dart';
import 'package:shijuan_reader/features/import/import_manifest_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'PC FileBrowserPage sniffs nested folders, marks duplicates, and requires confirmation in manifest',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('shijuan_sniff_pc_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final subDir = Directory(p.join(root.path, '科幻', '刘慈欣'))
        ..createSync(recursive: true);
      final hiddenDir = Directory(p.join(root.path, '.hidden'))
        ..createSync(recursive: true);

      final rootBook = File(p.join(root.path, '长安十二时辰.txt'))
        ..writeAsStringSync('第一章 上元');
      final subBook1 = File(p.join(subDir.path, '三体.txt'))
        ..writeAsStringSync('第一章 科学边界\n内容略');
      final subBook2 = File(p.join(subDir.path, '流浪地球.epub'))
        ..writeAsBytesSync(const [1, 2, 3, 4, 5, 6]);
      final dupBook = File(p.join(root.path, '已存在的小说.txt'))
        ..writeAsStringSync('重复内容12345');
      // Unsupported and hidden files must be ignored during sniffing.
      File(p.join(root.path, 'cover.jpg')).writeAsBytesSync(const [1, 2, 3]);
      File(p.join(hiddenDir.path, 'secret.txt')).writeAsStringSync('ignore');

      final knownKeys = <String>{
        LibraryRepository.dedupKeyFor(
          '已存在的小说.txt',
          dupBook.lengthSync(),
        ),
      };

      tester.view.physicalSize = const Size(980, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? pickedRootDir;
      List<String>? confirmedPaths;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    confirmedPaths = await Navigator.of(context).push<List<String>>(
                      MaterialPageRoute<List<String>>(
                        builder: (_) => FileBrowserPage(
                          initialDirectory: root.path,
                          scanInIsolate: false,
                          knownBookKeys: knownKeys,
                          onImportDirectoryPicked: (dir) => pickedRootDir = dir,
                        ),
                      ),
                    );
                  },
                  child: const Text('打开目录浏览'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开目录浏览'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
        if (find.text('长安十二时辰.txt').evaluate().isNotEmpty) break;
      }

      expect(find.text('导入文件夹'), findsOneWidget);
      await tester.tap(find.text('导入文件夹'));
      await tester.pumpAndSettle();

      // Manifest page must appear with sniff summary and subfolder paths.
      expect(find.text('导入清单确认'), findsOneWidget);
      expect(find.text('共嗅探 4 个文件 · 3 本待导入 · 1 本已在书架'), findsOneWidget);
      expect(find.text('长安十二时辰.txt'), findsOneWidget);
      expect(find.text('三体.txt'), findsOneWidget);
      expect(find.text('流浪地球.epub'), findsOneWidget);
      expect(find.text('已在书架'), findsWidgets);
      expect(find.text('cover.jpg'), findsNothing);
      expect(find.text('secret.txt'), findsNothing);
      expect(find.text('确认导入 (3)'), findsOneWidget);

      // Cancelling returns to file browser without finishing import.
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('导入本地书籍'), findsOneWidget);
      expect(confirmedPaths, isNull);

      // Re-open manifest, uncheck one book, and confirm the remaining two.
      await tester.tap(find.text('导入文件夹'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('三体.txt'));
      await tester.pumpAndSettle();
      expect(find.text('确认导入 (2)'), findsOneWidget);

      await tester.tap(find.text('确认导入 (2)'));
      await tester.pumpAndSettle();

      expect(confirmedPaths, isNotNull);
      expect(confirmedPaths, hasLength(2));
      expect(
        confirmedPaths!.toSet(),
        equals({rootBook.path, subBook2.path}),
      );
      expect(confirmedPaths, isNot(contains(subBook1.path)));
      expect(confirmedPaths, isNot(contains(dupBook.path)));
      expect(pickedRootDir, root.path);
    },
  );

  testWidgets(
    'Android folder review flow confirms manifest before staging only checked tokens',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('shijuan_sniff_android_');
      final srcDir = Directory.systemTemp.createTempSync('shijuan_src_android_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
        if (srcDir.existsSync()) srcDir.deleteSync(recursive: true);
      });

      final existingFile = File(p.join(srcDir.path, 'existing.txt'))
        ..writeAsStringSync('第一章 旧书\n正文内容');
      final newFile1 = File(p.join(srcDir.path, 'new_one.txt'))
        ..writeAsStringSync('第一章 第一本\n内容');
      final newFile2 = File(p.join(srcDir.path, 'new_two.txt'))
        ..writeAsStringSync('第一章 第二本\n内容');

      final library = LibraryRepository(root: root, parseInIsolate: false);
      await library.init();
      addTearDown(library.dispose);

      // Pre-import one book so manifest marks it as already on the shelf.
      await library.importPaths([existingFile.path]);
      expect(library.books, hasLength(1));

      final safEntries = [
        AndroidImportEntry(
          token: 0,
          name: 'existing.txt',
          size: existingFile.lengthSync(),
          relativeDir: '',
        ),
        AndroidImportEntry(
          token: 1,
          name: 'new_one.txt',
          size: newFile1.lengthSync(),
          relativeDir: '言情',
        ),
        AndroidImportEntry(
          token: 2,
          name: 'new_two.txt',
          size: newFile2.lengthSync(),
          relativeDir: '悬疑/推理',
        ),
      ];

      tester.view.physicalSize = const Size(411, 890);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      List<AndroidImportEntry>? confirmed;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    confirmed = await reviewAndroidFolderEntries(
                      context: context,
                      library: library,
                      sourceLabel: '我的小说文件夹',
                      entries: safEntries,
                    );
                  },
                  child: const Text('预览清单'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('预览清单'));
      await tester.pumpAndSettle();

      expect(find.text('导入清单确认'), findsOneWidget);
      expect(find.text('我的小说文件夹'), findsOneWidget);
      expect(find.text('共嗅探 3 个文件 · 2 本待导入 · 1 本已在书架'), findsOneWidget);

      // Uncheck token 1 (`new_one.txt`) and confirm only token 2 (`new_two.txt`).
      await tester.tap(find.text('new_one.txt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认导入 (1)'));
      await tester.pumpAndSettle();

      expect(confirmed, isNotNull);
      expect(confirmed!.map((e) => e.token).toList(), [2]);

      final stagedTokens = <int>[];
      final summary = await library.importAndroidEntries(
        entries: confirmed!,
        stageBatch: (tokens) async {
          stagedTokens.addAll(tokens);
          final copy = File(p.join(srcDir.path, 'staged_new_two.txt'));
          newFile2.copySync(copy.path);
          return [
            AndroidStagedFile(
              token: 2,
              name: 'new_two.txt',
              size: copy.lengthSync(),
              path: copy.path,
            ),
          ];
        },
      );

      expect(stagedTokens, [2]);
      expect(summary.added, hasLength(1));
      expect(library.books, hasLength(2));
    },
  );

  testWidgets(
    'ImportManifestPage handles 5000 sniffed entries smoothly on mobile viewport',
    (tester) async {
      final entries = List<ImportManifestEntry>.generate(5000, (i) {
        final isEpub = i % 5 == 0;
        final isDup = i < 500;
        return ImportManifestEntry(
          name: 'novel_${i.toString().padLeft(4, '0')}.${isEpub ? 'epub' : 'txt'}',
          size: 4096 + i,
          path: '/tmp/folder/sub_${i % 20}/novel_$i',
          relativeDir: '分卷_${i % 20}',
          isDuplicate: isDup,
        );
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      List<ImportManifestEntry>? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    result = await Navigator.of(context).push<List<ImportManifestEntry>>(
                      MaterialPageRoute<List<ImportManifestEntry>>(
                        builder: (_) => ImportManifestPage(
                          sourceLabel: '五千卷合集',
                          entries: entries,
                        ),
                      ),
                    );
                  },
                  child: const Text('打开清单'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开清单'));
      await tester.pumpAndSettle();

      expect(
        find.text('共嗅探 5,000 个文件 · 4,500 本待导入 · 500 本已在书架'),
        findsOneWidget,
      );
      expect(find.text('确认导入 (4,500)'), findsOneWidget);

      // Filter to EPUB format and verify responsive update.
      final epubPill = find.textContaining('EPUB · 1,000');
      await tester.ensureVisible(epubPill);
      await tester.tap(epubPill);
      await tester.pumpAndSettle();
      expect(find.text('全选当前 (900)'), findsNothing);
      expect(find.text('取消当前'), findsOneWidget);

      // Toggle off the 900 visible EPUB entries (leaving 3,600 TXT entries selected).
      await tester.tap(find.text('取消当前'));
      await tester.pumpAndSettle();
      expect(find.text('确认导入 (3,600)'), findsOneWidget);

      // Confirm and verify exact count returned.
      await tester.tap(find.text('确认导入 (3,600)'));
      await tester.pumpAndSettle();
      expect(result, hasLength(3600));
    },
  );

  testWidgets(
    'ImportManifestPage detects intra-folder duplicates across subfolders cleanly',
    (tester) async {
      final root = Directory.systemTemp.createTempSync('shijuan_intra_dup_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
      });

      final dirA = Directory(p.join(root.path, '卷一'))..createSync();
      final dirB = Directory(p.join(root.path, '备份'))..createSync();
      File(p.join(dirA.path, '剑来.txt')).writeAsStringSync('第一章 惊蛰\n内容');
      File(p.join(dirB.path, '剑来.txt')).writeAsStringSync('第一章 惊蛰\n内容');
      File(p.join(dirB.path, '雪中.txt')).writeAsStringSync('第一章 北凉\n正文');

      tester.view.physicalSize = const Size(980, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      List<String>? confirmedPaths;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    confirmedPaths = await Navigator.of(context).push<List<String>>(
                      MaterialPageRoute<List<String>>(
                        builder: (_) => FileBrowserPage(
                          initialDirectory: root.path,
                          scanInIsolate: false,
                          knownBookKeys: const <String>{},
                        ),
                      ),
                    );
                  },
                  child: const Text('打开目录'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开目录'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
        if (find.text('导入文件夹').evaluate().isNotEmpty) break;
      }

      await tester.tap(find.text('导入文件夹'));
      await tester.pumpAndSettle();

      expect(
        find.text('共嗅探 3 个文件 · 2 本待导入 · 1 本目录内重复'),
        findsOneWidget,
      );
      expect(find.text('目录内重复'), findsOneWidget);
      expect(find.text('确认导入 (2)'), findsOneWidget);

      await tester.tap(find.text('确认导入 (2)'));
      await tester.pumpAndSettle();
      expect(confirmedPaths, hasLength(2));
    },
  );

  test(
    'LibraryRepository dispose mid-import finishes safely without notifyListeners errors',
    () async {
      final root = Directory.systemTemp.createTempSync('shijuan_dispose_safe_');
      final srcDir = Directory.systemTemp.createTempSync('shijuan_dispose_src_');
      addTearDown(() {
        if (root.existsSync()) root.deleteSync(recursive: true);
        if (srcDir.existsSync()) srcDir.deleteSync(recursive: true);
      });

      final paths = <String>[];
      for (var i = 0; i < 12; i++) {
        final f = File(p.join(srcDir.path, 'dispose_$i.txt'))
          ..writeAsStringSync('第一章\n内容 $i');
        paths.add(f.path);
      }

      final repo = LibraryRepository(root: root, parseInIsolate: true);
      await repo.init();

      final importFuture = repo.importPaths(paths);
      repo.dispose();
      final summary = await importFuture;
      expect(summary.failures, isEmpty);
    },
  );
}
