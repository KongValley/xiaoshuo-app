import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../data/models/book.dart';

enum BookCardAction { open, info, resetProgress, delete }

/// Reusable tactile book cover art with hardcover spine groove, subtle
/// bookmark/stamp details, and serif typography.
///
/// Uses a single [CustomPaint] layer for the gradient surface, radial sheen,
/// watermark glyph, spine groove, and inner framing line to keep scrolling
/// smooth across 5,000+ books on both desktop and Android.
class BookCoverArt extends StatelessWidget {
  const BookCoverArt({
    super.key,
    required this.book,
    this.compact = false,
    this.dense = false,
    this.showWatermark = true,
    this.showTag = true,
    this.showTitle = true,
    this.borderRadius = 14,
    this.preferredWidth,
  });

  final Book book;
  final bool compact;
  final bool dense;
  final bool showWatermark;
  final bool showTag;
  final bool showTitle;
  final double borderRadius;
  final double? preferredWidth;

  @override
  Widget build(BuildContext context) {
    final cover = coverPaletteFor('${book.title}|${book.id}');
    final progress = book.progress.percent.clamp(0.0, 1.0);
    final isFinished = book.progress.isStarted && progress >= 0.999;

    final titleLen = book.title.trim().runes.length;
    final coverTextScale =
        MediaQuery.textScalerOf(context).scale(1.0).clamp(0.92, 1.06);

    Widget buildWithWidth(double w) {
      final denseCover = !compact && (dense || w < 145);
      // Smoothly scale typography & spine proportions across narrow Android 3-column
      // covers (~105..135px) and larger tablet/desktop covers (~175..220px).
      final scale = compact
          ? 1.0
          : (denseCover
              ? (w / 132.0).clamp(0.8, 1.0)
              : (w / 196.0).clamp(0.76, 1.12));
      final watermarkSize = compact
          ? 74.0
          : (denseCover ? (86.0 * scale) : (144.0 * scale));
      final spineLeft = compact ? 6.0 : (denseCover ? 6.5 : (10.0 * scale));
      final innerLeft = compact ? 13.0 : (denseCover ? 9.5 : (18.0 * scale));
      final innerRight = compact ? 8.0 : (denseCover ? 8.0 : (15.0 * scale));
      final tagTop = compact ? 10.0 : (denseCover ? 8.0 : (14.0 * scale));
      final titleBottom = compact ? 10.0 : (denseCover ? 8.0 : (16.0 * scale));
      final double titleSize;
      final int titleMaxLines;
      final double titleHeight;
      if (compact) {
        titleSize = titleLen > 18 ? 10.0 : 11.5;
        titleMaxLines = titleLen > 12 ? 3 : 2;
        titleHeight = 1.2;
      } else if (denseCover) {
        if (titleLen > 22) {
          titleSize = (10.0 * scale).clamp(9.4, 10.6);
          titleMaxLines = 4;
          titleHeight = 1.15;
        } else if (titleLen > 12) {
          titleSize = (11.4 * scale).clamp(10.2, 12.0);
          titleMaxLines = 3;
          titleHeight = 1.18;
        } else {
          titleSize = (13.0 * scale).clamp(11.5, 13.5);
          titleMaxLines = 2;
          titleHeight = 1.24;
        }
      } else {
        if (titleLen > 26) {
          titleSize = (13.2 * scale).clamp(11.0, 14.8);
          titleMaxLines = 5;
          titleHeight = 1.18;
        } else if (titleLen > 16) {
          titleSize = (15.6 * scale).clamp(12.5, 17.5);
          titleMaxLines = 4;
          titleHeight = 1.20;
        } else {
          titleSize = (19.0 * scale).clamp(14.5, 21.0);
          titleMaxLines = 3;
          titleHeight = 1.28;
        }
      }
      final tagClearance = showTag ? tagTop + (denseCover ? 22.0 : 28.0) : 6.0;

      return CustomPaint(
        painter: _BookCoverCanvasPainter(
          cover: cover,
          borderRadius: borderRadius,
          spineLeft: spineLeft,
          watermarkChar: showWatermark ? _watermark(book.title) : null,
          watermarkSize: watermarkSize,
          watermarkOffset: Offset(
            compact ? -6.0 : (denseCover ? -6.0 : (-10.0 * scale)),
            compact ? -14.0 : (denseCover ? -12.0 : (-22.0 * scale)),
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (showTag)
              Positioned(
                left: innerLeft,
                top: tagTop,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 4.5 : (denseCover ? 4.0 : 6),
                        vertical: compact ? 2 : (denseCover ? 1.5 : 3),
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: cover.ink.withValues(alpha: 0.34),
                        ),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        book.formatTag,
                        style: TextStyle(
                          fontSize: compact ? 7.5 : (denseCover ? 7.0 : 8.5),
                          letterSpacing: denseCover ? 0.6 : 1.1,
                          fontWeight: FontWeight.w600,
                          color: cover.ink.withValues(alpha: 0.86),
                        ),
                      ),
                    ),
                    if (!compact && isFinished) ...[
                      SizedBox(width: denseCover ? 3.5 : 6),
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: denseCover ? 4.0 : 6,
                          vertical: denseCover ? 1.5 : 3,
                        ),
                        decoration: BoxDecoration(
                          color: cover.accent.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '已读完',
                          style: TextStyle(
                            fontSize: denseCover ? 7.0 : 8.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                            letterSpacing: denseCover ? 0.2 : 0.5,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            if (showTitle)
              Positioned(
                top: tagClearance,
                left: innerLeft,
                right: innerRight,
                bottom: titleBottom,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(coverTextScale),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: Text(
                          book.title,
                          maxLines: titleMaxLines,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.serif(
                            titleSize,
                            color: cover.ink,
                            height: titleHeight,
                            letterSpacing:
                                titleLen > 20 || denseCover ? 0.15 : 0.4,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: compact
                            ? 5
                            : (denseCover ? 4.0 : (8 * scale)),
                      ),
                      Container(
                        width: compact ? 14 : (denseCover ? 15 : (22 * scale)),
                        height: compact ? 1.5 : (denseCover ? 1.5 : 2),
                        decoration: BoxDecoration(
                          color: cover.accent.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                      if (!compact) ...[
                        SizedBox(height: denseCover ? 3.5 : (6 * scale)),
                        Text(
                          book.displayAuthor,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: denseCover
                                ? 9.5
                                : (11.5 * scale).clamp(10.0, 12.0),
                            letterSpacing: denseCover ? 0.2 : 0.5,
                            color: cover.ink.withValues(alpha: 0.74),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      );
    }

    if (compact) return buildWithWidth(64.0);
    if (preferredWidth != null) return buildWithWidth(preferredWidth!);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth && constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 196.0;
        return buildWithWidth(w);
      },
    );
  }

  String _watermark(String title) {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return '书';
    return String.fromCharCode(trimmed.runes.first);
  }
}

class _BookCoverCanvasPainter extends CustomPainter {
  const _BookCoverCanvasPainter({
    required this.cover,
    required this.borderRadius,
    required this.spineLeft,
    required this.watermarkChar,
    required this.watermarkSize,
    required this.watermarkOffset,
  });

  final CoverPalette cover;
  final double borderRadius;
  final double spineLeft;
  final String? watermarkChar;
  final double watermarkSize;
  final Offset watermarkOffset;

  static final LinkedHashMap<String, TextPainter> _watermarkCache =
      LinkedHashMap<String, TextPainter>();

  static TextPainter _cachedWatermarkPainter(
    String ch,
    double size,
    Color ink,
  ) {
    final key = '$ch|${size.toStringAsFixed(1)}|${ink.toARGB32()}';
    final existing = _watermarkCache.remove(key);
    if (existing != null) {
      _watermarkCache[key] = existing;
      return existing;
    }
    final tp = TextPainter(
      text: TextSpan(
        text: ch,
        style: TextStyle(
          fontSize: size,
          height: 1,
          fontWeight: FontWeight.w700,
          fontFamily: 'Modu WenKai',
          fontFamilyFallback: const ['Modu Song', 'serif'],
          color: ink.withValues(alpha: 0.075),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    if (_watermarkCache.length >= 48) {
      final oldestKey = _watermarkCache.keys.first;
      _watermarkCache.remove(oldestKey)?.dispose();
    }
    _watermarkCache[key] = tp;
    return tp;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(borderRadius));

    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [cover.start, cover.end],
      ).createShader(rect);
    canvas.drawRRect(rrect, basePaint);

    final sheenPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0.85, -0.85),
        radius: 1.25,
        colors: [
          Colors.white.withValues(alpha: 0.09),
          Colors.transparent,
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, sheenPaint);

    canvas.save();
    canvas.clipRRect(rrect);

    if (watermarkChar != null) {
      final tp = _cachedWatermarkPainter(
        watermarkChar!,
        watermarkSize,
        cover.ink,
      );
      tp.paint(
        canvas,
        Offset(
          size.width - tp.width - watermarkOffset.dx,
          size.height - tp.height - watermarkOffset.dy,
        ),
      );
    }

    // Bookbinding spine groove along left edge.
    canvas.drawRect(
      Rect.fromLTWH(spineLeft, 0, 1.2, size.height),
      Paint()..color = Colors.black.withValues(alpha: 0.24),
    );
    canvas.drawRect(
      Rect.fromLTWH(spineLeft + 1.2, 0, 1.0, size.height),
      Paint()..color = Colors.white.withValues(alpha: 0.12),
    );

    canvas.restore();

    // Subtle inner framing line.
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.11),
    );
  }

  @override
  bool shouldRepaint(_BookCoverCanvasPainter oldDelegate) =>
      oldDelegate.cover.start != cover.start ||
      oldDelegate.cover.end != cover.end ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.spineLeft != spineLeft ||
      oldDelegate.watermarkChar != watermarkChar ||
      oldDelegate.watermarkSize != watermarkSize ||
      oldDelegate.watermarkOffset != watermarkOffset;
}

class _SlimProgressBar extends StatelessWidget {
  const _SlimProgressBar({
    required this.value,
    required this.height,
    required this.backgroundColor,
    required this.color,
  });

  final double value;
  final double height;
  final Color backgroundColor;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(height / 2);
    final clamped = value.clamp(0.0, 1.0);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: radius,
      ),
      alignment: Alignment.centerLeft,
      child: clamped <= 0
          ? null
          : FractionallySizedBox(
              widthFactor: clamped,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: radius,
                ),
              ),
            ),
    );
  }
}

class BookCard extends StatefulWidget {
  const BookCard({
    super.key,
    required this.book,
    required this.onOpen,
    required this.onInfo,
    required this.onResetProgress,
    required this.onDelete,
    this.selectionMode = false,
    this.selected = false,
    this.onToggleSelect,
    this.preferredCoverWidth,
    this.dense = false,
  });

  final Book book;
  final VoidCallback onOpen;
  final VoidCallback onInfo;
  final VoidCallback onResetProgress;
  final VoidCallback onDelete;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onToggleSelect;
  final double? preferredCoverWidth;
  final bool dense;

  @override
  State<BookCard> createState() => _BookCardState();
}

class _BookCardState extends State<BookCard> {
  bool _hovering = false;
  bool _hoverActivated = false;

  Future<void> _showContextMenu(Offset globalPosition) async {
    HapticFeedback.selectionClick();
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final theme = Theme.of(context);
    final selected = await showMenu<BookCardAction>(
      context: context,
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: _buildBookMenuItems(theme, widget.book),
    );
    if (!mounted || selected == null) return;
    _handleAction(selected);
  }

  void _handleAction(BookCardAction action) {
    switch (action) {
      case BookCardAction.open:
        widget.onOpen();
        break;
      case BookCardAction.info:
        widget.onInfo();
        break;
      case BookCardAction.resetProgress:
        widget.onResetProgress();
        break;
      case BookCardAction.delete:
        widget.onDelete();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    final book = widget.book;
    final progress = book.progress.percent.clamp(0.0, 1.0);
    final selecting = widget.selectionMode;
    final isSelected = selecting && widget.selected;
    final elevated = !selecting && _hovering;
    final dense = widget.dense ||
        (widget.preferredCoverWidth != null && widget.preferredCoverWidth! < 145);
    final coverRadius = dense ? 11.0 : 15.0;

    final coverDecoration = BoxDecoration(
      borderRadius: BorderRadius.circular(coverRadius),
      border: isSelected
          ? Border.all(
              color: theme.colorScheme.primary,
              width: 2.5,
            )
          : null,
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: elevated ? 0.22 : 0.12),
          blurRadius: elevated ? 22 : (dense ? 8 : 10),
          offset: Offset(0, elevated ? 10 : (dense ? 4 : 5)),
        ),
      ],
    );

    final coverStack = Stack(
      fit: StackFit.expand,
      children: [
        BookCoverArt(
          book: book,
          dense: dense,
          borderRadius: isSelected ? (coverRadius - 2.5) : coverRadius,
          preferredWidth: widget.preferredCoverWidth,
        ),
        Positioned(
          right: dense ? 5 : 8,
          top: dense ? 5 : 8,
          child: selecting
              ? _SelectionBadge(
                  selected: isSelected,
                  theme: theme,
                  size: dense ? 24 : 28,
                )
              : _MenuButton(
                  book: book,
                  onSelected: _handleAction,
                  alpha: elevated ? 1.0 : 0.78,
                  size: dense ? 24 : 30,
                ),
        ),
        if (_hoverActivated && !selecting)
          Positioned(
            right: 12,
            bottom: 14,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _hovering ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: AnimatedSlide(
                  offset: _hovering ? Offset.zero : const Offset(0, 0.2),
                  duration: const Duration(milliseconds: 160),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.22),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          book.progress.isStarted ? '续读' : '阅读',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.arrow_forward_rounded,
                          size: 11,
                          color: Colors.white,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    final coverBox = _hoverActivated
        ? AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            decoration: coverDecoration,
            child: coverStack,
          )
        : DecoratedBox(
            decoration: coverDecoration,
            child: coverStack,
          );

    final titleLen = book.title.trim().runes.length;
    final slotBaseSize = dense ? 12.0 : 14.0;
    final cardTitleFontSize = titleLen > 16
        ? (dense ? 11.2 : 13.0)
        : slotBaseSize;
    final titleLineHeight = dense ? 1.22 : 1.24;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    // Reserve a uniform 2-line title slot so short and 40-char titles align
    // evenly along the cover baseline across every row.
    final titleSlotHeight =
        (slotBaseSize * titleLineHeight * 2 * textScale).ceilToDouble();

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: coverBox),
        SizedBox(height: dense ? 5 : 10),
        SizedBox(
          height: titleSlotHeight,
          child: Align(
            alignment: Alignment.topLeft,
            child: Text(
              book.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: cardTitleFontSize,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
                letterSpacing: dense || titleLen > 16 ? 0 : 0.1,
                height: titleLineHeight,
              ),
            ),
          ),
        ),
        SizedBox(height: dense ? 2 : 3),
        Row(
          children: [
            Expanded(
              child: Text(
                book.progress.isStarted
                    ? (dense
                        ? '第${book.progress.chapterIndex + 1}/${book.chapterCount}章'
                        : '第 ${book.progress.chapterIndex + 1} / ${book.chapterCount} 章')
                    : (dense ? '${book.chapterCount}章·未读' : '${book.chapterCount} 章 · 未读'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: dense ? 10 : 11,
                  color: surface.muted,
                ),
              ),
            ),
            if (book.progress.isStarted) ...[
              SizedBox(width: dense ? 4 : 6),
              Text(
                Fmt.percent(progress),
                style: TextStyle(
                  fontSize: dense ? 10 : 11,
                  fontWeight: FontWeight.w600,
                  color: progress >= 0.999
                      ? surface.seal
                      : theme.colorScheme.primary,
                ),
              ),
            ],
          ],
        ),
        SizedBox(height: dense ? 4 : 7),
        _SlimProgressBar(
          value: progress,
          height: dense ? 2.5 : 3.5,
          backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.10),
          color: progress >= 0.999
              ? surface.seal
              : theme.colorScheme.primary,
        ),
      ],
    );

    return Semantics(
      button: true,
      selected: isSelected,
      label: selecting
          ? '${isSelected ? '取消选择' : '选择'}《${book.title}》'
          : '打开《${book.title}》',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() {
          _hoverActivated = true;
          _hovering = true;
        }),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          onTap: selecting
              ? (widget.onToggleSelect ?? widget.onOpen)
              : widget.onOpen,
          onSecondaryTapDown: selecting
              ? null
              : (details) => _showContextMenu(details.globalPosition),
          onLongPressStart: selecting
              ? null
              : (details) => _showContextMenu(details.globalPosition),
          behavior: HitTestBehavior.opaque,
          child: _hoverActivated
              ? AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  transform: Matrix4.translationValues(
                    0,
                    elevated ? -4.0 : 0.0,
                    0,
                  ),
                  child: column,
                )
              : column,
        ),
      ),
    );
  }
}

/// Editorial list representation of a book for larger collections.
class BookListTile extends StatefulWidget {
  const BookListTile({
    super.key,
    required this.book,
    required this.onOpen,
    required this.onInfo,
    required this.onResetProgress,
    required this.onDelete,
    this.selectionMode = false,
    this.selected = false,
    this.onToggleSelect,
    this.dense = false,
  });

  final Book book;
  final VoidCallback onOpen;
  final VoidCallback onInfo;
  final VoidCallback onResetProgress;
  final VoidCallback onDelete;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onToggleSelect;
  final bool dense;

  @override
  State<BookListTile> createState() => _BookListTileState();
}

class _BookListTileState extends State<BookListTile> {
  bool _hovering = false;
  bool _hoverActivated = false;

  Future<void> _showContextMenu(Offset globalPosition) async {
    HapticFeedback.selectionClick();
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final theme = Theme.of(context);
    final selected = await showMenu<BookCardAction>(
      context: context,
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: _buildBookMenuItems(theme, widget.book),
    );
    if (!mounted || selected == null) return;
    _handleAction(selected);
  }

  void _handleAction(BookCardAction action) {
    switch (action) {
      case BookCardAction.open:
        widget.onOpen();
        break;
      case BookCardAction.info:
        widget.onInfo();
        break;
      case BookCardAction.resetProgress:
        widget.onResetProgress();
        break;
      case BookCardAction.delete:
        widget.onDelete();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    final book = widget.book;
    final progress = book.progress.percent.clamp(0.0, 1.0);
    final remainingChars =
        ((1.0 - progress) * book.charCount).round().clamp(0, book.charCount);
    final selecting = widget.selectionMode;
    final isSelected = selecting && widget.selected;
    final dense = widget.dense;
    final titleLen = book.title.trim().runes.length;
    final titleFontSize = dense
        ? (titleLen > 30 ? 11.4 : (titleLen > 14 ? 12.2 : 14.0))
        : (titleLen > 28 ? 13.8 : (titleLen > 14 ? 15.0 : 17.0));

    final tileDecoration = BoxDecoration(
      color: isSelected
          ? theme.colorScheme.primary.withValues(alpha: 0.08)
          : (_hovering ? surface.elevated : surface.card),
      borderRadius: BorderRadius.circular(dense ? 13 : 16),
      border: Border.all(
        color: isSelected
            ? theme.colorScheme.primary
            : (_hovering
                ? theme.colorScheme.primary.withValues(alpha: 0.35)
                : surface.hairline),
        width: isSelected ? 1.6 : 1,
      ),
      boxShadow: [
        if (_hovering && !selecting)
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
      ],
    );

    final content = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: selecting
            ? (widget.onToggleSelect ?? widget.onOpen)
            : widget.onOpen,
        borderRadius: BorderRadius.circular(dense ? 13 : 16),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: dense ? 10 : 14,
            vertical: dense ? 5 : 14,
          ),
          child: Row(
            children: [
              SizedBox(
                width: dense ? 42 : 56,
                height: dense ? 58 : 76,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(dense ? 7 : 9),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.13),
                        blurRadius: dense ? 4 : 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: BookCoverArt(
                    book: book,
                    compact: true,
                    showWatermark: false,
                    showTitle: false,
                    borderRadius: dense ? 7 : 9,
                  ),
                ),
              ),
              SizedBox(width: dense ? 11 : 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            book.title,
                            maxLines: titleLen > 14 ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.serif(
                              titleFontSize,
                              color: theme.colorScheme.onSurface,
                              height: dense ? 1.15 : 1.2,
                              letterSpacing: titleLen > 18 ? 0.15 : 0.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (book.progress.isStarted)
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: dense ? 6.5 : 8,
                              vertical: dense ? 1.5 : 3,
                            ),
                            decoration: BoxDecoration(
                              color: progress >= 0.999
                                  ? surface.sealSoft
                                  : theme.colorScheme.primary
                                      .withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              progress >= 0.999
                                  ? '已读完'
                                  : Fmt.percent(progress),
                              style: TextStyle(
                                fontSize: dense ? 10 : 11,
                                fontWeight: FontWeight.w600,
                                color: progress >= 0.999
                                    ? surface.seal
                                    : theme.colorScheme.primary,
                              ),
                            ),
                          )
                        else
                          Text(
                            '未读',
                            style: TextStyle(
                              fontSize: dense ? 10 : 11,
                              color: surface.muted,
                            ),
                          ),
                      ],
                    ),
                    SizedBox(height: dense ? 2 : 5),
                    Text(
                      '${book.displayAuthor} · ${book.formatTag} · ${book.chapterCount} 章 · ${Fmt.charCount(book.charCount)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: dense ? 10.5 : 11.5,
                        color: surface.muted,
                      ),
                    ),
                    SizedBox(height: dense ? 2 : 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            book.progress.isStarted
                                ? (book.lastChapterTitle.isEmpty
                                    ? '第 ${book.progress.chapterIndex + 1} 章'
                                    : book.lastChapterTitle)
                                : '点击开始阅读',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: dense ? 10.5 : 12,
                              color: book.progress.isStarted
                                  ? theme.colorScheme.onSurface
                                      .withValues(alpha: 0.78)
                                  : surface.muted,
                            ),
                          ),
                        ),
                        if (book.progress.isStarted && progress < 0.999) ...[
                          const SizedBox(width: 8),
                          Text(
                            '还需${Fmt.remainingTime(remainingChars)}',
                            style: TextStyle(
                              fontSize: dense ? 10 : 11,
                              color: surface.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: dense ? 3.5 : 8),
                    _SlimProgressBar(
                      value: progress,
                      height: dense ? 2.5 : 3,
                      backgroundColor:
                          theme.colorScheme.primary.withValues(alpha: 0.10),
                      color: progress >= 0.999
                          ? surface.seal
                          : theme.colorScheme.primary,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              selecting
                  ? _SelectionBadge(
                      selected: isSelected,
                      theme: theme,
                      size: dense ? 24 : 28,
                    )
                  : _MenuButton(
                      book: book,
                      onSelected: _handleAction,
                      lightHost: true,
                      size: dense ? 26 : 30,
                    ),
            ],
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      selected: isSelected,
      label: selecting
          ? '${isSelected ? '取消选择' : '选择'}《${book.title}》'
          : '打开《${book.title}》',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() {
          _hoverActivated = true;
          _hovering = true;
        }),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          onSecondaryTapDown: selecting
              ? null
              : (details) => _showContextMenu(details.globalPosition),
          onLongPressStart: selecting
              ? null
              : (details) => _showContextMenu(details.globalPosition),
          child: _hoverActivated
              ? AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: tileDecoration,
                  child: content,
                )
              : DecoratedBox(
                  decoration: tileDecoration,
                  child: content,
                ),
        ),
      ),
    );
  }
}

class _SelectionBadge extends StatelessWidget {
  const _SelectionBadge({
    required this.selected,
    required this.theme,
    this.size = 28,
  });

  final bool selected;
  final ThemeData theme;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected
            ? theme.colorScheme.primary
            : Colors.black.withValues(alpha: 0.28),
        border: Border.all(
          color: selected
              ? theme.colorScheme.primary
              : Colors.white.withValues(alpha: 0.72),
          width: 1.5,
        ),
      ),
      child: Icon(
        selected ? Icons.check_rounded : Icons.circle_outlined,
        size: size * (selected ? 0.6 : 0.54),
        color: Colors.white.withValues(alpha: selected ? 1.0 : 0.7),
      ),
    );
  }
}

List<PopupMenuEntry<BookCardAction>> _buildBookMenuItems(
  ThemeData theme,
  Book book,
) =>
    [
      PopupMenuItem(
        value: BookCardAction.open,
        child: _MenuRow(
          icon: Icons.play_arrow_rounded,
          label: book.progress.isStarted ? '继续阅读' : '开始阅读',
        ),
      ),
      const PopupMenuItem(
        value: BookCardAction.info,
        child: _MenuRow(icon: Icons.info_outline_rounded, label: '书籍信息'),
      ),
      if (book.progress.isStarted)
        const PopupMenuItem(
          value: BookCardAction.resetProgress,
          child: _MenuRow(icon: Icons.restart_alt_rounded, label: '重置进度'),
        ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: BookCardAction.delete,
        child: _MenuRow(
          icon: Icons.delete_outline_rounded,
          label: '移出书架',
          color: theme.colorScheme.error,
        ),
      ),
    ];

class _MenuButton extends StatelessWidget {
  const _MenuButton({
    required this.book,
    required this.onSelected,
    this.lightHost = false,
    this.alpha = 1.0,
    this.size = 30,
  });

  final Book book;
  final ValueChanged<BookCardAction> onSelected;
  final bool lightHost;
  final double alpha;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    return PopupMenuButton<BookCardAction>(
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      color: theme.colorScheme.surface,
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: onSelected,
      itemBuilder: (context) => _buildBookMenuItems(theme, book),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: lightHost
              ? surface.tint.withValues(alpha: 0.7 * alpha)
              : Colors.black.withValues(alpha: 0.22 * alpha),
          border: Border.all(
            color: lightHost
                ? surface.hairline
                : Colors.white.withValues(alpha: 0.18 * alpha),
          ),
        ),
        child: Icon(
          Icons.more_horiz_rounded,
          size: size * 0.57,
          color: lightHost
              ? theme.colorScheme.onSurface.withValues(alpha: 0.75 * alpha)
              : Colors.white.withValues(alpha: 0.94 * alpha),
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effective = color ?? theme.colorScheme.onSurface;
    return Row(
      children: [
        Icon(icon, size: 18, color: effective),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(fontSize: 13, color: effective),
        ),
      ],
    );
  }
}
