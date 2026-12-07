import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/brand_logo.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../data/library_repository.dart';

typedef ExternalUrlLauncher = Future<bool> Function(Uri uri);

/// Full-page About screen combining author GitHub profile cards (inspired by
/// `timmer-flutter`) with ShiJuan Reader's offline library diagnostics.
class AboutPage extends StatelessWidget {
  const AboutPage({
    super.key,
    required this.library,
    this.onCompressLegacy,
    this.onOpenUrl,
  });

  final LibraryRepository library;
  final VoidCallback? onCompressLegacy;

  /// Optional override for launching external links (useful in tests).
  final ExternalUrlLauncher? onOpenUrl;

  static const String appName = '拾卷 · ShiJuan Reader';
  static const String appVersion = 'v1.3.2';
  static const String githubName = '大鹏';
  static const String githubUsername = 'KongValley';
  static const String githubAvatarAsset = 'assets/images/github_avatar.jpg';
  static const String githubBio = "console.log('Hello World!');";
  static const String githubLocation = 'Ningbo, Zhejiang, China';
  static const int githubPublicRepos = 64;
  static const String githubProfileUrl = 'https://github.com/KongValley';
  static const String repoUrl = 'https://github.com/KongValley/xiaoshuo-app';
  static const String releasesUrl =
      'https://github.com/KongValley/xiaoshuo-app/releases';

  Future<void> _openExternalUrl(
    BuildContext context, {
    required String url,
    required String label,
  }) async {
    final uri = Uri.parse(url);
    var launched = false;
    try {
      if (onOpenUrl != null) {
        launched = await onOpenUrl!(uri);
      } else {
        launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      launched = false;
    }

    if (launched || !context.mounted) return;

    await Clipboard.setData(ClipboardData(text: url));
    if (!context.mounted) return;
    _showSnack(context, '无法直接打开$label，已复制链接：$url');
  }

  Future<void> _copyText(
    BuildContext context, {
    required String text,
    required String label,
  }) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    _showSnack(context, '已复制$label：$text');
  }

  void _showSnack(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  KeyEventResult _handleKeyEvent(BuildContext context, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }

    if (Tooltip.dismissAllToolTips()) {
      return KeyEventResult.handled;
    }
    Navigator.of(context).maybePop();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final surface = theme.extension<AppSurface>()!;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.overlayStyle(theme.brightness),
      child: FocusScope(
        autofocus: true,
        onKeyEvent: (_, event) => _handleKeyEvent(context, event),
        child: Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          appBar: AppBar(
            backgroundColor: surface.canvasTop.withValues(alpha: 0.94),
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              tooltip: '返回',
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            title: Text(
              '关于拾卷',
              style: AppTheme.serif(
                20,
                color: colorScheme.onSurface,
                letterSpacing: 0.6,
              ),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: surface.hairline),
            ),
          ),
          body: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [surface.canvasTop, surface.canvasBottom],
              ),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _AnimatedEntrance(
                          child: _AboutCard(
                            surface: surface,
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              children: [
                                _BouncyPress(
                                  pressedScale: 0.94,
                                  child: GestureDetector(
                                    onTap: () => _openExternalUrl(
                                      context,
                                      url: githubProfileUrl,
                                      label: 'GitHub 主页',
                                    ),
                                    child: Container(
                                      width: 84,
                                      height: 84,
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: [
                                            colorScheme.primary,
                                            surface.seal,
                                          ],
                                        ),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          color: surface.card,
                                          shape: BoxShape.circle,
                                        ),
                                        child: ClipOval(
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              Container(
                                                color: colorScheme
                                                    .primaryContainer,
                                                alignment: Alignment.center,
                                                child: Icon(
                                                  Icons.person_rounded,
                                                  size: 32,
                                                  color: colorScheme
                                                      .onPrimaryContainer,
                                                ),
                                              ),
                                              Image.asset(
                                                githubAvatarAsset,
                                                key: const Key(
                                                  'img_github_avatar',
                                                ),
                                                fit: BoxFit.cover,
                                                gaplessPlayback: true,
                                                frameBuilder: (
                                                  context,
                                                  child,
                                                  frame,
                                                  wasSynchronouslyLoaded,
                                                ) {
                                                  if (wasSynchronouslyLoaded) {
                                                    return child;
                                                  }
                                                  return AnimatedOpacity(
                                                    opacity:
                                                        frame == null ? 0.0 : 1.0,
                                                    duration: const Duration(
                                                      milliseconds: 220,
                                                    ),
                                                    curve: Curves.easeOutCubic,
                                                    child: child,
                                                  );
                                                },
                                                errorBuilder: (_, _, _) =>
                                                    const SizedBox.shrink(),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      githubName,
                                      style: theme.textTheme.headlineSmall
                                          ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colorScheme.primaryContainer,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '@$githubUsername',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                          color: colorScheme.onPrimaryContainer,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: surface.tint,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: surface.hairline),
                                  ),
                                  child: Text(
                                    githubBio,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontFamily: 'monospace',
                                      fontFamilyFallback: const [
                                        'Consolas',
                                        'Courier New',
                                      ],
                                      color: colorScheme.onSurface,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                const Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    _ProfileMetaChip(
                                      icon: Icons.location_on_outlined,
                                      label: githubLocation,
                                    ),
                                    _ProfileMetaChip(
                                      icon: Icons.folder_copy_outlined,
                                      label: '$githubPublicRepos 个公开仓库',
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 18),
                                Row(
                                  children: [
                                    Expanded(
                                      child: FilledButton.icon(
                                        key: const Key(
                                          'btn_open_github_profile',
                                        ),
                                        onPressed: () => _openExternalUrl(
                                          context,
                                          url: githubProfileUrl,
                                          label: 'GitHub 主页',
                                        ),
                                        style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 12,
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.open_in_new_rounded,
                                          size: 18,
                                        ),
                                        label: const FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text('访问 GitHub 主页'),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    OutlinedButton.icon(
                                      key: const Key(
                                        'btn_copy_github_profile',
                                      ),
                                      onPressed: () => _copyText(
                                        context,
                                        text: githubProfileUrl,
                                        label: 'GitHub 链接',
                                      ),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 12,
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.copy_rounded,
                                        size: 17,
                                      ),
                                      label: const Text('复制'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        _AnimatedEntrance(
                          delay: const Duration(milliseconds: 60),
                          child: _AboutCard(
                            surface: surface,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'GitHub 相关链接',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                _LinkItemTile(
                                  icon: Icons.person_outline_rounded,
                                  title: '个人 GitHub 主页',
                                  subtitle: githubProfileUrl,
                                  onOpen: () => _openExternalUrl(
                                    context,
                                    url: githubProfileUrl,
                                    label: 'GitHub 主页',
                                  ),
                                  onCopy: () => _copyText(
                                    context,
                                    text: githubProfileUrl,
                                    label: 'GitHub 链接',
                                  ),
                                ),
                                Divider(height: 10, color: surface.hairline),
                                _LinkItemTile(
                                  icon: Icons.source_outlined,
                                  title: '本项目仓库 · xiaoshuo-app',
                                  subtitle: repoUrl,
                                  onOpen: () => _openExternalUrl(
                                    context,
                                    url: repoUrl,
                                    label: '项目仓库',
                                  ),
                                  onCopy: () => _copyText(
                                    context,
                                    text: repoUrl,
                                    label: '仓库链接',
                                  ),
                                ),
                                Divider(height: 10, color: surface.hairline),
                                _LinkItemTile(
                                  icon: Icons.new_releases_outlined,
                                  title: '版本发布 · Releases',
                                  subtitle: releasesUrl,
                                  onOpen: () => _openExternalUrl(
                                    context,
                                    url: releasesUrl,
                                    label: '版本发布页',
                                  ),
                                  onCopy: () => _copyText(
                                    context,
                                    text: releasesUrl,
                                    label: '发布页链接',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        _AnimatedEntrance(
                          delay: const Duration(milliseconds: 120),
                          child: AnimatedBuilder(
                            animation: library,
                            builder: (context, _) {
                              final dataDir = library.booksDirectory.parent.path;
                              final bookCount = library.books.length;
                              final storageBytes = library.storageBytes;
                              final legacyCount = library.legacyUncompressedCount;
                              return _AboutCard(
                                surface: surface,
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const ShijuanLogo(
                                          size: 46,
                                          variant: ShijuanLogoVariant.emblem,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                appName,
                                                style: AppTheme.serif(
                                                  17,
                                                  color: colorScheme.onSurface,
                                                  letterSpacing: 0.4,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '当前版本 $appVersion',
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                  color: surface.muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: surface.sealSoft,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: surface.seal
                                                  .withValues(alpha: 0.25),
                                            ),
                                          ),
                                          child: Text(
                                            appVersion,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: surface.seal,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      '静心离线 · 基于 Flutter 开发的跨平台多格式小说阅读器，支持 Windows 桌面端与 Android 移动端本地 Gzip 压缩藏书、智能重排与多规则分章。',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: surface.muted,
                                        height: 1.55,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    const Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        _TechBadge(label: 'Flutter'),
                                        _TechBadge(label: 'Material 3'),
                                        _TechBadge(label: 'Windows'),
                                        _TechBadge(label: 'Android'),
                                        _TechBadge(label: 'Gzip 压缩'),
                                      ],
                                    ),
                                    const SizedBox(height: 14),
                                    Divider(height: 1, color: surface.hairline),
                                    const SizedBox(height: 10),
                                    _DiagnosticRow(
                                      label: '当前藏书',
                                      value:
                                          '$bookCount 本 · 占用 ${Fmt.fileSize(storageBytes)}（Gzip 压缩存储）',
                                    ),
                                    const _DiagnosticRow(
                                      label: '支持格式',
                                      value:
                                          'TXT · EPUB · MOBI · AZW3 · PDF · Word',
                                    ),
                                    _DiagnosticRow(
                                      label: '书库目录',
                                      value: dataDir,
                                      trailing: IconButton(
                                        tooltip: '复制书库目录',
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 28,
                                          minHeight: 28,
                                        ),
                                        onPressed: () => _copyText(
                                          context,
                                          text: dataDir,
                                          label: '书库目录',
                                        ),
                                        icon: Icon(
                                          Icons.copy_rounded,
                                          size: 15,
                                          color: surface.muted,
                                        ),
                                      ),
                                    ),
                                    const _DiagnosticRow(
                                      label: '内置字体',
                                      value: '文楷 / 宋体 / 黑体（SIL OFL 1.1）',
                                    ),
                                    const _DiagnosticRow(
                                      label: '阅读快捷键',
                                      value:
                                          '← → 空格翻页 · M 菜单 · T 目录 · S 排版 · N 日夜',
                                    ),
                                    if (legacyCount > 0 &&
                                        onCompressLegacy != null) ...[
                                      const SizedBox(height: 12),
                                      Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: surface.tint,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                            color: surface.hairline,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                '检测到 $legacyCount 本旧版未压缩书籍，可一键压缩以节省约 50% 空间',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: surface.muted,
                                                  height: 1.45,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            TextButton(
                                              onPressed: () {
                                                Navigator.of(context).pop();
                                                onCompressLegacy!();
                                              },
                                              child: const Text('一键压缩'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard({
    required this.surface,
    required this.padding,
    required this.child,
  });

  final AppSurface surface;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: surface.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: surface.hairline),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

class _ProfileMetaChip extends StatelessWidget {
  const _ProfileMetaChip({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: surface.tint,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: surface.hairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: theme.colorScheme.primary),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: surface.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkItemTile extends StatelessWidget {
  const _LinkItemTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onOpen,
    required this.onCopy,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onOpen;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return _BouncyPress(
      pressedScale: 0.985,
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '复制$title',
                visualDensity: VisualDensity.compact,
                onPressed: onCopy,
                icon: Icon(
                  Icons.copy_rounded,
                  size: 18,
                  color: theme.extension<AppSurface>()!.muted,
                ),
              ),
              Icon(
                Icons.open_in_new_rounded,
                size: 17,
                color: theme.extension<AppSurface>()!.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TechBadge extends StatelessWidget {
  const _TechBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colorScheme.onPrimaryContainer,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _DiagnosticRow extends StatelessWidget {
  const _DiagnosticRow({
    required this.label,
    required this.value,
    this.trailing,
  });

  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).extension<AppSurface>()!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              label,
              style: TextStyle(fontSize: 11.5, color: surface.muted),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurface,
                height: 1.45,
              ),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 4),
            trailing!,
          ],
        ],
      ),
    );
  }
}

class _AnimatedEntrance extends StatefulWidget {
  const _AnimatedEntrance({
    required this.child,
    this.delay = Duration.zero,
  });

  final Widget child;
  final Duration delay;

  @override
  State<_AnimatedEntrance> createState() => _AnimatedEntranceState();
}

class _AnimatedEntranceState extends State<_AnimatedEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _opacity = curved;
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(curved);

    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      _delayTimer = Timer(widget.delay, () {
        if (mounted) {
          _controller.forward();
        }
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}

class _BouncyPress extends StatefulWidget {
  const _BouncyPress({
    required this.child,
    this.pressedScale = 0.97,
  });

  final Widget child;
  final double pressedScale;

  @override
  State<_BouncyPress> createState() => _BouncyPressState();
}

class _BouncyPressState extends State<_BouncyPress> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}
