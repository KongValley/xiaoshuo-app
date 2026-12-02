import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Material-inspired adaptive size buckets shared by phone, tablet, and desktop layouts.
enum AppSizeClass {
  /// Narrow phone portrait & split-screen panes (< 600dp).
  compact,

  /// Large foldables, portrait tablets, and compact landscape panes (600..919dp).
  medium,

  /// Landscape tablets and desktop windows (>= 920dp).
  expanded,
}

/// Immutable adaptive layout metrics computed from current window dimensions.
class AppAdaptive {
  const AppAdaptive._(
    this.size, {
    this.denseBookshelf = false,
    this.textScale = 1.0,
  });

  factory AppAdaptive.of(BuildContext context) => AppAdaptive._(
        MediaQuery.sizeOf(context),
        denseBookshelf: Theme.of(context).platform == TargetPlatform.android,
        textScale: MediaQuery.textScalerOf(context).scale(1.0),
      );

  factory AppAdaptive.fromSize(
    Size size, {
    bool denseBookshelf = false,
    double textScale = 1.0,
  }) =>
      AppAdaptive._(
        size,
        denseBookshelf: denseBookshelf,
        textScale: textScale,
      );

  final Size size;
  final bool denseBookshelf;
  final double textScale;

  double get width => size.width;
  double get height => size.height;
  bool get isLandscape => width > height;

  AppSizeClass get sizeClass {
    if (width < 600) return AppSizeClass.compact;
    if (width < 920) return AppSizeClass.medium;
    return AppSizeClass.expanded;
  }

  bool get isCompact => sizeClass == AppSizeClass.compact;
  bool get isMedium => sizeClass == AppSizeClass.medium;
  bool get isExpanded => sizeClass == AppSizeClass.expanded;
  bool get isTabletOrLarger => width >= 600;
  bool get isShortLandscapePhone => isLandscape && height < 520;
  bool get showSplitShelfHero => width >= 840 && !isShortLandscapePhone;
  bool get useTwoColumnShelfList => width >= 760;

  /// Horizontal screen gutter that adapts smoothly across screen sizes.
  double get pagePadding {
    if (denseBookshelf) {
      if (isShortLandscapePhone) return 14;
      if (width < 600) return 12;
      if (width < 920) return 20;
      return 24;
    }
    if (width < 380) return 16;
    if (width < 600) return 20;
    if (width < 920) return 26;
    return 32;
  }

  double get gridGap {
    if (denseBookshelf) {
      if (width < 600) return 9;
      if (width < 920) return 12;
      return 16;
    }
    if (width < 460) return 14;
    if (width < 720) return 18;
    return 22;
  }

  double get gridMainGap {
    if (denseBookshelf) {
      return (width < 600 || isShortLandscapePhone) ? 10 : 14;
    }
    return width < 600 ? 20 : 26;
  }

  double get _extraTextScale => (textScale - 1.0).clamp(0.0, 0.35);

  double get shelfGridAspectRatio {
    final base = () {
      if (denseBookshelf) {
        if (isShortLandscapePhone) return 0.62;
        if (width < 390) return 0.58;
        if (width < 600) return 0.63;
        return 0.58;
      }
      return width < 600 ? 0.60 : 0.59;
    }();
    if (_extraTextScale <= 0.02) return base;
    return (base - _extraTextScale * 0.14).clamp(0.50, base);
  }

  double get shelfListItemExtent {
    final base = denseBookshelf ? 92.0 : 138.0;
    if (_extraTextScale <= 0.02) return base;
    return base + (_extraTextScale * 60.0).roundToDouble();
  }

  double get shelfTwoColumnListExtent {
    final base = denseBookshelf ? 90.0 : 126.0;
    if (_extraTextScale <= 0.02) return base;
    return base + (_extraTextScale * 56.0).roundToDouble();
  }

  static const double shelfMaxWidth = 1180;

  int shelfGridColumns(double contentWidth) {
    if (denseBookshelf) {
      if (contentWidth < 300) return 2;
      if (contentWidth < 520) return 3;
      if (contentWidth < 720) return 4;
      if (contentWidth < 920) return 5;
      if (contentWidth < 1120) return 6;
      return 7;
    }
    if (contentWidth < 460) return 2;
    if (contentWidth < 680) return 3;
    if (contentWidth < 940) return 4;
    if (contentWidth < 1140) return 5;
    return 6;
  }
}

/// How adaptive modal panels appear on larger screens while falling back to bottom sheets on phones.
enum AdaptivePanelPlacement {
  bottomOrCenteredDialog,
  bottomOrEndDrawer,
}

/// Presents a modal sheet on compact screens or a centered dialog / right drawer on tablet & desktop.
Future<T?> showAdaptivePanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  AdaptivePanelPlacement placement =
      AdaptivePanelPlacement.bottomOrCenteredDialog,
  double maxDialogWidth = 720,
  double maxDialogHeight = 680,
  double drawerWidth = 420,
  Color? barrierColor,
  String barrierLabel = '关闭面板',
}) {
  final size = MediaQuery.sizeOf(context);
  final useBottomSheet = switch (placement) {
    AdaptivePanelPlacement.bottomOrCenteredDialog => size.width < 600,
    AdaptivePanelPlacement.bottomOrEndDrawer => size.width < 700,
  };

  final resolvedBarrier =
      barrierColor ?? Colors.black.withValues(alpha: 0.28);

  if (useBottomSheet) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 680),
      barrierColor: resolvedBarrier,
      builder: builder,
    );
  }

  if (placement == AdaptivePanelPlacement.bottomOrEndDrawer) {
    final panelWidth = math.min(drawerWidth, size.width * 0.52);
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: barrierLabel,
      barrierColor: resolvedBarrier,
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return SafeArea(
          child: Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 10),
              child: SizedBox(
                width: panelWidth,
                height: double.infinity,
                child: builder(dialogContext),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.14, 0),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  final width = math.min(maxDialogWidth, size.width - 48);
  final height = math.min(maxDialogHeight, size.height * 0.88);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: resolvedBarrier,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width,
              maxHeight: height,
            ),
            child: builder(dialogContext),
          ),
        ),
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.965, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}
