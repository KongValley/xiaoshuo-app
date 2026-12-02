import 'dart:math' as math;

import '../models/reader_settings.dart';

/// Shared line-purification and paragraph-reflow helpers for downloaded web
/// novels across TXT/EPUB/DOCX/PDF parsing and live reader display.
class ParagraphReflower {
  ParagraphReflower._();

  static const String _indentPrefix = '\u3000\u3000';
  static const int _megaParagraphThreshold = 380;
  static const int _targetSplitLength = 220;

  static final RegExp _htmlCommentNoise =
      RegExp(r'<!(?:[-—－–]{1,6})?[^>]{0,120}>');
  static final RegExp _htmlTagNoise = RegExp(
    r'</?(?:font|foncolor|fon|span|div|p|br|b|i|u|em|strong|color|size|'
    r'center|a|img|script|style|noscript)\b[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _danglingPseudoTag = RegExp(r'<[\-—－\s]{1,12}>');

  static final RegExp _trailingWatermark = RegExp(
    r'([。！？…”』」.!?\s]|^)(?:'
    r'[^\s。！？\n]{0,28}(?:免费小说阅读|免费小说|最新章节|小说阅读|请记住本站|本站域名|无弹窗阅读|一秒记住|手机阅读|手机用户请浏览|全文免费阅读|笔趣阁|顶点小说|飘天文学|说说520|shuoshuo520)[^\n]{0,90}|'
    r'(?:https?://|www\.|m\.)[a-zA-Z0-9\-]+(?:\.[a-zA-Z0-9\-]+)+[^\s]*'
    r')\s*$',
    caseSensitive: false,
  );
  static final RegExp _explicitSiteSuffix = RegExp(
    r'(?:说说520免费小说阅读[^\n]*|www\.shuoshuo520\.com[^\n]*|请记住本站域名[^\n]*|(?:https?://|www\.)sxsy\.(?:org|pw)[^\s]*)\s*$',
    caseSensitive: false,
  );
  static final RegExp _trailingBracketUrl = RegExp(
    r'[（(\[【]\s*(?:https?://|www\.|m\.)[^)）\]】]{4,60}[)）\]】]\s*$',
    caseSensitive: false,
  );
  static final RegExp _trailingDanglingDash = RegExp(r'([。！？…”』」])-\s*$');
  static final RegExp _cjkInternalFullwidthSpace = RegExp(
    r'([\u4e00-\u9fff\u3001-\u303f\uff00-\uffef])[\u3000\t]+([\u4e00-\u9fff\u3001-\u303f\uff00-\uffef，。！？；：、])',
  );
  static final RegExp _multiAsciiSpaces = RegExp(r'[ \t]{2,}');

  static final RegExp _separatorLine = RegExp(
    r'^(?:[-=*_~+·•◆◇■□★☆—─━\s]{3,}|[，,、。；;：:\s]{2,})$',
  );
  static final RegExp _urlOnlyLine =
      RegExp(r'^(https?://|www\.|m\.)\S+$', caseSensitive: false);
  static final RegExp _domainOnlyLine = RegExp(
    r'^(?:[a-z0-9-]+\.)+(?:com|org|net|cc|cn|me|info|xyz|pw|tv|la|so)(?:/.*)?$',
    caseSensitive: false,
  );
  static final RegExp _sitePromoLine = RegExp(
    r'(本文件来自(?:尚香|千寻|飞卢|起点|笔趣阁)|'
    r'发布页\s*[0-9]*\s*[:：]|'
    r'尚香书苑|'
    r'sxsy\.(?:org|pw|com|net)|'
    r'千寻新.*群|'
    r'满文件小说.*群|'
    r'小说中转群|'
    r'全网小说资源(?:每日)?更新|'
    r'日更\d+\+.*每月更新\d+\+|'
    r'从此告别书荒|'
    r'复制.*群号.*加入群聊|'
    r'资源来自于网络.*学习交流|'
    r'小说资源版权归原作者所有|'
    r'请购买正版.*谢谢合作|'
    r'侵犯了您的权益.*删除|'
    r'请记住本站|本站域名|手机版阅读网址|最新网址|无弹窗阅读|一秒记住|'
    r'最新章节.*(?:https?://|www\.)|'
    r'TXT(?:小说)?下载|说说520免费小说|shuoshuo520|'
    r'爬取失败|加载失败|章节错误|内容加载失败)',
    caseSensitive: false,
  );

  static final RegExp _listItemPrefix = RegExp(
    r'^(?:[-*•·◆◇▪▶]|'
    r'\d{1,3}[、.．)）]\s*|'
    r'[（(]\d{1,3}[)）]\s*|'
    r'[①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳])',
  );
  static final RegExp _metadataLabel = RegExp(
    r'^(?:书\s*名|作\s*者|内容简介|作品简介|简\s*介|类\s*别|标\s*签|字\s*数|状\s*态)\s*[:：]',
  );

  static final RegExp _leadingDecorators = RegExp(
    r'^(?:[\u2600-\u27BF\uE000-\uF8FF\uFE0F\u200D#*+\-=~—─━·•✦★☆◆◇■□●○※➤▶▪\s]|[\uD83C-\uDBFF][\uDC00-\uDFFF])+',
  );
  static final RegExp _gluedHeadingBody = RegExp(
    r'^([^\n]{2,36}?)(?:\u3000{2,}| {3,}|(?<=第\s*[0-9零一二三四五六七八九十百千万两〇]{1,10}\s*[章节回卷]) (?=[“「『]))(.{25,})$',
  );
  static final RegExp _inlineHeadingSplit = RegExp(
    r'([。！？…”』」])[\s\u3000]*((?:第\s*[0-9]{1,5}\s*[章节回卷]|[0-9]{1,5}\s*章)\s+[^\s。！？\n]{1,22})(?:[\s\u3000]+|$)',
  );

  /// Normalizes line endings and removes BOM / zero-width / control chars.
  static String stripControlChars(String raw) => raw
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u0000', '')
      .replaceAll('\uFEFF', '')
      .replaceAll('\u200B', '')
      .replaceAll('\u200C', '')
      .replaceAll('\u200D', '')
      .replaceAll('\u2060', '')
      .replaceAll('\u00A0', ' ')
      .replaceAll('\u000B', '\n')
      .replaceAll('\u000C', '\n')
      .replaceAll('\u2028', '\n')
      .replaceAll('\u2029', '\n');

  /// Cleans inline HTML comments/tags, trailing site watermarks, and
  /// redundant inline spacing while preserving meaningful text.
  static String cleanLine(String rawLine) =>
      _cleanLineCore(rawLine, stripControls: true);

  static String _cleanLineCore(
    String rawLine, {
    required bool stripControls,
    bool collapseInternalSpaces = true,
  }) {
    var line = stripControls
        ? rawLine
            .replaceAll('\uFEFF', '')
            .replaceAll('\u200B', '')
            .replaceAll('\u200C', '')
            .replaceAll('\u200D', '')
            .replaceAll('\u2060', '')
            .replaceAll('\u00A0', ' ')
            .trim()
        : rawLine.trim();
    if (line.isEmpty) return '';

    if (line.contains('<')) {
      line = line
          .replaceAll(_htmlCommentNoise, '')
          .replaceAll(_htmlTagNoise, '')
          .replaceAll(_danglingPseudoTag, '')
          .trim();
      if (line.isEmpty) return '';
    }

    if (_mightHaveWatermarkTail(line)) {
      line = line
          .replaceAllMapped(_trailingWatermark, (m) => m.group(1) ?? '')
          .replaceAll(_explicitSiteSuffix, '')
          .replaceAll(_trailingBracketUrl, '')
          .trim();
      if (line.isEmpty) return '';
    }

    if (line.endsWith('-')) {
      line = line
          .replaceAllMapped(_trailingDanglingDash, (m) => m.group(1) ?? '')
          .trim();
      if (line.isEmpty) return '';
    }

    if (collapseInternalSpaces) {
      return _collapseSpaces(line);
    }
    return line;
  }

  static String _collapseSpaces(String line) {
    if (line.contains('\u3000') || line.contains('\t')) {
      var prev = line;
      while (true) {
        final collapsed = prev.replaceAllMapped(
          _cjkInternalFullwidthSpace,
          (m) => '${m.group(1)}${m.group(2)}',
        );
        if (collapsed == prev) break;
        prev = collapsed;
      }
      line = prev;
    }

    if (line.contains('  ') || line.contains('\t')) {
      line = line.replaceAll(_multiAsciiSpaces, ' ');
    }
    return line.trim();
  }

  static bool _mightHaveWatermarkTail(String line) =>
      line.contains('.') ||
      line.contains('520') ||
      line.contains('阅读') ||
      line.contains('小说') ||
      line.contains('记住') ||
      line.contains('弹窗') ||
      line.contains('章节') ||
      line.contains('笔趣') ||
      line.contains('sxsy') ||
      line.contains('http');

  static bool _couldBeSeparatorStart(int u) =>
      u == 0x2D || // -
      u == 0x3D || // =
      u == 0x2A || // *
      u == 0x5F || // _
      u == 0x7E || // ~
      u == 0x2B || // +
      u == 0xB7 || // ·
      u == 0x2022 || // •
      u == 0x2014 || // —
      u == 0x2500 || // ─
      u == 0x2501 || // ━
      u == 0xFF0C || // ，
      u == 0x2C || // ,
      u == 0x3001 || // 、
      u == 0x3002 || // 。
      u == 0xFF1B || // ；
      u == 0x3B || // ;
      u == 0xFF1A || // ：
      u == 0x3A || // :
      (u >= 0x25A0 && u <= 0x2606);

  static bool _mightHavePromoKeyword(String t) =>
      t.contains('尚香') ||
      t.contains('千寻') ||
      t.contains('sxsy') ||
      t.contains('SXSY') ||
      t.contains('发布页') ||
      t.contains('中转群') ||
      t.contains('满文件') ||
      t.contains('群聊') ||
      t.contains('书荒') ||
      t.contains('正版') ||
      t.contains('版权') ||
      t.contains('侵权') ||
      t.contains('本站') ||
      t.contains('网址') ||
      t.contains('弹窗') ||
      t.contains('一秒') ||
      t.contains('下载') ||
      t.contains('520') ||
      t.contains('失败') ||
      t.contains('错误') ||
      t.contains('每日更新') ||
      t.contains('最新章节');

  /// Drops obvious site watermarks, promo banners, separators, and pure
  /// punctuation noise lines. Carefully avoids dropping story prose mentioning
  /// everyday words like "微信" or "群".
  static bool isJunkLine(String line) {
    final t = line.trim();
    if (t.isEmpty) return true;
    if (_couldBeSeparatorStart(t.codeUnitAt(0)) && _separatorLine.hasMatch(t)) {
      return true;
    }
    if (t.length > 260) return false;

    final hasDot = t.contains('.');
    if (hasDot || t.contains('http') || t.contains('HTTP')) {
      final lower = t.toLowerCase();
      if (_urlOnlyLine.hasMatch(lower) || _domainOnlyLine.hasMatch(lower)) {
        return true;
      }
      if (lower.contains('www.') && lower.length < 60 && !t.contains('“')) {
        return true;
      }
    }
    if ((hasDot || _mightHavePromoKeyword(t)) && _sitePromoLine.hasMatch(t)) {
      final quoted = t.startsWith('“') || t.startsWith('「');
      if (!quoted || t.toLowerCase().contains('sxsy') || t.contains('千寻新')) {
        return true;
      }
    }
    return false;
  }

  /// Strips decorative leading symbols/emoji (never speech quotes!) for
  /// chapter heading recognition and clean TOC display.
  static String stripLeadingDecorators(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return '';
    if (startsWithSpeechQuote(text)) return text;
    return text.replaceFirst(_leadingDecorators, '').trim();
  }

  static bool startsWithSpeechQuote(String text) {
    if (text.isEmpty) return false;
    const quotes = '“‘「『"\'';
    return quotes.contains(text[0]);
  }

  static bool startsWithPanelOrList(String text) {
    if (text.isEmpty) return false;
    if (text.startsWith('【') ||
        text.startsWith('[') ||
        (text.startsWith('《') && text.endsWith('》'))) {
      return true;
    }
    return _listItemPrefix.hasMatch(text);
  }

  /// Extracts clean, reflowed paragraphs from raw decoded novel text.
  ///
  /// Uses [isHeadingLine] so chapter/volume headings are never merged into
  /// adjacent lines and always break cleanly from preceding or following body
  /// lines (even when a body line lacks indentation or follows `\uFEFF`).
  static List<String> extractParagraphs(
    String rawText, {
    required bool Function(String cleanLine) isHeadingLine,
    ParagraphReflowMode mode = ParagraphReflowMode.smart,
  }) {
    final normalized = stripControlChars(rawText);
    final rawLines = normalized.split('\n');
    if (rawLines.isEmpty) return const [];

    final entries = <_RawLineEntry>[];
    var nonEmptyCount = 0;
    var indentedCount = 0;
    var blankCount = 0;

    for (final rawLine in rawLines) {
      if (_isBlank(rawLine)) {
        blankCount++;
        if (entries.isNotEmpty && !entries.last.isBlank) {
          entries.add(const _RawLineEntry.blank());
        }
        continue;
      }

      final indented = _startsWithIndent(rawLine);
      // Clean HTML/watermarks BEFORE space-collapse so `\u3000\u3000` separating a
      // glued chapter title from its first body paragraph stays detectable.
      final preCleaned = _cleanLineCore(
        rawLine,
        stripControls: false,
        collapseInternalSpaces: false,
      );
      if (preCleaned.isEmpty || isJunkLine(preCleaned)) {
        continue;
      }

      nonEmptyCount++;
      if (indented) indentedCount++;

      // Rescue glued `第X章 标题　　长正文...` lines where newline was lost.
      if (preCleaned.length >= 30 &&
          (preCleaned.contains('\u3000') ||
              preCleaned.contains('  ') ||
              preCleaned.contains('第'))) {
        final glued = _splitGluedHeadingIfNeeded(preCleaned, isHeadingLine);
        if (glued != null) {
          entries.add(
            _RawLineEntry(
              text: _collapseSpaces(glued.$1),
              indented: false,
              isHeading: true,
            ),
          );
          entries.add(
            _RawLineEntry(
              text: _collapseSpaces(glued.$2),
              indented: true,
              isHeading: false,
            ),
          );
          continue;
        }
      }

      final cleaned = _collapseSpaces(preCleaned);
      if (cleaned.isEmpty || isJunkLine(cleaned)) {
        continue;
      }

      // Rescue mid-line glued chapter break in long or flat lines.
      if (mode != ParagraphReflowMode.original &&
          cleaned.length >= 20 &&
          (cleaned.contains('章') ||
              (cleaned.contains('第') &&
                  (cleaned.contains('回') || cleaned.contains('卷')))) &&
          (cleaned.contains('。') ||
              cleaned.contains('！') ||
              cleaned.contains('？') ||
              cleaned.contains('”'))) {
        final splitSegments = _splitInlineChapterHeadings(cleaned, isHeadingLine);
        for (var i = 0; i < splitSegments.length; i++) {
          final seg = splitSegments[i];
          entries.add(
            _RawLineEntry(
              text: seg,
              indented: i == 0 ? indented : true,
              isHeading: isHeadingLine(seg),
            ),
          );
        }
      } else {
        entries.add(
          _RawLineEntry(
            text: cleaned,
            indented: indented,
            isHeading: isHeadingLine(cleaned),
          ),
        );
      }
    }

    if (nonEmptyCount == 0 || entries.isEmpty) return const [];

    final blankRatio = blankCount / math.max(1, rawLines.length);
    final indentRatio = indentedCount / math.max(1, nonEmptyCount);

    final assembled = mode == ParagraphReflowMode.original
        ? _assembleOriginal(entries, indentRatio: indentRatio, blankRatio: blankRatio)
        : _assembleSmart(
            entries,
            indentRatio: indentRatio,
            blankRatio: blankRatio,
            isHeadingLine: isHeadingLine,
          );

    final finalParagraphs = <String>[];
    for (final para in assembled) {
      if (para.isEmpty) continue;
      if (mode == ParagraphReflowMode.original || para.length <= _megaParagraphThreshold) {
        finalParagraphs.add(para);
      } else if (!isHeadingLine(para)) {
        finalParagraphs.addAll(splitLongParagraph(para));
      } else {
        finalParagraphs.add(para);
      }
    }

    if (mode == ParagraphReflowMode.compact) {
      return _compactShortParagraphs(finalParagraphs, isHeadingLine: isHeadingLine);
    }
    return finalParagraphs;
  }

  /// Reflows an already-normalized chapter string (paragraphs delimited by `\n`,
  /// typically prefixed with `\u3000\u3000`) and builds a coordinate mapping back
  /// to the input string so bookmarks and offsets remain stable.
  static ReflowedChapterResult reflowChapter(
    String rawChapterText, {
    required ParagraphReflowMode mode,
  }) {
    if (rawChapterText.isEmpty || mode == ParagraphReflowMode.original) {
      return ReflowedChapterResult.identity(rawChapterText);
    }

    if (mode == ParagraphReflowMode.smart && !_needsLiveSmartReflow(rawChapterText)) {
      return ReflowedChapterResult.identity(rawChapterText);
    }

    final rawLines = rawChapterText.split('\n');
    final sourceParagraphs = <({String text, int start, int end})>[];
    var cursor = 0;
    for (var i = 0; i < rawLines.length; i++) {
      final raw = rawLines[i];
      final lineStart = cursor;
      final lineEnd = cursor + raw.length;
      cursor = lineEnd + (i + 1 < rawLines.length ? 1 : 0);

      final cleaned = cleanLine(raw);
      if (cleaned.isEmpty || isJunkLine(cleaned)) continue;
      sourceParagraphs.add((text: cleaned, start: lineStart, end: lineEnd));
    }

    if (sourceParagraphs.isEmpty) {
      return ReflowedChapterResult.identity(rawChapterText);
    }

    final merged = <({String text, int rawStart, int rawEnd})>[];
    for (final item in sourceParagraphs) {
      if (merged.isEmpty) {
        merged.add((text: item.text, rawStart: item.start, rawEnd: item.end));
        continue;
      }
      final prev = merged.last;
      if (_shouldMergeParagraphs(
        prev.text,
        item.text,
        compact: mode == ParagraphReflowMode.compact,
      )) {
        merged[merged.length - 1] = (
          text: _joinTexts(prev.text, item.text),
          rawStart: prev.rawStart,
          rawEnd: item.end,
        );
      } else {
        merged.add((text: item.text, rawStart: item.start, rawEnd: item.end));
      }
    }

    final buffer = StringBuffer();
    final spans = <_OffsetSpan>[];

    for (final block in merged) {
      final pieces = block.text.length > _megaParagraphThreshold
          ? splitLongParagraph(block.text)
          : <String>[block.text];
      var consumed = 0;
      final rawSpanLen = math.max(1, block.rawEnd - block.rawStart);
      final totalPieceLen = math.max(1, block.text.length);

      for (final piece in pieces) {
        final viewStart = buffer.length;
        buffer.write(_indentPrefix);
        buffer.write(piece);
        buffer.write('\n');
        final viewEnd = buffer.length;

        final ratioStart = consumed / totalPieceLen;
        consumed += piece.length;
        final ratioEnd = (consumed / totalPieceLen).clamp(ratioStart, 1.0);
        final mappedRawStart = block.rawStart + (rawSpanLen * ratioStart).floor();
        final mappedRawEnd = block.rawStart + (rawSpanLen * ratioEnd).ceil();
        spans.add(
          _OffsetSpan(
            viewStart: viewStart,
            viewEnd: viewEnd,
            rawStart: mappedRawStart.clamp(0, rawChapterText.length).toInt(),
            rawEnd: math
                .max(mappedRawStart + 1, mappedRawEnd)
                .clamp(0, rawChapterText.length)
                .toInt(),
          ),
        );
      }
    }

    final resultText = buffer.toString();
    if (resultText == rawChapterText) {
      return ReflowedChapterResult.identity(rawChapterText);
    }
    return ReflowedChapterResult._(
      resultText,
      rawChapterText.length,
      spans,
    );
  }

  /// Splits an oversized wall-of-text paragraph (> [_megaParagraphThreshold])
  /// into readable paragraphs (~150-260 chars) along sentence/dialogue edges.
  static List<String> splitLongParagraph(String text) {
    final trimmed = text.trim();
    if (trimmed.length <= _megaParagraphThreshold) {
      return trimmed.isEmpty ? const [] : <String>[trimmed];
    }

    const closingQuotes = '”』」"\'）)】》';
    const sentenceEnders = '。！？…';
    const openingQuotes = '“「『';

    final out = <String>[];
    var start = 0;
    var quoteDepth = 0;
    var lastCandidate = -1;
    var lastCandidateDepth = 0;

    for (var i = 0; i < trimmed.length; i++) {
      final ch = trimmed[i];
      if (ch == '“' || ch == '「' || ch == '『') {
        quoteDepth++;
      } else if (ch == '”' || ch == '」' || ch == '』') {
        if (quoteDepth > 0) quoteDepth--;
      }

      final chunkLen = i - start + 1;
      if (sentenceEnders.contains(ch) && chunkLen >= 90) {
        var breakPos = i + 1;
        while (breakPos < trimmed.length && closingQuotes.contains(trimmed[breakPos])) {
          if (trimmed[breakPos] == '”' ||
              trimmed[breakPos] == '」' ||
              trimmed[breakPos] == '』') {
            if (quoteDepth > 0) quoteDepth--;
          }
          breakPos++;
        }
        if (trimmed.length - breakPos >= 36) {
          final allowedOutside = quoteDepth == 0 || chunkLen >= 320;
          if (allowedOutside) {
            final startsDialogue =
                breakPos < trimmed.length && openingQuotes.contains(trimmed[breakPos]);
            if (breakPos - start >= _targetSplitLength ||
                (startsDialogue && breakPos - start >= 120)) {
              out.add(trimmed.substring(start, breakPos).trim());
              start = breakPos;
              while (start < trimmed.length &&
                  (trimmed[start] == ' ' || trimmed[start] == '\u3000')) {
                start++;
              }
              lastCandidate = -1;
              quoteDepth = 0;
              i = start - 1;
              continue;
            }
            lastCandidate = breakPos;
            lastCandidateDepth = 0;
          }
        }
      }

      if (i - start >= _megaParagraphThreshold && lastCandidate > start) {
        out.add(trimmed.substring(start, lastCandidate).trim());
        start = lastCandidate;
        while (start < trimmed.length &&
            (trimmed[start] == ' ' || trimmed[start] == '\u3000')) {
          start++;
        }
        quoteDepth = lastCandidateDepth;
        lastCandidate = -1;
        i = start - 1;
      }
    }

    if (start < trimmed.length) {
      final tail = trimmed.substring(start).trim();
      if (tail.isNotEmpty) out.add(tail);
    }
    return out.isEmpty ? <String>[trimmed] : out;
  }

  static bool _needsLiveSmartReflow(String rawChapterText) {
    final lines = rawChapterText.split('\n');
    String? prevTrimmed;
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i];
      if (raw.isEmpty) continue;
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return true;
      if (trimmed.length > _megaParagraphThreshold) return true;
      if (trimmed.contains('<') &&
          (_htmlCommentNoise.hasMatch(trimmed) ||
              _htmlTagNoise.hasMatch(trimmed) ||
              _danglingPseudoTag.hasMatch(trimmed))) {
        return true;
      }
      if (isJunkLine(trimmed)) return true;
      if (_trailingWatermark.hasMatch(trimmed) || _explicitSiteSuffix.hasMatch(trimmed)) {
        return true;
      }
      if (prevTrimmed != null &&
          _shouldMergeParagraphs(prevTrimmed, trimmed, compact: false)) {
        return true;
      }
      prevTrimmed = trimmed;
    }
    return false;
  }

  /// Cleans and reflows a list of pre-extracted paragraphs (used for structured
  /// formats such as EPUB/DOCX/MOBI/PDF after TOC chapter mapping).
  static List<String> reflowParagraphList(
    List<String> paragraphs, {
    ParagraphReflowMode mode = ParagraphReflowMode.smart,
  }) {
    if (paragraphs.isEmpty) return const [];
    final cleaned = <String>[];
    for (final raw in paragraphs) {
      final c = cleanLine(raw);
      if (c.isEmpty || isJunkLine(c)) continue;
      if (mode != ParagraphReflowMode.original &&
          cleaned.isNotEmpty &&
          _shouldMergeParagraphs(
            cleaned.last,
            c,
            compact: mode == ParagraphReflowMode.compact,
          )) {
        cleaned[cleaned.length - 1] = _joinTexts(cleaned.last, c);
      } else {
        cleaned.add(c);
      }
    }
    if (mode == ParagraphReflowMode.original) return cleaned;
    final out = <String>[];
    for (final item in cleaned) {
      if (item.length > _megaParagraphThreshold) {
        out.addAll(splitLongParagraph(item));
      } else {
        out.add(item);
      }
    }
    return out;
  }

  static List<String> _assembleOriginal(
    List<_RawLineEntry> entries, {
    required double indentRatio,
    required double blankRatio,
  }) {
    if (indentRatio >= 0.18) {
      final result = <String>[];
      final current = StringBuffer();
      var previousEnded = true;
      var lastUnit = 0;

      void flush() {
        if (current.isEmpty) return;
        final text = current.toString().trim();
        if (text.isNotEmpty) result.add(text);
        current.clear();
        lastUnit = 0;
      }

      for (final entry in entries) {
        if (entry.isBlank) {
          previousEnded = true;
          flush();
          continue;
        }
        final line = entry.text;
        if (entry.isHeading) {
          flush();
          result.add(line);
          previousEnded = true;
          continue;
        }
        if (current.isEmpty ||
            entry.indented ||
            previousEnded ||
            startsWithPanelOrList(line)) {
          flush();
          current.write(line);
          lastUnit = line.codeUnitAt(line.length - 1);
        } else {
          if (_isAsciiWord(lastUnit) && _isAsciiWord(line.codeUnitAt(0))) {
            current.write(' ');
          }
          current.write(line);
          lastUnit = line.codeUnitAt(line.length - 1);
        }
        previousEnded = _endsSentenceOrParagraph(line);
      }
      flush();
      return result;
    }

    if (blankRatio >= 0.02) {
      final result = <String>[];
      final block = <String>[];

      void flush() {
        if (block.isEmpty) return;
        var acc = block.first;
        for (var i = 1; i < block.length; i++) {
          acc = _joinTexts(acc, block[i]);
        }
        if (acc.isNotEmpty) result.add(acc);
        block.clear();
      }

      for (final entry in entries) {
        if (entry.isBlank) {
          flush();
        } else if (entry.isHeading) {
          flush();
          result.add(entry.text);
        } else {
          block.add(entry.text);
        }
      }
      flush();
      return result;
    }

    return <String>[
      for (final entry in entries)
        if (!entry.isBlank) entry.text,
    ];
  }

  static List<String> _assembleSmart(
    List<_RawLineEntry> entries, {
    required double indentRatio,
    required double blankRatio,
    required bool Function(String cleanLine) isHeadingLine,
  }) {
    final result = <String>[];
    String? current;
    var sawBlankSinceLast = false;

    void flush() {
      final value = current;
      if (value != null && value.isNotEmpty) {
        result.add(value);
      }
      current = null;
      sawBlankSinceLast = false;
    }

    for (final entry in entries) {
      if (entry.isBlank) {
        sawBlankSinceLast = true;
        continue;
      }

      final line = entry.text;
      if (entry.isHeading) {
        flush();
        result.add(line);
        continue;
      }

      if (current == null) {
        current = line;
        sawBlankSinceLast = false;
        continue;
      }

      final shouldMerge = _shouldMergeRawLines(
        current!,
        line,
        indented: entry.indented,
        sawBlankBetween: sawBlankSinceLast,
        indentMode: indentRatio >= 0.18,
        blankMode: blankRatio >= 0.02,
      );

      if (shouldMerge) {
        current = _joinTexts(current!, line);
      } else {
        flush();
        current = line;
      }
      sawBlankSinceLast = false;
    }
    flush();
    return result;
  }

  static bool _shouldMergeRawLines(
    String prev,
    String next, {
    required bool indented,
    required bool sawBlankBetween,
    required bool indentMode,
    required bool blankMode,
  }) {
    if (prev.isEmpty || next.isEmpty) return false;
    if (startsWithPanelOrList(next) || _metadataLabel.hasMatch(next)) return false;
    if (_metadataLabel.hasMatch(prev) || prev.endsWith('：') || prev.endsWith(':')) {
      return false;
    }

    if (_endsWithContinuation(prev)) {
      if (startsWithPanelOrList(prev) && prev.endsWith('；')) return false;
      return true;
    }

    if (_hasUnclosedQuote(prev) && !startsWithSpeechQuote(next)) {
      return true;
    }

    if (blankMode && !indentMode) {
      if (!sawBlankBetween) {
        if (startsWithSpeechQuote(next) && _endsSentenceOrParagraph(prev)) {
          return false;
        }
        return true;
      }
      return !startsWithSpeechQuote(next) &&
          !_endsSentenceOrParagraph(prev) &&
          prev.length >= 16 &&
          next.length >= 4;
    }

    if (!_endsSentenceOrParagraph(prev) && !startsWithSpeechQuote(next)) {
      if (!indented) return true;
      if (prev.length >= 16 && !startsWithSpeechQuote(prev)) {
        return true;
      }
    }

    return false;
  }

  static bool _shouldMergeParagraphs(
    String prev,
    String next, {
    required bool compact,
  }) {
    if (startsWithPanelOrList(next) || _metadataLabel.hasMatch(next)) return false;
    if (_metadataLabel.hasMatch(prev) || prev.endsWith('：') || prev.endsWith(':')) {
      return false;
    }
    if (_endsWithContinuation(prev)) {
      if (startsWithPanelOrList(prev) && prev.endsWith('；')) return false;
      return true;
    }
    if (_hasUnclosedQuote(prev) && !startsWithSpeechQuote(next)) {
      return true;
    }
    if (!_endsSentenceOrParagraph(prev) &&
        !startsWithSpeechQuote(next) &&
        prev.length >= 16 &&
        !startsWithSpeechQuote(prev)) {
      return true;
    }

    if (compact) {
      if (!startsWithSpeechQuote(prev) &&
          !startsWithSpeechQuote(next) &&
          !startsWithPanelOrList(prev) &&
          prev.length <= 42 &&
          next.length <= 56 &&
          prev.length + next.length <= 165) {
        return true;
      }
    }
    return false;
  }

  static List<String> _compactShortParagraphs(
    List<String> paragraphs, {
    required bool Function(String cleanLine) isHeadingLine,
  }) {
    if (paragraphs.length <= 1) return paragraphs;
    final out = <String>[];
    for (final p in paragraphs) {
      if (out.isEmpty || isHeadingLine(p) || isHeadingLine(out.last)) {
        out.add(p);
        continue;
      }
      final prev = out.last;
      if (_shouldMergeParagraphs(prev, p, compact: true)) {
        out[out.length - 1] = _joinTexts(prev, p);
      } else {
        out.add(p);
      }
    }
    return out;
  }

  static (String, String)? _splitGluedHeadingIfNeeded(
    String cleaned,
    bool Function(String cleanLine) isHeadingLine,
  ) {
    final m = _gluedHeadingBody.firstMatch(cleaned);
    if (m == null) return null;
    final head = (m.group(1) ?? '').trim();
    final rest = (m.group(2) ?? '').trim();
    if (head.isEmpty || rest.length < 25) return null;
    if (!isHeadingLine(head)) return null;
    return (head, rest);
  }

  static List<String> _splitInlineChapterHeadings(
    String cleaned,
    bool Function(String cleanLine) isHeadingLine,
  ) {
    if (cleaned.length < 20) return <String>[cleaned];
    final matches = _inlineHeadingSplit.allMatches(cleaned).toList();
    if (matches.isEmpty) return <String>[cleaned];

    final parts = <String>[];
    var pos = 0;
    for (final m in matches) {
      final punctEnd = m.start + (m.group(1)?.length ?? 1);
      final head = (m.group(2) ?? '').trim();
      if (!isHeadingLine(head)) continue;
      final before = cleaned.substring(pos, punctEnd).trim();
      if (before.isNotEmpty) parts.add(before);
      parts.add(head);
      pos = m.end;
    }
    if (pos == 0) return <String>[cleaned];
    final tail = cleaned.substring(pos).trim();
    if (tail.isNotEmpty) parts.add(tail);
    return parts;
  }

  static String _joinTexts(String a, String b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    final last = a.codeUnitAt(a.length - 1);
    final first = b.codeUnitAt(0);
    if (_isAsciiWord(last) && _isAsciiWord(first)) {
      return '$a $b';
    }
    return '$a$b';
  }

  static bool _isBlank(String line) {
    for (var i = 0; i < line.length; i++) {
      final unit = line.codeUnitAt(i);
      if (unit != 0x20 && unit != 0x09 && unit != 0x3000) return false;
    }
    return true;
  }

  static bool _startsWithIndent(String line) {
    if (line.isEmpty) return false;
    final unit = line.codeUnitAt(0);
    return unit == 0x3000 || unit == 0x20 || unit == 0x09;
  }

  static bool _isAsciiWord(int unit) =>
      (unit >= 0x30 && unit <= 0x39) ||
      (unit >= 0x41 && unit <= 0x5A) ||
      (unit >= 0x61 && unit <= 0x7A);

  static bool _endsWithContinuation(String line) {
    if (line.isEmpty) return false;
    const continuers = {'，', ',', '、'};
    return continuers.contains(line[line.length - 1]);
  }

  static bool _endsSentenceOrParagraph(String line) {
    if (line.isEmpty) return true;
    const enders = {
      '。',
      '！',
      '？',
      '…',
      '”',
      '』',
      '」',
      '’',
      '）',
      '】',
      '》',
      '：',
      '～',
      '~',
      '.',
      '!',
      '?',
      '"',
      "'",
      ':',
      ')',
      ']',
    };
    return enders.contains(line[line.length - 1]);
  }

  static bool _hasUnclosedQuote(String text) {
    var openCurly = 0;
    var openCorner = 0;
    for (var i = 0; i < text.length; i++) {
      switch (text[i]) {
        case '“':
          openCurly++;
        case '”':
          if (openCurly > 0) openCurly--;
        case '「':
          openCorner++;
        case '」':
          if (openCorner > 0) openCorner--;
      }
    }
    return openCurly > 0 || openCorner > 0;
  }
}

class _RawLineEntry {
  const _RawLineEntry({
    required this.text,
    required this.indented,
    required this.isHeading,
  }) : isBlank = false;

  const _RawLineEntry.blank()
      : text = '',
        indented = false,
        isHeading = false,
        isBlank = true;

  final String text;
  final bool indented;
  final bool isHeading;
  final bool isBlank;
}

class _OffsetSpan {
  const _OffsetSpan({
    required this.viewStart,
    required this.viewEnd,
    required this.rawStart,
    required this.rawEnd,
  });

  final int viewStart;
  final int viewEnd;
  final int rawStart;
  final int rawEnd;
}

class ReflowedChapterResult {
  const ReflowedChapterResult._(
    this.text,
    this.rawLength,
    this._spans,
  ) : _isIdentity = false;

  ReflowedChapterResult.identity(this.text)
      : rawLength = text.length,
        _spans = const [],
        _isIdentity = true;

  final String text;
  final int rawLength;
  final List<_OffsetSpan> _spans;
  final bool _isIdentity;

  int viewToRaw(int viewOffset) {
    if (_isIdentity || _spans.isEmpty || text.isEmpty) {
      return viewOffset.clamp(0, rawLength).toInt();
    }
    final clamped = viewOffset.clamp(0, text.length).toInt();
    var low = 0;
    var high = _spans.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_spans[mid].viewEnd <= clamped) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final span = _spans[low];
    final viewLen = math.max(1, span.viewEnd - span.viewStart);
    final fraction = ((clamped - span.viewStart) / viewLen).clamp(0.0, 1.0);
    return (span.rawStart + ((span.rawEnd - span.rawStart) * fraction).floor())
        .clamp(0, math.max(0, rawLength))
        .toInt();
  }

  int rawToView(int rawOffset) {
    if (_isIdentity || _spans.isEmpty || rawLength == 0) {
      return rawOffset.clamp(0, text.length).toInt();
    }
    final clamped = rawOffset.clamp(0, rawLength).toInt();
    var low = 0;
    var high = _spans.length - 1;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_spans[mid].rawEnd <= clamped) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final span = _spans[low];
    final rawLen = math.max(1, span.rawEnd - span.rawStart);
    final fraction = ((clamped - span.rawStart) / rawLen).clamp(0.0, 1.0);
    return (span.viewStart + ((span.viewEnd - span.viewStart) * fraction).floor())
        .clamp(0, math.max(0, text.length))
        .toInt();
  }
}
