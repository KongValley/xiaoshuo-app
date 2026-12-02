import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/models/reader_settings.dart';
import '../../data/settings_repository.dart';

/// Adaptive panel allowing users to tune both the app UI font scale
/// (bookshelf, menus, import manifest) and the default reader body font size.
class FontSettingsSheet extends StatelessWidget {
  const FontSettingsSheet({
    super.key,
    required this.settingsRepo,
    this.asDialog = false,
  });

  final SettingsRepository settingsRepo;
  final bool asDialog;

  static const _uiPresets = <({String label, double scale})>[
    (label: '紧凑', scale: 0.92),
    (label: '标准', scale: 1.00),
    (label: '舒适', scale: 1.10),
    (label: '大字', scale: 1.20),
  ];

  static const _readerPresets = <({String label, double size})>[
    (label: '16 pt', size: 16.0),
    (label: '19 pt', size: 19.0),
    (label: '22 pt', size: 22.0),
    (label: '26 pt', size: 26.0),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;

    return AnimatedBuilder(
      animation: settingsRepo,
      builder: (context, _) {
        final settings = settingsRepo.settings;
        final uiScale = settings.uiFontScale;
        final readerSettings = settings.reader;
        final readerPalette = ReaderPalette.of(readerSettings.theme);
        final uiPercent = (uiScale * 100).round();
        final isCustomized = (uiScale - 1.0).abs() > 0.005 ||
            (readerSettings.fontSize - 19.0).abs() > 0.1;

        return Padding(
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: Material(
            color: surface.card,
            elevation: asDialog ? 16 : 0,
            shadowColor: Colors.black.withValues(alpha: 0.22),
            borderRadius: asDialog
                ? BorderRadius.circular(22)
                : const BorderRadius.vertical(top: Radius.circular(22)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, asDialog ? 16 : 10, 20, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!asDialog) ...[
                      Center(
                        child: Container(
                          width: 38,
                          height: 4,
                          decoration: BoxDecoration(
                            color: surface.muted.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '字体大小设置',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.serif(
                                  20,
                                  color: theme.colorScheme.onSurface,
                                  letterSpacing: 0.6,
                                ),
                              ),
                              Text(
                                '书架界面与阅读正文可分别调节',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: surface.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isCustomized)
                          TextButton(
                            onPressed: () {
                              settingsRepo.updateUiFontScale(1.0);
                              settingsRepo.updateReader(
                                readerSettings.copyWith(fontSize: 19),
                              );
                            },
                            style: TextButton.styleFrom(
                              foregroundColor: surface.muted,
                            ),
                            child: const Text('恢复默认'),
                          ),
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _buildPreviewCard(
                      theme: theme,
                      surface: surface,
                      uiScale: uiScale,
                      readerSettings: readerSettings,
                      readerPalette: readerPalette,
                    ),
                    const SizedBox(height: 18),
                    _FontStepperControl(
                      title: '书架与界面字号',
                      valueLabel: '$uiPercent%',
                      value: uiScale,
                      min: AppSettings.minUiFontScale,
                      max: AppSettings.maxUiFontScale,
                      step: 0.02,
                      divisions: 15,
                      decreaseTooltip: '缩小界面字号',
                      increaseTooltip: '放大界面字号',
                      theme: theme,
                      surface: surface,
                      onChanged: settingsRepo.updateUiFontScale,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (var i = 0; i < _uiPresets.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: _PresetChip(
                              label: _uiPresets[i].label,
                              subtitle:
                                  '${(_uiPresets[i].scale * 100).round()}%',
                              selected:
                                  (uiScale - _uiPresets[i].scale).abs() < 0.015,
                              theme: theme,
                              surface: surface,
                              onTap: () => settingsRepo
                                  .updateUiFontScale(_uiPresets[i].scale),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 18),
                    Divider(height: 1, color: surface.hairline),
                    const SizedBox(height: 16),
                    _FontStepperControl(
                      title: '阅读默认字号',
                      valueLabel:
                          '${readerSettings.fontSize.toStringAsFixed(0)} pt',
                      value: readerSettings.fontSize,
                      min: ReaderSettings.minFontSize,
                      max: ReaderSettings.maxFontSize,
                      step: 1,
                      divisions: (ReaderSettings.maxFontSize -
                              ReaderSettings.minFontSize)
                          .round(),
                      decreaseTooltip: '减小阅读字号',
                      increaseTooltip: '增大阅读字号',
                      theme: theme,
                      surface: surface,
                      onChanged: (next) => settingsRepo.updateReader(
                        readerSettings.copyWith(fontSize: next.roundToDouble()),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (var i = 0; i < _readerPresets.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: _PresetChip(
                              label: _readerPresets[i].label,
                              selected:
                                  (readerSettings.fontSize -
                                              _readerPresets[i].size)
                                          .abs() <
                                      0.5,
                              theme: theme,
                              surface: surface,
                              onTap: () => settingsRepo.updateReader(
                                readerSettings.copyWith(
                                  fontSize: _readerPresets[i].size,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPreviewCard({
    required ThemeData theme,
    required AppSurface surface,
    required double uiScale,
    required ReaderSettings readerSettings,
    required ReaderPalette readerPalette,
  }) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface.tint.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: surface.hairline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(uiScale)),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: surface.sealSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        child: Text(
                          '界面',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: surface.seal,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '云海奇谭 · 第1/3章 · 14.3%',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: surface.hairline),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [readerPalette.top, readerPalette.bottom],
                ),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: MediaQuery.withNoTextScaling(
                  child: Text(
                    '　　风起青萍之末，云卷沧海之间。晨光透过木窗洒在案头书卷之上。',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ReaderTypography.body(readerSettings, readerPalette),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FontStepperControl extends StatelessWidget {
  const _FontStepperControl({
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.step,
    required this.divisions,
    required this.decreaseTooltip,
    required this.increaseTooltip,
    required this.theme,
    required this.surface,
    required this.onChanged,
  });

  final String title;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final double step;
  final int divisions;
  final String decreaseTooltip;
  final String increaseTooltip;
  final ThemeData theme;
  final AppSurface surface;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final canDecrease = value > min + 0.001;
    final canIncrease = value < max - 0.001;

    return Column(
      children: [
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                valueLabel,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            _ScaleStepButton(
              tooltip: decreaseTooltip,
              label: 'A-',
              enabled: canDecrease,
              theme: theme,
              surface: surface,
              onTap: () => onChanged((value - step).clamp(min, max).toDouble()),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: theme.colorScheme.primary,
                  inactiveTrackColor:
                      theme.colorScheme.primary.withValues(alpha: 0.16),
                  thumbColor: theme.colorScheme.primary,
                  overlayColor:
                      theme.colorScheme.primary.withValues(alpha: 0.12),
                  trackHeight: 2.5,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 15),
                ),
                child: Slider(
                  value: value.clamp(min, max).toDouble(),
                  min: min,
                  max: max,
                  divisions: divisions,
                  onChanged: onChanged,
                ),
              ),
            ),
            _ScaleStepButton(
              tooltip: increaseTooltip,
              label: 'A+',
              enabled: canIncrease,
              theme: theme,
              surface: surface,
              onTap: () => onChanged((value + step).clamp(min, max).toDouble()),
            ),
          ],
        ),
      ],
    );
  }
}

class _ScaleStepButton extends StatelessWidget {
  const _ScaleStepButton({
    required this.tooltip,
    required this.label,
    required this.enabled,
    required this.theme,
    required this.surface,
    required this.onTap,
  });

  final String tooltip;
  final String label;
  final bool enabled;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: enabled
            ? surface.tint.withValues(alpha: 0.55)
            : surface.tint.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            width: 36,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: surface.hairline),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: enabled
                    ? theme.colorScheme.onSurface
                    : surface.muted.withValues(alpha: 0.45),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.label,
    this.subtitle,
    required this.selected,
    required this.theme,
    required this.surface,
    required this.onTap,
  });

  final String label;
  final String? subtitle;
  final bool selected;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? theme.colorScheme.primary.withValues(alpha: 0.12)
          : surface.tint.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: 6,
            vertical: subtitle == null ? 9 : 7,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected
                  ? theme.colorScheme.primary.withValues(alpha: 0.55)
                  : surface.hairline,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 1),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: selected
                        ? theme.colorScheme.primary
                        : surface.muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
