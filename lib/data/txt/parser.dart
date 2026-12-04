import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../models/chapter.dart';
import '../models/reader_settings.dart';
import 'encoding.dart';
import 'reflower.dart';

class ParsedNovel {
  const ParsedNovel({
    required this.title,
    required this.author,
    required this.encoding,
    required this.content,
    required this.chapters,
    required this.sourceBytes,
  });

  final String title;
  final String author;
  final String encoding;

  /// Normalized body text: one paragraph per line, two full-width spaces of
  /// indentation, no chapter headings, no empty lines.
  final String content;
  final List<Chapter> chapters;
  final int sourceBytes;
}

/// Turns a TXT novel into normalized, reflowed text plus a robust chapter index.
///
/// Supports Chinese (`第12章`, `第十二回`, emoji/bracket-prefixed headings,
/// missing-space recovered titles like `1365一头二臂`, volume+chapter lines),
/// sequential numeric (`001 标题`, `12、标题`, `[12] 标题`, `一、标题`),
/// English (`Chapter 12`, `Part I`), Markdown (`## Title`), and standalone
/// structural headings (`序章`, `楔子`, `番外`, `大结局`, `卷末感言`, etc.).
class TxtParser {
  TxtParser._();

  static const int _maxHeadingLength = 128;
  static const int _maxChapterChars = 20000;

  static ParsedNovel parse(
    Uint8List bytes, {
    required String fileName,
    ParagraphReflowMode reflowMode = ParagraphReflowMode.smart,
  }) {
    final decoded = decodeNovelBytes(bytes);
    final paragraphs = ParagraphReflower.extractParagraphs(
      decoded.text,
      isHeadingLine: looksLikeHeadingCandidate,
      mode: reflowMode,
    );
    return parseParagraphs(
      paragraphs,
      fileName: fileName,
      encoding: decoded.encoding,
      sourceBytes: bytes.length,
    );
  }

  /// Splits already-extracted paragraphs into chapters and emits normalized body
  /// text with `Content` offsets. Shared across TXT, structured formats, and
  /// live book reformatting.
  static ParsedNovel parseParagraphs(
    List<String> paragraphs, {
    required String fileName,
    String encoding = 'UTF-8',
    int sourceBytes = 0,
    String? titleOverride,
    String? authorOverride,
  }) {
    final title = (titleOverride != null && titleOverride.trim().isNotEmpty)
        ? titleOverride.trim()
        : titleFromFileName(fileName);
    final author = (authorOverride != null && authorOverride.trim().isNotEmpty)
        ? authorOverride.trim()
        : _extractAuthor(fileName, paragraphs);

    final headings = _detectHeadings(paragraphs);
    final groups = _groupChapters(paragraphs, headings, title);
    final splitGroups = _splitOversizedGroups(groups);

    final content = StringBuffer();
    final chapters = <Chapter>[];
    for (final group in splitGroups) {
      if (group.body.isEmpty) continue;
      final start = content.length;
      for (final paragraph in group.body) {
        content.write('\u3000\u3000');
        content.write(paragraph);
        content.write('\n');
      }
      final end = content.length;
      if (end <= start) continue;
      chapters.add(Chapter(title: group.title, start: start, end: end));
    }

    if (chapters.isEmpty) {
      return ParsedNovel(
        title: title,
        author: author,
        encoding: encoding,
        content: '',
        chapters: const [],
        sourceBytes: sourceBytes,
      );
    }

    return ParsedNovel(
      title: title,
      author: author,
      encoding: encoding,
      content: content.toString(),
      chapters: chapters,
      sourceBytes: sourceBytes,
    );
  }

  /// Quick predicate exposed for [ParagraphReflower] so chapter headings stay
  /// isolated on their own paragraphs before full sequential scoring runs.
  static bool looksLikeHeadingCandidate(String rawLine) {
    if (!mightStartWithHeading(rawLine)) return false;
    final text = _normalizeHeadingText(rawLine);
    if (text == null) return false;
    if (_isLikelyProseFalseHeading(text)) return false;
    if (_combinedVolumeCnHeading.hasMatch(text)) return true;
    final cnRange = _cnRangeHeading.firstMatch(text);
    if (cnRange != null && _validCnRangeMatch(cnRange)) return true;
    if (_cnHeading.hasMatch(text)) return true;
    final omittedRange = _omittedDiRangeHeading.firstMatch(text);
    if (omittedRange != null && _validOmittedRangeMatch(text, omittedRange)) {
      return true;
    }
    final omittedCn = _omittedDiChapterHeading.firstMatch(text);
    if (omittedCn != null && _validOmittedDiHeading(text, omittedCn.group(3))) {
      return true;
    }
    final omittedOther = _omittedDiOtherHeading.firstMatch(text);
    if (omittedOther != null &&
        _validOmittedDiHeading(text, omittedOther.group(3))) {
      return true;
    }
    if (_specialHeading.hasMatch(text) && text.length <= 28) return true;
    if (_englishHeading.hasMatch(text)) return true;
    if (_markdownHeading.hasMatch(rawLine.trim())) return true;
    if (_hyphenNumericHeading.hasMatch(text)) return true;
    if (_numericBracketHeading.hasMatch(text)) return true;
    if (_numericSpace.hasMatch(text) || _numericDot.hasMatch(text)) return true;
    if (_suffixNumberedHeading.hasMatch(text)) return true;
    if (RegExp(r'^0?\d{1,4}$').hasMatch(text)) return true;
    // Allow missing-space numeric candidate like `1365一头二臂` when short.
    return RegExp(
      r'^\d{1,5}(?![点年月日时分秒元块米斤克两吨号楼层倍岁%％\d])[^\s，。！？\n]{1,30}$',
    ).hasMatch(text);
  }

  /// O(1) prefix screen that rejects ordinary CJK body lines in nanoseconds
  /// before any regex or string trimming work happens.
  static bool mightStartWithHeading(String rawLine) {
    final len = rawLine.length;
    if (len == 0 || len > _maxHeadingLength + 32) return false;
    var i = 0;
    while (i < len) {
      final u = rawLine.codeUnitAt(i);
      if (u != 0x20 && u != 0x09 && u != 0x3000) break;
      i++;
    }
    if (i >= len) return false;
    var end = len - 1;
    while (end > i) {
      final u = rawLine.codeUnitAt(end);
      if (u != 0x20 && u != 0x09 && u != 0x3000) break;
      end--;
    }
    if (end - i + 1 > _maxHeadingLength) return false;
    final first = rawLine.codeUnitAt(i);
    // Speech quotes never start a chapter heading.
    if (first == 0x201C || // “
        first == 0x2018 || // ‘
        first == 0x300C || // 「
        first == 0x300E || // 『
        first == 0x0022 || // "
        first == 0x0027) {
      return false;
    }
    // Ordinary CJK ideographs outside heading starters cannot start a heading,
    // unless the short line ends with a parenthesized chapter index like `初遇（1）`.
    if (first >= 0x4E00 && first <= 0x9FFF) {
      const starters =
          '第序楔前引内作尾终后番大结外完上卷正零一二两兩三四五六七八九十百千万萬'
          '壹贰貳叁參肆伍陆陸柒捌玖拾佰仟廿卄卅卌间間幕最特文人设設小跋篇';
      if (starters.contains(rawLine[i])) return true;
      final tail = rawLine.codeUnitAt(end);
      return (tail == 0x0029 || tail == 0xFF09) && (end - i + 1) <= 44;
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // Heading patterns & detection
  // ---------------------------------------------------------------------------

  static const String _cnNumChars =
      '0-9〇零一二两兩三四五六七八九十百千万萬'
      '壹贰貳叁參肆伍陆陸柒捌玖拾佰仟廿卄卅卌';
  static const String _unitChars = '章节節回卷巻部集话話篇幕册冊辑輯季';

  static final RegExp _combinedVolumeCnHeading = RegExp(
    '^(?:第\\s*[$_cnNumChars]{1,8}\\s*[卷巻部集篇]|卷\\s*[$_cnNumChars]{1,6})'
    '\\s+(第\\s*[$_cnNumChars]{1,12}\\s*[章节節回话話篇幕](?:[\\s、.．:：·\\-—_]?\\s*.*)?)\$',
  );
  static final RegExp _cnRangeHeading = RegExp(
    '^第\\s*([$_cnNumChars]{1,12})\\s*(?:[-—－~～至到]+)\\s*'
    '第?\\s*([$_cnNumChars]{1,12})\\s*([$_unitChars])'
    '(?:\\s*[、.．:：·\\-—_]?\\s*(.*))?\$',
  );
  static final RegExp _cnHeading = RegExp(
    '^第\\s*([$_cnNumChars]{1,12})\\s*([$_unitChars])'
    '(?:\\s*[、.．:：·\\-—_]?\\s*(.*))?\$',
  );
  // Matches `01-10章`, `1~10回 标题` where leading `第` is omitted on a range.
  static final RegExp _omittedDiRangeHeading = RegExp(
    r'^(\d{1,5})\s*(?:[-—－~～至到]+)\s*(\d{1,5})\s*([章节節回卷巻集话話篇])(?:\s*[、.．:：·\-—_]?\s*(.*))?$',
  );
  // Matches `01章`, `01章 标题`, `12章：标题` where leading `第` is omitted.
  static final RegExp _omittedDiChapterHeading = RegExp(
    r'^(\d{1,5})\s*(章)(?:\s*[、.．:：·\-—_]?\s*(.*))?$',
  );
  // Matches omitted-`第` `01回 标题`, `01节 标题`, `01话`, etc. when sequential.
  static final RegExp _omittedDiOtherHeading = RegExp(
    r'^(\d{1,5})\s*([节節回卷巻集话話篇])(?:\s*[、.．:：·\-—_]?\s*(.*))?$',
  );
  static final RegExp _bareNumericHeading = RegExp(r'^(\d{1,4})$');
  static final RegExp _hyphenNumericHeading =
      RegExp(r'^(\d{1,3})-(\d{1,4})\s+(\S.*)$');
  static final RegExp _suffixNumberedHeading = RegExp(
    '^([^\\s，。！？；："\'「」『』]{1,36})\\s*[（(]([0-9]{1,4}|[$_cnNumChars]{1,6})[)）]\$',
  );
  static final RegExp _omittedDiProseStart = RegExp(
    r'^(?:之后|以后|之前|以前|左右|上下|以上|以下|多字|万字|千字|百字|里|中|内|外|的|了|才|就|都|也|还|只|没|没有|程|法|鱼|句|目|节|合|生|熟|头|家|想|电池|课|车厢|比赛|训练)',
  );
  static final RegExp _numericSpace = RegExp(r'^(\d{1,5})\s+(\S.*)$');
  static final RegExp _numericDot =
      RegExp(r'^(\d{1,5})[、.．:：·\-—]\s*(\S.*)$');
  static final RegExp _numericBracketHeading =
      RegExp(r'^[【\[（(](\d{1,5})[\]】)）][\s、.．:：·\-—]*(\S.*)$');
  static final RegExp _cnEnumHeading = RegExp(
    '^([$_cnNumChars]{1,6})[、.．]\\s*(\\S.*)\$',
  );
  static final RegExp _englishHeading = RegExp(
    r'^(?:Chapter|Chap\.?|Ch\.?|Part|Book|Volume|Vol\.?|Act|Scene)\s+'
    r'(\d{1,5}|[IVXLC]{1,8}|One|Two|Three|Four|Five|Six|Seven|Eight|Nine|Ten|'
    r'Eleven|Twelve|Thirteen|Fourteen|Fifteen|Sixteen|Seventeen|Eighteen|Nineteen|Twenty|'
    r'First|Second|Third|Fourth|Fifth|Sixth|Seventh|Eighth|Ninth|Tenth)'
    r'\b[\s.．:：\-—]*(.*)$',
    caseSensitive: false,
  );
  static final RegExp _markdownHeading = RegExp(r'^#{1,4}\s+(\S.*)$');
  static final RegExp _specialHeading = RegExp(
    '^(序章|序言|序幕|序曲|楔子|前言|引子|文案|内容简介|作品简介|作品相关|人物设定|设定集|尾声|终章|最终章|最終章|最终话|最終話|终幕|終幕|后记|跋|后传|前传|间章|間章|幕间|幕間|小剧场|特别篇|特別篇|正文(?:卷|篇)?(?!完|结|结束)|'
    '番外(?:篇)?(?:[$_cnNumChars]{1,4})?|'
    '大结局|结局|外传|终篇|完本感言|上架感言|卷末感言(?:[+＋]\\S*)?|'
    'Prologue|Epilogue|Interlude|Intermission|Preface|Afterword|Foreword|'
    '卷[$_cnNumChars]{1,4})(?:[\\s：:·\\-—].*)?\$',
    caseSensitive: false,
  );

  static final RegExp _proseCollocation = RegExp(
    '^第[$_cnNumChars]{1,6}(?:'
    '节(?:课|车厢|比赛|训练|体育|音乐|物理|数学|语文|英语|电池|干电池|车|目|奏|拍|日|省|约)'
    '|回(?:合|头|来|去|家|想|事|答|应|生|熟)'
    '|部(?:门|队|分|手机|电影|电视|车|电梯|曲|下|属|赛|游)'
    '|集(?:合|和|团|中|市|结|体|会)'
    '|篇(?:张|幅|章|目)'
    '|章(?:程|法|鱼|句)'
    '|话(?:说|题|语|音)'
    '|季(?:节|度|风)'
    '|幕后'
    ')',
  );

  static List<_Heading> _detectHeadings(List<String> paragraphs) {
    final cn = <_Heading>[];
    final omittedOther = <_Heading>[];
    final numericSpace = <_Heading>[];
    final numericDot = <_Heading>[];
    final numericBracket = <_Heading>[];
    final hyphenNumeric = <_Heading>[];
    final bareNumeric = <_Heading>[];
    final cnEnum = <_Heading>[];
    final suffixNumbered = <_Heading>[];
    final english = <_Heading>[];
    final markdown = <_Heading>[];
    final specials = <_Heading>[];

    for (var index = 0; index < paragraphs.length; index++) {
      final raw = paragraphs[index];
      if (!mightStartWithHeading(raw)) continue;
      final text = _normalizeHeadingText(raw);
      if (text == null || _isLikelyProseFalseHeading(text)) continue;

      final combinedMatch = _combinedVolumeCnHeading.firstMatch(text);
      if (combinedMatch != null) {
        final inner = _cnHeading.firstMatch(combinedMatch.group(1) ?? '');
        if (inner != null) {
          cn.add(
            _Heading(
              index,
              text,
              number: _parseFlexibleNumber(inner.group(1) ?? ''),
              unit: inner.group(2) ?? '',
              style: _HeadingStyle.cn,
            ),
          );
          continue;
        }
      }

      final cnRangeMatch = _cnRangeHeading.firstMatch(text);
      if (cnRangeMatch != null && _validCnRangeMatch(cnRangeMatch)) {
        final startNum = _parseFlexibleNumber(cnRangeMatch.group(1) ?? '');
        final endNum = _parseFlexibleNumber(cnRangeMatch.group(2) ?? '');
        cn.add(
          _Heading(
            index,
            text,
            number: startNum,
            endNumber: endNum,
            unit: cnRangeMatch.group(3) ?? '',
            style: _HeadingStyle.cn,
          ),
        );
        continue;
      }

      final cnMatch = _cnHeading.firstMatch(text);
      if (cnMatch != null) {
        final unit = cnMatch.group(2) ?? '';
        final startNum = _parseFlexibleNumber(cnMatch.group(1) ?? '');
        final endNum =
            _extractTrailingRangeEnd(startNum, unit, cnMatch.group(3));
        cn.add(
          _Heading(
            index,
            text,
            number: startNum,
            endNumber: endNum,
            unit: unit,
            style: _HeadingStyle.cn,
          ),
        );
        continue;
      }

      final omittedRangeMatch = _omittedDiRangeHeading.firstMatch(text);
      if (omittedRangeMatch != null &&
          _validOmittedRangeMatch(text, omittedRangeMatch)) {
        final startNum = int.tryParse(omittedRangeMatch.group(1) ?? '');
        final endNum = int.tryParse(omittedRangeMatch.group(2) ?? '');
        final unit = omittedRangeMatch.group(3) ?? '';
        final target = unit == '章' ? cn : omittedOther;
        target.add(
          _Heading(
            index,
            text,
            number: startNum,
            endNumber: endNum,
            unit: unit,
            style: unit == '章' ? _HeadingStyle.cn : _HeadingStyle.numeric,
          ),
        );
        continue;
      }

      final omittedCnMatch = _omittedDiChapterHeading.firstMatch(text);
      if (omittedCnMatch != null &&
          _validOmittedDiHeading(text, omittedCnMatch.group(3))) {
        cn.add(
          _Heading(
            index,
            text,
            number: int.tryParse(omittedCnMatch.group(1) ?? ''),
            unit: '章',
            style: _HeadingStyle.cn,
          ),
        );
        continue;
      }

      final omittedOtherMatch = _omittedDiOtherHeading.firstMatch(text);
      if (omittedOtherMatch != null &&
          _validOmittedDiHeading(text, omittedOtherMatch.group(3))) {
        omittedOther.add(
          _Heading(
            index,
            text,
            number: int.tryParse(omittedOtherMatch.group(1) ?? ''),
            unit: omittedOtherMatch.group(2) ?? '',
            style: _HeadingStyle.numeric,
          ),
        );
        continue;
      }

      final bareMatch = _bareNumericHeading.firstMatch(text);
      if (bareMatch != null) {
        final numVal = int.tryParse(bareMatch.group(1) ?? '');
        if (numVal != null) {
          bareNumeric.add(
            _Heading(index, text, number: numVal, style: _HeadingStyle.numeric),
          );
          continue;
        }
      }

      final hyphenMatch = _hyphenNumericHeading.firstMatch(text);
      if (hyphenMatch != null) {
        final vol = int.tryParse(hyphenMatch.group(1) ?? '');
        final chap = int.tryParse(hyphenMatch.group(2) ?? '');
        final rest = hyphenMatch.group(3) ?? '';
        if (vol != null &&
            chap != null &&
            !RegExp(r'^(?:分钟|秒|小时|天|日|月|年|个|人|名|次|米|万|元|倍|岁|%％)').hasMatch(rest) &&
            _validNumericTitle(text, rest)) {
          hyphenNumeric.add(
            _Heading(
              index,
              text,
              number: vol * 1000 + chap,
              style: _HeadingStyle.numeric,
            ),
          );
          continue;
        }
      }

      final specialMatch = _specialHeading.firstMatch(text);
      if (specialMatch != null && text.length <= 28) {
        // Standalone `正文` only matches without trailing prose clauses.
        if (text.startsWith('正文') &&
            text.length > 4 &&
            !RegExp(r'^正文\s*[卷篇：:·\-—]').hasMatch(text)) {
          // Prose like `正文如下` falls through instead of matching.
        } else {
          specials.add(_Heading(index, text, style: _HeadingStyle.special));
          continue;
        }
      }

      final bracketMatch = _numericBracketHeading.firstMatch(text);
      if (bracketMatch != null) {
        final numVal = int.tryParse(bracketMatch.group(1) ?? '');
        if (numVal != null && _validNumericTitle(text, bracketMatch.group(2))) {
          numericBracket.add(
            _Heading(index, text, number: numVal, style: _HeadingStyle.numeric),
          );
          continue;
        }
      }

      final spaceMatch = _numericSpace.firstMatch(text);
      if (spaceMatch != null) {
        final numVal = int.tryParse(spaceMatch.group(1) ?? '');
        if (numVal != null && _validNumericTitle(text, spaceMatch.group(2))) {
          numericSpace.add(
            _Heading(index, text, number: numVal, style: _HeadingStyle.numeric),
          );
          continue;
        }
      }

      final dotMatch = _numericDot.firstMatch(text);
      if (dotMatch != null) {
        final numVal = int.tryParse(dotMatch.group(1) ?? '');
        final rest = dotMatch.group(2) ?? '';
        if (numVal != null &&
            !RegExp(r'^\d').hasMatch(rest) &&
            _validNumericTitle(text, rest)) {
          numericDot.add(
            _Heading(index, text, number: numVal, style: _HeadingStyle.numeric),
          );
          continue;
        }
      }

      final enumMatch = _cnEnumHeading.firstMatch(text);
      if (enumMatch != null) {
        final numVal = _parseFlexibleNumber(enumMatch.group(1) ?? '');
        if (numVal != null && _validNumericTitle(text, enumMatch.group(2))) {
          cnEnum.add(
            _Heading(index, text, number: numVal, style: _HeadingStyle.numeric),
          );
          continue;
        }
      }

      final englishMatch = _englishHeading.firstMatch(text);
      if (englishMatch != null) {
        english.add(
          _Heading(
            index,
            text,
            number: _parseFlexibleNumber(englishMatch.group(1) ?? ''),
            style: _HeadingStyle.english,
          ),
        );
        continue;
      }

      final suffixMatch = _suffixNumberedHeading.firstMatch(text);
      if (suffixMatch != null) {
        final numVal = _parseFlexibleNumber(suffixMatch.group(2) ?? '');
        if (numVal != null) {
          suffixNumbered.add(
            _Heading(index, text, number: numVal, style: _HeadingStyle.numeric),
          );
          continue;
        }
      }

      final markdownMatch = _markdownHeading.firstMatch(raw.trim());
      if (markdownMatch != null) {
        final title = _cleanTitle(markdownMatch.group(1) ?? text);
        if (title.isNotEmpty) {
          markdown.add(_Heading(index, title, style: _HeadingStyle.markdown));
        }
      }
    }

    // Separate pure volume dividers (`卷`/`巻`) from main chapters so
    // `第一卷 ... + 001..300` keeps all chapters while retaining volume headers.
    final volumeHeadings = <_Heading>[
      for (final h in cn)
        if (h.unit == '卷' || h.unit == '巻') h,
    ];
    final cnNonVolume = <_Heading>[
      for (final h in cn)
        if (h.unit != '卷' && h.unit != '巻') h,
    ];
    final filteredCn = _filterNoiseUnitsInCnHeadings(cnNonVolume);

    final candidates = <_ScoredRule>[];
    void consider(
      List<_Heading> list, {
      required double weight,
      required bool requireSequence,
      bool recoverNumericGaps = false,
      bool requireSubstantial = false,
    }) {
      var active = list;
      var recoveredGaps = false;
      if (recoverNumericGaps &&
          active.length >= 2 &&
          (_looksSequential(active) ||
              _trySequentialWithGapRecovery(paragraphs, active))) {
        active = _recoverSequenceGaps(paragraphs, active, numericOnly: true);
        recoveredGaps = true;
      }
      if (active.isEmpty) return;
      if (requireSequence && !_looksSequential(active)) return;
      if (requireSubstantial &&
          !_hasSubstantialBodiesBetween(paragraphs, active)) {
        return;
      }
      final score = _scoreRule(paragraphs, active, baseWeight: weight);
      if (score <= 0) return;
      candidates.add(
        _ScoredRule(
          items: active,
          score: score,
          allowGapRecovery: !recoveredGaps && active.length >= 3,
          numericOnlyGap: recoverNumericGaps,
        ),
      );
    }

    consider(filteredCn, weight: 1.45, requireSequence: false);
    consider(
      omittedOther,
      weight: 1.15,
      requireSequence: true,
      recoverNumericGaps: false,
    );
    consider(
      numericSpace,
      weight: 1.25,
      requireSequence: true,
      recoverNumericGaps: true,
    );
    consider(
      numericDot,
      weight: 1.18,
      requireSequence: true,
      recoverNumericGaps: true,
    );
    consider(
      numericBracket,
      weight: 1.12,
      requireSequence: true,
      recoverNumericGaps: true,
    );
    consider(hyphenNumeric, weight: 1.14, requireSequence: true);
    consider(cnEnum, weight: 1.05, requireSequence: true);
    consider(english, weight: 1.32, requireSequence: false);
    consider(suffixNumbered, weight: 0.96, requireSequence: true);
    consider(
      bareNumeric,
      weight: 0.85,
      requireSequence: true,
      requireSubstantial: true,
    );
    if (volumeHeadings.length >= 2) {
      consider(volumeHeadings, weight: 0.82, requireSequence: false);
    }
    if (specials.length >= 2) {
      consider(specials, weight: 0.78, requireSequence: false);
    }
    if (markdown.length >= 2) {
      consider(markdown, weight: 0.92, requireSequence: false);
    }

    if (candidates.isEmpty) return const [];
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final winner = candidates.first;

    final recovered = winner.allowGapRecovery
        ? _recoverSequenceGaps(
            paragraphs,
            winner.items,
            numericOnly: winner.numericOnlyGap,
          )
        : winner.items;

    final merged = <int, _Heading>{};
    for (final heading in recovered) {
      merged.putIfAbsent(heading.paragraphIndex, () => heading);
    }
    for (final heading in volumeHeadings) {
      merged.putIfAbsent(heading.paragraphIndex, () => heading);
    }
    for (final heading in specials) {
      merged.putIfAbsent(heading.paragraphIndex, () => heading);
    }

    final sorted = merged.values.toList()
      ..sort((a, b) => a.paragraphIndex.compareTo(b.paragraphIndex));
    return _deduplicateAdjacentHeadings(paragraphs, sorted);
  }

  static double _scoreRule(
    List<String> paragraphs,
    List<_Heading> items, {
    required double baseWeight,
  }) {
    if (items.isEmpty) return 0;
    var nonEmptySections = 0;
    var tinySections = 0;
    for (var i = 0; i < items.length; i++) {
      final start = items[i].paragraphIndex + 1;
      final end =
          i + 1 < items.length ? items[i + 1].paragraphIndex : paragraphs.length;
      if (end <= start) continue;
      var chars = 0;
      for (var k = start; k < end; k++) {
        chars += paragraphs[k].length;
      }
      if (chars > 0) nonEmptySections++;
      if (chars < 15 && items.length >= 4) tinySections++;
    }
    if (nonEmptySections == 0) return 0;
    final effective = nonEmptySections - tinySections * 0.4;
    if (effective <= 0) return 0;
    final seqMultiplier = _looksSequential(items) ? 1.35 : 1.0;
    return effective * baseWeight * seqMultiplier;
  }

  /// Drops rare stray `第X节`/`第X幕`/`第X回`/`第X部` prose sentences inside books
  /// that overwhelmingly use `第X章` (or the dominant unit), while keeping `卷`.
  static List<_Heading> _filterNoiseUnitsInCnHeadings(List<_Heading> items) {
    if (items.length < 5) return items;
    final unitCounts = <String, int>{};
    for (final item in items) {
      if (item.unit.isNotEmpty && item.unit != '卷') {
        unitCounts[item.unit] = (unitCounts[item.unit] ?? 0) + 1;
      }
    }
    if (unitCounts.isEmpty) return items;
    final topEntry =
        unitCounts.entries.reduce((a, b) => a.value >= b.value ? a : b);
    if (topEntry.value < 5) return items;
    final dominant = topEntry.key;

    return [
      for (final item in items)
        if (item.unit == dominant ||
            item.unit == '卷' ||
            (unitCounts[item.unit] ?? 0) >= 3 ||
            (!item.title.contains('，') && item.title.length <= 20))
          item,
    ];
  }

  /// Recovers headings missed due to missing spaces (`1365一头二臂`) or minor
  /// formatting quirks when neighbouring chapter numbers form a sequence gap.
  static List<_Heading> _recoverSequenceGaps(
    List<String> paragraphs,
    List<_Heading> base, {
    required bool numericOnly,
  }) {
    final numbered = <_Heading>[
      for (final h in base)
        if (h.number != null && h.unit != '卷') h,
    ];
    if (numbered.length < 2) return base;

    final added = <_Heading>[];

    void scanRange(int startPara, int endPara, int minNum, int maxNum) {
      if (maxNum < minNum || maxNum - minNum > 20 || startPara > endPara) return;
      var floorNum = minNum;
      for (var pIdx = startPara; pIdx <= endPara; pIdx++) {
        final cand = _normalizeHeadingText(paragraphs[pIdx]);
        if (cand == null ||
            cand.length > _maxHeadingLength ||
            _isLikelyProseFalseHeading(cand)) {
          continue;
        }
        final parsed = _matchGapCandidate(
          cand,
          minNum: floorNum,
          maxNum: maxNum,
          numericOnly: numericOnly,
        );
        if (parsed != null) {
          added.add(
            _Heading(
              pIdx,
              cand,
              number: parsed,
              style: numericOnly ? _HeadingStyle.numeric : _HeadingStyle.cn,
            ),
          );
          floorNum = parsed + 1;
          if (floorNum > maxNum) break;
        }
      }
    }

    for (var i = 0; i + 1 < numbered.length; i++) {
      final a = numbered[i];
      final b = numbered[i + 1];
      final expectedNext = (a.endNumber ?? a.number!) + 1;
      if (b.number! > expectedNext) {
        scanRange(
          a.paragraphIndex + 1,
          b.paragraphIndex - 1,
          expectedNext,
          b.number! - 1,
        );
      }
    }

    // Also check immediately after the last numbered chapter in case the final
    // chapter missed its separator space (e.g. `374大结局`).
    final last = numbered.last;
    final afterLast = (last.endNumber ?? last.number!) + 1;
    scanRange(
      last.paragraphIndex + 1,
      paragraphs.length - 1,
      afterLast,
      afterLast + 1,
    );

    if (added.isEmpty) return base;
    return <_Heading>[...base, ...added]
      ..sort((a, b) => a.paragraphIndex.compareTo(b.paragraphIndex));
  }

  /// Checks whether recovering a small missing gap (e.g., `1364 ...`, `1365xx`,
  /// `1366 ...`) yields a valid >=3-heading sequential sequence when Pass 1 only
  /// captured 2 headings around the gap.
  static bool _trySequentialWithGapRecovery(
    List<String> paragraphs,
    List<_Heading> candidates,
  ) {
    if (candidates.length != 2) return false;
    final recovered = _recoverSequenceGaps(
      paragraphs,
      candidates,
      numericOnly: true,
    );
    return recovered.length >= 3 && _looksSequential(recovered);
  }

  static int? _matchGapCandidate(
    String cand, {
    required int minNum,
    required int maxNum,
    required bool numericOnly,
  }) {
    final m = RegExp(
      numericOnly
          ? r'^(\d{1,5})([^\d\s点年月日时分秒元块米斤克两吨号楼层倍岁%％].{0,115})$'
          : r'^(?:第\s*)?(\d{1,5})\s*(?:[章节回])?\s*([^\d\s点年月日时分秒元块米斤克两吨号楼层倍岁%％].{0,115})$',
    ).firstMatch(cand);
    if (m == null) return null;
    final numVal = int.tryParse(m.group(1) ?? '');
    if (numVal == null || numVal < minNum || numVal > maxNum) return null;
    final rest = (m.group(2) ?? '').trim();
    if (rest.isEmpty || rest.length > 118) return null;
    // Reject obvious narrative sentences masquerading as numbered lines.
    if (rest.contains('，') && rest.contains('。') && rest.length > 20) {
      return null;
    }
    return numVal;
  }

  /// Collapses consecutive duplicate headings (e.g. `第1309章 暗号标识` followed by
  /// `第1309章暗号标识` with 0–1 tiny noise lines in between).
  static List<_Heading> _deduplicateAdjacentHeadings(
    List<String> paragraphs,
    List<_Heading> sorted,
  ) {
    if (sorted.length < 2) return sorted;
    final result = <_Heading>[sorted.first];

    for (var i = 1; i < sorted.length; i++) {
      final prev = result.last;
      final cur = sorted[i];
      if (cur.paragraphIndex == prev.paragraphIndex) continue;

      final sameCanonical =
          _canonicalHeadingKey(prev.title) == _canonicalHeadingKey(cur.title);
      final sameNum = prev.number != null &&
          prev.number == cur.number &&
          prev.endNumber == cur.endNumber &&
          prev.unit == cur.unit &&
          cur.paragraphIndex - prev.paragraphIndex <= 3;

      var charsBetween = 0;
      for (var k = prev.paragraphIndex + 1; k < cur.paragraphIndex; k++) {
        charsBetween += paragraphs[k].length;
      }

      if ((sameCanonical && charsBetween <= 80) ||
          (sameNum && charsBetween <= 30)) {
        // Prefer the title with cleaner spacing (usually the first heading).
        if (cur.title.contains(' ') && !prev.title.contains(' ')) {
          result[result.length - 1] = _Heading(
            cur.paragraphIndex,
            cur.title,
            number: cur.number,
            unit: cur.unit,
            style: cur.style,
          );
        }
        continue;
      }
      result.add(cur);
    }
    return result;
  }

  static bool _looksSequential(List<_Heading> items) {
    final numbers = <int>[
      for (final h in items)
        if (h.number != null) h.number!,
    ];
    if (numbers.length < 3) return false;
    var exactConsecutive = 0;
    var gentleAscending = 0;
    for (var i = 1; i < numbers.length; i++) {
      final diff = numbers[i] - numbers[i - 1];
      if (diff == 1) exactConsecutive++;
      if (diff >= 1 && diff <= 4) gentleAscending++;
    }
    final exactRatio = exactConsecutive / (numbers.length - 1);
    final gentleRatio = gentleAscending / (numbers.length - 1);
    final span = numbers.last - numbers.first;
    return span >= 2 && (exactRatio >= 0.6 || (gentleRatio >= 0.7 && exactRatio >= 0.4));
  }

  static bool _validOmittedDiHeading(String full, String? rest) {
    final trimmed = (rest ?? '').trim();
    if (trimmed.isEmpty) return true;
    if (_omittedDiProseStart.hasMatch(trimmed)) return false;
    if (full.length > 42 &&
        ((trimmed.contains('，') && trimmed.contains('。')) ||
            trimmed.endsWith('。'))) {
      return false;
    }
    return true;
  }

  static bool _hasSubstantialBodiesBetween(
    List<String> paragraphs,
    List<_Heading> items,
  ) {
    if (items.length < 3) return false;
    var nonEmptySections = 0;
    var totalBodyChars = 0;
    for (var i = 0; i < items.length; i++) {
      final start = items[i].paragraphIndex + 1;
      final end =
          i + 1 < items.length ? items[i + 1].paragraphIndex : paragraphs.length;
      if (end <= start) continue;
      nonEmptySections++;
      for (var k = start; k < end; k++) {
        totalBodyChars += paragraphs[k].length;
      }
    }
    return nonEmptySections >= 3 && (totalBodyChars / nonEmptySections) >= 40;
  }

  static bool _validNumericTitle(String full, String? rest) {
    if (rest == null) return false;
    final trimmed = rest.trim();
    if (trimmed.isEmpty) return false;
    if (full.length > 42 &&
        ((trimmed.contains('，') && trimmed.contains('。')) ||
            trimmed.endsWith('。'))) {
      return false;
    }
    return true;
  }

  static bool _isLikelyProseFalseHeading(String text) {
    if (ParagraphReflower.startsWithSpeechQuote(text)) return true;
    if (_proseCollocation.hasMatch(text)) return true;
    // Long lines containing commas and ending in a full stop are prose,
    // unless they follow explicit `第X章` / `Chapter X` syntax. Short chapter
    // titles like `422 请确认收获地址，亲。` (<= 28 chars) must remain valid.
    if (text.length > 28 &&
        text.contains('，') &&
        text.endsWith('。') &&
        !_cnHeading.hasMatch(text) &&
        !_englishHeading.hasMatch(text)) {
      return true;
    }
    return false;
  }

  static bool _validCnRangeMatch(RegExpMatch match) {
    final start = _parseFlexibleNumber(match.group(1) ?? '');
    final end = _parseFlexibleNumber(match.group(2) ?? '');
    return start != null && end != null && end > start && end - start <= 100;
  }

  static bool _validOmittedRangeMatch(String full, RegExpMatch match) {
    final start = int.tryParse(match.group(1) ?? '');
    final end = int.tryParse(match.group(2) ?? '');
    if (start == null || end == null || end <= start || end - start > 100) {
      return false;
    }
    return _validOmittedDiHeading(full, match.group(4));
  }

  static int? _extractTrailingRangeEnd(
    int? startNum,
    String unit,
    String? rest,
  ) {
    if (startNum == null || rest == null || rest.isEmpty) return null;
    final escapedUnit = RegExp.escape(unit);
    final match = RegExp(
      '^(?:[~～至到\\-—－]+\\s*)?'
      '(?:第\\s*([$_cnNumChars]{1,12})\\s*$escapedUnit|'
      '([0-9]{1,5})\\s*$escapedUnit)'
      '(?=\$|[\\s、.．:：·\\-—_（(【\\[])',
    ).firstMatch(rest.trim());
    if (match == null) return null;
    final endVal = _parseFlexibleNumber(match.group(1) ?? match.group(2) ?? '');
    if (endVal == null || endVal <= startNum || endVal - startNum > 100) {
      return null;
    }
    return endVal;
  }

  static bool _isExplicitLongHeadingCandidate(String rawTrimmed, String text) =>
      _combinedVolumeCnHeading.hasMatch(text) ||
      _cnRangeHeading.hasMatch(text) ||
      _cnHeading.hasMatch(text) ||
      _omittedDiRangeHeading.hasMatch(text) ||
      _omittedDiChapterHeading.hasMatch(text) ||
      _omittedDiOtherHeading.hasMatch(text) ||
      _englishHeading.hasMatch(text) ||
      _hyphenNumericHeading.hasMatch(text) ||
      _numericBracketHeading.hasMatch(text) ||
      _numericSpace.hasMatch(text) ||
      _numericDot.hasMatch(text) ||
      _markdownHeading.hasMatch(rawTrimmed);

  static String? _normalizeHeadingText(String raw) {
    final rawTrimmed = raw.trim();
    var text = rawTrimmed;
    if (text.isEmpty || text.length > _maxHeadingLength) return null;
    text = _toAsciiDigits(text);
    text = text.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
    text = text.replaceFirst(
      RegExp(r'^(?:正文|VIP卷|免费卷|公众卷|作品相关|最新章节)\s*[:：·\-—]?\s*'),
      '',
    );
    text = ParagraphReflower.stripLeadingDecorators(text);
    if (text.isEmpty || text.length > _maxHeadingLength) return null;

    // Unwrap matching brackets wrapping an entire `第...` or `01章...` heading.
    text = text.replaceFirstMapped(
      RegExp(
        r'^(?:【((?:第|\d{1,5}\s*[章节回卷])[^】]{0,122})】|'
        r'\[((?:第|\d{1,5}\s*[章节回卷])[^\]]{0,122})\]|'
        r'（((?:第|\d{1,5}\s*[章节回卷])[^）]{0,122})）|'
        r'\(((?:第|\d{1,5}\s*[章节回卷])[^)]{0,122})\))$',
      ),
      (m) => m.group(1) ?? m.group(2) ?? m.group(3) ?? m.group(4) ?? text,
    );

    text = text.replaceAll(RegExp(r'[ \t\u3000]+'), ' ');
    text = text.replaceAll(RegExp(r'[：:·\-—_\s]+$'), '').trim();
    if (text.isEmpty) return null;
    if (text.length > 48 &&
        !_isExplicitLongHeadingCandidate(rawTrimmed, text)) {
      return null;
    }
    return _cleanTitle(text);
  }

  static String _cleanTitle(String input) {
    var text = input.trim();
    text = text.replaceFirst(RegExp(r'^#{1,6}\s*'), '');
    text = text.replaceAll(RegExp(r'[ \t\u3000]+'), ' ');
    text = text.replaceAll(RegExp(r'^\s*[：:·\-—_]+\s*|\s*[：:·\-—_]+\s*$'), '');
    return text.trim();
  }

  static String _canonicalHeadingKey(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'''[\s\u3000"'‘’“”`·、.．:：\-—_【】\[\]（）()]'''), '');

  static String _toAsciiDigits(String text) {
    const fullZero = 0xFF10;
    const fullNine = 0xFF19;
    StringBuffer? buf;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      if (code >= fullZero && code <= fullNine) {
        buf ??= StringBuffer(text.substring(0, i));
        buf.writeCharCode(0x30 + (code - fullZero));
      } else if (buf != null) {
        buf.writeCharCode(code);
      }
    }
    return buf?.toString() ?? text;
  }

  static int? _parseFlexibleNumber(String raw) {
    final normalized = _toAsciiDigits(raw).trim();
    final direct = int.tryParse(normalized);
    if (direct != null) return direct;
    final roman = _parseRomanNumeral(normalized);
    if (roman != null) return roman;
    final engWord = _parseEnglishNumberWord(normalized);
    if (engWord != null) return engWord;
    return _parseChineseNumeral(normalized);
  }

  static int? _parseEnglishNumberWord(String raw) {
    const words = {
      'one': 1,
      'first': 1,
      'two': 2,
      'second': 2,
      'three': 3,
      'third': 3,
      'four': 4,
      'fourth': 4,
      'five': 5,
      'fifth': 5,
      'six': 6,
      'sixth': 6,
      'seven': 7,
      'seventh': 7,
      'eight': 8,
      'eighth': 8,
      'nine': 9,
      'ninth': 9,
      'ten': 10,
      'tenth': 10,
      'eleven': 11,
      'twelve': 12,
      'thirteen': 13,
      'fourteen': 14,
      'fifteen': 15,
      'sixteen': 16,
      'seventeen': 17,
      'eighteen': 18,
      'nineteen': 19,
      'twenty': 20,
    };
    return words[raw.toLowerCase()];
  }

  static int? _parseRomanNumeral(String raw) {
    if (!RegExp(r'^[IVXLC]+$', caseSensitive: false).hasMatch(raw)) return null;
    const values = {'I': 1, 'V': 5, 'X': 10, 'L': 50, 'C': 100};
    final upper = raw.toUpperCase();
    var total = 0;
    for (var i = 0; i < upper.length; i++) {
      final v = values[upper[i]] ?? 0;
      final next = i + 1 < upper.length ? (values[upper[i + 1]] ?? 0) : 0;
      total += v < next ? -v : v;
    }
    return total > 0 ? total : null;
  }

  static int? _parseChineseNumeral(String raw) {
    if (raw.isEmpty) return null;
    const digits = {
      '零': 0,
      '〇': 0,
      '一': 1,
      '壹': 1,
      '二': 2,
      '两': 2,
      '兩': 2,
      '贰': 2,
      '貳': 2,
      '三': 3,
      '叁': 3,
      '參': 3,
      '四': 4,
      '肆': 4,
      '五': 5,
      '伍': 5,
      '六': 6,
      '陆': 6,
      '陸': 6,
      '七': 7,
      '柒': 7,
      '八': 8,
      '捌': 8,
      '九': 9,
      '玖': 9,
    };
    const shorthandTens = {'廿': 20, '卄': 20, '卅': 30, '卌': 40};
    const units = {
      '十': 10,
      '拾': 10,
      '百': 100,
      '佰': 100,
      '千': 1000,
      '仟': 1000,
      '万': 10000,
      '萬': 10000,
    };

    // Pure positional form like `一二三`
    if (raw.length >= 2 &&
        raw.split('').every((c) => digits.containsKey(c))) {
      var val = 0;
      for (final c in raw.split('')) {
        val = val * 10 + digits[c]!;
      }
      return val;
    }

    var total = 0;
    var section = 0;
    var current = 0;
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (digits.containsKey(ch)) {
        current = digits[ch]!;
      } else if (shorthandTens.containsKey(ch)) {
        section += shorthandTens[ch]!;
        current = 0;
      } else if (units.containsKey(ch)) {
        final unit = units[ch]!;
        if (unit == 10000) {
          section = (section + current) * unit;
          total += section;
          section = 0;
          current = 0;
        } else {
          if (current == 0 && unit == 10 && i == 0) current = 1;
          section += current * unit;
          current = 0;
        }
      } else {
        return null;
      }
    }
    return total + section + current;
  }

  // ---------------------------------------------------------------------------
  // Chapter assembly
  // ---------------------------------------------------------------------------

  static List<_ChapterGroup> _groupChapters(
    List<String> paragraphs,
    List<_Heading> headings,
    String bookTitle,
  ) {
    if (paragraphs.isEmpty) return const [];
    if (headings.isEmpty) return _pseudoGroups(paragraphs, bookTitle);

    final groups = <_ChapterGroup>[];
    final firstHeadingIndex = headings.first.paragraphIndex;
    List<String> preface = const [];
    if (firstHeadingIndex > 0) {
      final candidate = paragraphs.sublist(0, firstHeadingIndex);
      final chars = candidate.fold<int>(0, (sum, item) => sum + item.length);
      if (chars >= 120) {
        groups.add(_ChapterGroup('开篇', candidate));
      } else {
        preface = candidate;
      }
    }

    for (var i = 0; i < headings.length; i++) {
      final heading = headings[i];
      final bodyStart = heading.paragraphIndex + 1;
      final bodyEnd = i + 1 < headings.length
          ? headings[i + 1].paragraphIndex
          : paragraphs.length;
      if (bodyStart > bodyEnd) continue;
      final body = paragraphs.sublist(bodyStart, bodyEnd);
      if (i == 0 && preface.isNotEmpty) {
        body.insertAll(0, preface);
      }
      // Remove duplicate chapter title repeated as the very first body line.
      if (body.length > 1 &&
          _canonicalHeadingKey(body.first) == _canonicalHeadingKey(heading.title)) {
        body.removeAt(0);
      }
      if (body.isEmpty) continue;
      groups.add(_ChapterGroup(heading.title, body));
    }

    if (groups.isEmpty) return _pseudoGroups(paragraphs, bookTitle);
    return groups;
  }

  static List<_ChapterGroup> _pseudoGroups(
    List<String> paragraphs,
    String bookTitle,
  ) {
    const target = 8000;
    final chunks = <List<String>>[];
    var current = <String>[];
    var chars = 0;
    for (final paragraph in paragraphs) {
      final pieces = paragraph.length > target * 2
          ? _splitLongParagraph(paragraph, target)
          : <String>[paragraph];
      for (final piece in pieces) {
        if (current.isNotEmpty && chars + piece.length > target) {
          chunks.add(current);
          current = <String>[];
          chars = 0;
        }
        current.add(piece);
        chars += piece.length;
      }
    }
    if (current.isNotEmpty) chunks.add(current);

    if (chunks.length <= 1) {
      return [_ChapterGroup('全文', paragraphs)];
    }
    return [
      for (var i = 0; i < chunks.length; i++)
        _ChapterGroup('第 ${i + 1} 节', chunks[i]),
    ];
  }

  static List<String> _splitLongParagraph(String text, int target) {
    final result = <String>[];
    var start = 0;
    while (start < text.length) {
      var end = (start + target).clamp(0, text.length);
      if (end < text.length) {
        final window = text.substring(start, end);
        final breakAt = _lastSentenceEnd(window);
        if (breakAt > target ~/ 2) end = start + breakAt;
      }
      result.add(text.substring(start, end));
      start = end;
    }
    return result;
  }

  static int _lastSentenceEnd(String text) {
    const enders = '。！？…”';
    for (var i = text.length - 1; i >= 0; i--) {
      if (enders.contains(text[i])) return i + 1;
    }
    return -1;
  }

  static List<_ChapterGroup> _splitOversizedGroups(List<_ChapterGroup> groups) {
    final result = <_ChapterGroup>[];
    for (final group in groups) {
      final total = group.body.fold<int>(0, (sum, item) => sum + item.length);
      if (total <= _maxChapterChars) {
        result.add(group);
        continue;
      }
      var current = <String>[];
      var chars = 0;
      var part = 1;
      void flush() {
        if (current.isEmpty) return;
        final title = part == 1 ? group.title : '${group.title}（续 $part）';
        result.add(_ChapterGroup(title, List<String>.from(current)));
        current = <String>[];
        chars = 0;
        part++;
      }

      for (final paragraph in group.body) {
        final pieces = paragraph.length > 20000
            ? _splitLongParagraph(paragraph, 8000)
            : <String>[paragraph];
        for (final piece in pieces) {
          if (current.isNotEmpty && chars + piece.length > _maxChapterChars) {
            flush();
          }
          current.add(piece);
          chars += piece.length;
        }
      }
      flush();
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // Title / author
  // ---------------------------------------------------------------------------

  static String titleFromFileName(String fileName) {
    var name = p.basenameWithoutExtension(fileName).trim();
    if (name.isEmpty) return '未命名';

    final authorCut = RegExp(r'[\s_\-（(\[【]*作\s*者\s*[:：]').firstMatch(name);
    if (authorCut != null && authorCut.start > 0) {
      name = name.substring(0, authorCut.start);
    }

    final bookMark = RegExp(r'《([^》]{1,80})》').firstMatch(name);
    if (bookMark != null) {
      final inner = _cleanBookName(bookMark.group(1) ?? '');
      if (inner.isNotEmpty) return inner;
    }

    name = name.replaceFirst(
      RegExp(r'^(?:[\s_\-]*[\[【(（][^\]】)）]{0,60}[\]】)）])+'),
      '',
    );
    name = name.replaceAll(
      RegExp(
        r'[\[【(（][^\]】)）]{0,40}(?:完本|全集|全本|校对|精校|精修|无删减|未删节|'
        r'[Tt][Xx][Tt]|下载|www\.|\.com|\.org|\.net)[^\]】)）]{0,10}[\]】)）]',
      ),
      '',
    );
    name = _cleanBookName(name);
    return name.isEmpty ? '未命名' : name;
  }

  static String _cleanBookName(String input) {
    var name = input
        .replaceAll(RegExp(r'[_\u3000]+'), ' ')
        .replaceAll(RegExp(r'^\s*[\-—·]+\s*|\s*[\-—·]+\s*$'), '')
        .trim();
    if (name.length > 60) name = name.substring(0, 60).trim();
    return name;
  }

  static String _extractAuthor(String fileName, List<String> paragraphs) {
    final fileMatch = RegExp(
      r'作\s*者\s*[:：]\s*([^\s，,。；;、_\-/\\|<>()（）\[\]【】]{1,24})',
    ).firstMatch(p.basenameWithoutExtension(fileName));
    if (fileMatch != null) {
      final author = _cleanAuthor(fileMatch.group(1) ?? '');
      if (author.isNotEmpty) return author;
    }

    if (paragraphs.isEmpty) return '';
    final sample = paragraphs.take(32).join('\n');
    final match = RegExp(
      r'作\s*者\s*[:：]\s*([^\s，,。；;、\n\r_\-/\\|<>()（）\[\]【】]{1,24})',
    ).firstMatch(sample);
    if (match == null) return '';
    return _cleanAuthor(match.group(1) ?? '');
  }

  static String _cleanAuthor(String input) {
    var author = input.trim();
    author = author.replaceAll(RegExp(r'(著|的作品)$'), '').trim();
    if (author.length > 24) author = author.substring(0, 24);
    if (author.contains('的话') || author.contains('简介')) return '';
    return author;
  }
}

enum _HeadingStyle { cn, numeric, english, markdown, special }

class _Heading {
  const _Heading(
    this.paragraphIndex,
    this.title, {
    this.number,
    this.endNumber,
    this.unit = '',
    this.style = _HeadingStyle.cn,
  });

  final int paragraphIndex;
  final String title;
  final int? number;
  final int? endNumber;
  final String unit;
  final _HeadingStyle style;
}

class _ChapterGroup {
  _ChapterGroup(this.title, this.body);

  final String title;
  final List<String> body;
}

class _ScoredRule {
  const _ScoredRule({
    required this.items,
    required this.score,
    required this.allowGapRecovery,
    required this.numericOnlyGap,
  });

  final List<_Heading> items;
  final double score;
  final bool allowGapRecovery;
  final bool numericOnlyGap;
}
