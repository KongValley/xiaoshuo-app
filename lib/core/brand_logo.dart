import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Visual variant of the ShiJuan Reader brand mark.
enum ShijuanLogoVariant {
  /// Full rounded-square warm paper badge housing the vermilion Scroll Seal S.
  emblem,

  /// Standalone Scroll Seal S mark without the outer badge background.
  mark,
}

/// Vector brand mark for 拾卷 (ShiJuan Reader):
/// "Scroll Seal S" (印卷 S 门) — two interlocking scroll halves carving an
/// equal-width S inside a Chinese chop-seal silhouette.
class ShijuanLogo extends StatelessWidget {
  const ShijuanLogo({
    super.key,
    this.size = 40,
    this.variant = ShijuanLogoVariant.emblem,
    this.pageColor,
    this.inkColor,
    this.accentColor,
  });

  final double size;
  final ShijuanLogoVariant variant;
  final Color? pageColor;
  final Color? inkColor;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolvedBadge = pageColor ?? const Color(0xFFFFF9EE);
    final resolvedSecondary = inkColor ?? const Color(0xFF734F30);
    final resolvedPrimary = accentColor ??
        (variant == ShijuanLogoVariant.mark && isDark
            ? const Color(0xFFD8644B)
            : const Color(0xFFC1442D));

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: ShijuanLogoPainter(
          variant: variant,
          pageColor: resolvedBadge,
          inkColor: resolvedSecondary,
          accentColor: resolvedPrimary,
          isDarkHost: isDark,
          useSmallOpticalCut: size <= 26,
        ),
      ),
    );
  }
}

class ShijuanLogoPainter extends CustomPainter {
  const ShijuanLogoPainter({
    this.variant = ShijuanLogoVariant.emblem,
    this.pageColor = const Color(0xFFFFF9EE),
    this.inkColor = const Color(0xFF734F30),
    this.accentColor = const Color(0xFFC1442D),
    this.isDarkHost = false,
    this.transparentBackdrop = false,
    this.drawHairline = true,
    this.useSmallOpticalCut = false,
  });

  final ShijuanLogoVariant variant;
  final Color pageColor;
  final Color inkColor;
  final Color accentColor;
  final bool isDarkHost;
  final bool transparentBackdrop;
  final bool drawHairline;
  final bool useSmallOpticalCut;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    if (side <= 0) return;

    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    final s = side / 256.0;
    canvas.scale(s, s);

    if (variant == ShijuanLogoVariant.emblem && !transparentBackdrop) {
      _paintEmblemBackdrop(canvas);
    }

    _paintScrollSeal(canvas, side: side);

    canvas.restore();
  }

  void _paintEmblemBackdrop(Canvas canvas) {
    const outerRect = Rect.fromLTWH(0, 0, 256, 256);
    final outerRRect = RRect.fromRectAndRadius(
      outerRect,
      const Radius.circular(58),
    );
    canvas.drawRRect(outerRRect, Paint()..color = pageColor);

    if (drawHairline && !isDarkHost) {
      final hairline = RRect.fromRectAndRadius(
        const Rect.fromLTWH(1.4, 1.4, 253.2, 253.2),
        const Radius.circular(56.6),
      );
      canvas.drawRRect(
        hairline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = const Color(0x1E734F30),
      );
    }
  }

  void _paintScrollSeal(Canvas canvas, {required double side}) {
    final isEmblem = variant == ShijuanLogoVariant.emblem;
    final smallCut = useSmallOpticalCut || side <= 26;
    final double channel = smallCut ? 32.0 : 28.0;
    const double inset = 32.0;
    const double rx = 26.0;
    const double maxX = 256.0 - inset;
    const double yMouth = inset + rx;
    final double c1Y = (yMouth + 128.0 + channel / 2.0) / 2.0;
    final double rOut = c1Y - yMouth;
    final double rIn = rOut - channel;
    final double c2Y = 256.0 - c1Y;
    const double c1X = 106.0;
    const double c2X = 150.0;

    canvas.save();
    // Inside the emblem card, scale the 192x192 seal cleanly to ~60% of tile
    // (matching export_variants.py optical safe padding). Standalone mark fills ~84%.
    final double scaleFactor = isEmblem ? 0.80 : 1.12;
    canvas.translate(128.0, 128.0);
    canvas.scale(scaleFactor, scaleFactor);
    canvas.translate(-128.0, -128.0);

    final paint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final upperScroll = Path()
      ..moveTo(inset + rx, inset)
      ..lineTo(maxX - rx, inset)
      ..arcToPoint(
        const Offset(maxX, yMouth),
        radius: const Radius.circular(rx),
        clockwise: true,
      )
      ..lineTo(c1X, yMouth)
      ..arcToPoint(
        Offset(c1X, c1Y + rOut),
        radius: Radius.circular(rOut),
        clockwise: false,
      )
      ..lineTo(c2X, c1Y + rOut)
      ..arcToPoint(
        Offset(c2X, c2Y + rIn),
        radius: Radius.circular(rIn),
        clockwise: true,
      )
      ..lineTo(inset, c2Y + rIn)
      ..lineTo(inset, yMouth)
      ..arcToPoint(
        const Offset(inset + rx, inset),
        radius: const Radius.circular(rx),
        clockwise: true,
      )
      ..close();

    final lowerScroll = Path()
      ..moveTo(maxX - rx, maxX)
      ..lineTo(inset + rx, maxX)
      ..arcToPoint(
        const Offset(inset, maxX - rx),
        radius: const Radius.circular(rx),
        clockwise: true,
      )
      ..lineTo(c2X, maxX - rx)
      ..arcToPoint(
        Offset(c2X, c2Y - rOut),
        radius: Radius.circular(rOut),
        clockwise: false,
      )
      ..lineTo(c1X, c2Y - rOut)
      ..arcToPoint(
        Offset(c1X, c1Y - rIn),
        radius: Radius.circular(rIn),
        clockwise: true,
      )
      ..lineTo(maxX, c1Y - rIn)
      ..lineTo(maxX, maxX - rx)
      ..arcToPoint(
        const Offset(maxX - rx, maxX),
        radius: const Radius.circular(rx),
        clockwise: true,
      )
      ..close();

    canvas.drawPath(upperScroll, paint);
    canvas.drawPath(lowerScroll, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ShijuanLogoPainter oldDelegate) =>
      oldDelegate.variant != variant ||
      oldDelegate.pageColor != pageColor ||
      oldDelegate.inkColor != inkColor ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.isDarkHost != isDarkHost ||
      oldDelegate.transparentBackdrop != transparentBackdrop ||
      oldDelegate.drawHairline != drawHairline ||
      oldDelegate.useSmallOpticalCut != useSmallOpticalCut;
}

/// Brand lockup displaying the vector Scroll Seal S alongside the serif wordmark.
class ShijuanBrandLockup extends StatelessWidget {
  const ShijuanBrandLockup({
    super.key,
    this.logoSize = 34,
    this.compact = false,
  });

  final double logoSize;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ShijuanLogo(size: logoSize, variant: ShijuanLogoVariant.emblem),
        SizedBox(width: compact ? 10 : 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '拾卷',
              style: TextStyle(
                fontFamily: 'Modu Song',
                fontFamilyFallback: const ['Modu WenKai', 'serif'],
                fontSize: compact ? 18 : 21,
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurface,
                height: 1.1,
                letterSpacing: 1.8,
              ),
            ),
            if (!compact) ...[
              const SizedBox(height: 2),
              Text(
                'SHIJUAN READER',
                style: TextStyle(
                  fontFamily: 'Modu Hei',
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 2.0,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.48),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
