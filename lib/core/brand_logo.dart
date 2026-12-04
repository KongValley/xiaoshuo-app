import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Visual variant of the ShiJuan Reader brand mark.
enum ShijuanLogoVariant {
  /// Full rounded-square cream badge with tilted vermilion & gold folios.
  emblem,

  /// Standalone tilted folio mark without the outer badge background.
  mark,
}

/// Vector brand mark for 拾卷 (ShiJuan Reader):
/// two dynamic overlapping slanted sheets in warm cream negative-space cut,
/// pairing a vermilion foreground page, golden under-page, bookmark notch,
/// oblique typography strokes, and folded bottom-right page curl.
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
    final brightness = Theme.of(context).brightness;
    final resolvedBadge = pageColor ?? const Color(0xFFFFF9EE);
    final resolvedUnderPage = inkColor ?? const Color(0xFFF2BF38);
    final resolvedPrimary = accentColor ?? const Color(0xFFCF3A28);

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: ShijuanLogoPainter(
          variant: variant,
          pageColor: resolvedBadge,
          inkColor: resolvedUnderPage,
          accentColor: resolvedPrimary,
          isDarkHost: brightness == Brightness.dark,
        ),
      ),
    );
  }
}

class ShijuanLogoPainter extends CustomPainter {
  const ShijuanLogoPainter({
    this.variant = ShijuanLogoVariant.emblem,
    this.pageColor = const Color(0xFFFFF9EE),
    this.inkColor = const Color(0xFFF2BF38),
    this.accentColor = const Color(0xFFCF3A28),
    this.isDarkHost = false,
    this.transparentBackdrop = false,
    this.drawHairline = true,
  });

  final ShijuanLogoVariant variant;
  final Color pageColor;
  final Color inkColor;
  final Color accentColor;
  final bool isDarkHost;
  final bool transparentBackdrop;
  final bool drawHairline;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    if (side <= 0) return;

    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    final s = side / 120.0;
    canvas.scale(s, s);

    if (variant == ShijuanLogoVariant.emblem && !transparentBackdrop) {
      _paintEmblemBackdrop(canvas);
    }

    _paintFolios(canvas);

    canvas.restore();
  }

  void _paintEmblemBackdrop(Canvas canvas) {
    const outerRect = Rect.fromLTWH(0, 0, 120, 120);
    final outerRRect = RRect.fromRectAndRadius(
      outerRect,
      const Radius.circular(28),
    );
    canvas.drawRRect(outerRRect, Paint()..color = pageColor);

    if (drawHairline && !isDarkHost) {
      final hairline = RRect.fromRectAndRadius(
        const Rect.fromLTWH(0.65, 0.65, 118.7, 118.7),
        const Radius.circular(27.35),
      );
      canvas.drawRRect(
        hairline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = const Color(0x16734F30),
      );
    }
  }

  void _paintFolios(Canvas canvas) {
    final isEmblem = variant == ShijuanLogoVariant.emblem;
    const layerBounds = Rect.fromLTWH(-12, -12, 144, 144);
    final clearPaint = Paint()..blendMode = BlendMode.clear;
    const tiltBack = 9.0 * math.pi / 180.0;
    const tiltFront = -7.0 * math.pi / 180.0;

    canvas.save();
    if (!isEmblem) {
      canvas.translate(60, 60);
      canvas.scale(1.18, 1.18);
      canvas.translate(-60, -60);
    }

    // 1. Rear golden lifted sheet, cleanly carved around the foreground page.
    canvas.saveLayer(layerBounds, Paint());
    canvas.save();
    canvas.translate(60, 60);
    canvas.rotate(tiltBack);
    canvas.translate(-60, -60);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(34, 20, 62, 57),
        const Radius.circular(6),
      ),
      Paint()..color = inkColor,
    );
    canvas.restore();

    // Carve transparent negative-space separation channel around front folio.
    canvas.save();
    canvas.translate(60, 60);
    canvas.rotate(tiltFront);
    canvas.translate(-60, -60);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(21, 21, 64, 80),
        const Radius.circular(8),
      ),
      clearPaint,
    );
    canvas.restore();
    canvas.restore(); // Commit rear golden sheet layer.

    // 2. Foreground vermilion sheet with negative-space cutouts & corner curl.
    canvas.saveLayer(layerBounds, Paint());
    canvas.translate(60, 60);
    canvas.rotate(tiltFront);
    canvas.translate(-60, -60);

    final frontSheet = Path()
      ..moveTo(25, 29)
      ..quadraticBezierTo(25, 24, 30, 24)
      ..lineTo(76, 24)
      ..quadraticBezierTo(81, 24, 81, 29)
      ..lineTo(80.6, 80.5)
      ..lineTo(66.5, 94.6)
      ..lineTo(30, 95)
      ..quadraticBezierTo(25, 95, 25, 90)
      ..close();
    canvas.drawPath(frontSheet, Paint()..color = accentColor);

    // Swallowtail bookmark cutout punching cleanly through top-right edge.
    final bookmarkCut = Path()
      ..moveTo(55, 23.2)
      ..lineTo(69, 23.2)
      ..lineTo(69, 49)
      ..lineTo(62, 43)
      ..lineTo(55, 49)
      ..close();
    canvas.drawPath(bookmarkCut, clearPaint);

    // Two oblique typography cut strips echoing the forward slant.
    final line1 = Path()
      ..moveTo(35, 61)
      ..lineTo(58, 58.5)
      ..lineTo(56.5, 64.5)
      ..lineTo(33.5, 67)
      ..close();
    final line2 = Path()
      ..moveTo(35, 72.5)
      ..lineTo(51, 70.7)
      ..lineTo(49.5, 76.7)
      ..lineTo(33.5, 78.5)
      ..close();
    canvas.drawPath(line1, clearPaint);
    canvas.drawPath(line2, clearPaint);

    // Folded bottom-right paper curl in soft coral tint.
    final curlColor = Color.lerp(accentColor, Colors.white, 0.56)!;
    final curl = Path()
      ..moveTo(66, 95.3)
      ..lineTo(66, 85)
      ..quadraticBezierTo(66, 80, 71, 80)
      ..lineTo(81.3, 80)
      ..close();
    canvas.drawPath(curl, Paint()..color = curlColor);

    canvas.restore(); // Commit foreground sheet layer.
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
      oldDelegate.drawHairline != drawHairline;
}

/// Brand lockup displaying the vector mark alongside the serif wordmark.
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
                fontFamily: 'Modu WenKai',
                fontFamilyFallback: const ['Modu Song', 'serif'],
                fontSize: compact ? 18 : 21,
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurface,
                height: 1.1,
                letterSpacing: 1.4,
              ),
            ),
            if (!compact) ...[
              const SizedBox(height: 2),
              Text(
                'SHIJUAN READER',
                style: TextStyle(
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
