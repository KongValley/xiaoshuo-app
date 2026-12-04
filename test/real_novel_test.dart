import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shijuan_reader/data/txt/parser.dart';

/// Integration checks against the real test novels stored in `samples/`.
File? _sampleNovelFile(String fileName) {
  for (final candidate in ['samples/$fileName', fileName]) {
    final file = File(candidate);
    if (file.existsSync()) return file;
  }
  return null;
}

void main() {
  test('parses [sxsy.org]末世第一狠人.txt robustly including gap chapter 1365', () {
    const fileName = '[sxsy.org]末世第一狠人.txt';
    final file = _sampleNovelFile(fileName);
    if (file == null) return;

    final parsed = TxtParser.parse(
      file.readAsBytesSync(),
      fileName: fileName,
    );

    expect(parsed.title, '末世第一狠人');
    expect(parsed.encoding, 'UTF-8');
    expect(parsed.chapters.length, greaterThan(1700));
    expect(parsed.chapters.first.start, 0);
    expect(parsed.chapters.first.title, startsWith('001 '));
    expect(parsed.chapters.any((c) => c.title == '1365一头二臂'), isTrue);
    expect(parsed.chapters.last.title, startsWith('1737 '));
    expect(parsed.content, startsWith('　　月色清净'));
    expect(parsed.content, isNot(contains('001 一切都那么美好')));
    for (final ch in parsed.chapters) {
      expect(ch.length, greaterThanOrEqualTo(200));
    }

    for (var i = 0; i < parsed.chapters.length - 1; i++) {
      expect(parsed.chapters[i].end, parsed.chapters[i + 1].start);
      expect(parsed.chapters[i].end, greaterThan(parsed.chapters[i].start));
    }
    final last = parsed.chapters.last;
    expect(parsed.content.substring(last.start, last.end), isNotEmpty);
  });

  test('cleans watermarks/tags and deduplicates chapters in [sxsy.org]神医相师.txt', () {
    const fileName = '[sxsy.org]神医相师.txt';
    final file = _sampleNovelFile(fileName);
    if (file == null) return;

    final parsed = TxtParser.parse(
      file.readAsBytesSync(),
      fileName: fileName,
    );

    expect(parsed.title, '神医相师');
    expect(parsed.chapters.length, greaterThan(1380));
    expect(parsed.chapters.last.title, '第1396章 大结局');
    expect(
      parsed.content.substring(parsed.chapters.last.start, parsed.chapters.last.end),
      contains('距离诸神黄昏，已是三年光景过去。'),
    );
    expect(parsed.content, isNot(contains('shuoshuo520')));
    expect(parsed.content, isNot(contains('fuckads')));
    expect(parsed.content, isNot(contains('foncolor')));
    expect(parsed.content, isNot(contains('------------')));
    for (final ch in parsed.chapters) {
      expect(ch.length, greaterThanOrEqualTo(200));
    }
  });

  test('reflows comma-broken paragraphs & keeps 373 chapters in 离婚后娶了个大明星', () {
    const fileName = '[sxsy.org]离婚后娶了个大明星 作者：大猫打小猫.txt';
    final file = _sampleNovelFile(fileName);
    if (file == null) return;

    final parsed = TxtParser.parse(
      file.readAsBytesSync(),
      fileName: fileName,
    );

    expect(parsed.title, '离婚后娶了个大明星');
    expect(parsed.author, '大猫打小猫');
    expect(parsed.chapters.length, 373);
    expect(parsed.chapters.any((c) => c.title == '第167章 节目将终'), isTrue);
    expect(parsed.chapters.any((c) => c.title == '第172章 节目定策'), isTrue);
    expect(parsed.content, contains('当天下午，各大网络平台就同步爆出了官方消息'));
    expect(parsed.content, isNot(contains('尚香书苑')));
    expect(parsed.content, isNot(contains('千寻新')));
    expect(parsed.content, isNot(contains('\n　　，，，\n')));
  });

  test('extracts author and emoji-prefixed chapters 113-114 in 从熔炉骑士开始耐力登神', () {
    const fileName = '[sxsy.pw]从熔炉骑士开始耐力登神.txt';
    final file = _sampleNovelFile(fileName);
    if (file == null) return;

    final parsed = TxtParser.parse(
      file.readAsBytesSync(),
      fileName: fileName,
    );

    expect(parsed.title, '从熔炉骑士开始耐力登神');
    expect(parsed.author, '狐说薪语');
    expect(parsed.chapters.any((c) => c.title.startsWith('第113章')), isTrue);
    expect(parsed.chapters.any((c) => c.title.startsWith('第114章')), isTrue);
    expect(parsed.content, isNot(contains('尚香书苑')));
    expect(parsed.content, isNot(contains('千寻新')));
  });
}
