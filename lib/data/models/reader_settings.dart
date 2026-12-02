/// Reader appearance settings. These are shared by every book and persisted in
/// `<dataDir>/settings.json`.
class ReaderSettings {
  static const double minFontSize = 12.0;
  static const double maxFontSize = 36.0;

  const ReaderSettings({
    this.fontSize = 19,
    this.lineHeight = 1.8,
    this.font = ReaderFontId.wenkai,
    this.theme = ReaderThemeId.paper,
    this.pageTurn = PageTurnMode.cover,
    this.margin = ReaderMarginLevel.standard,
    this.pageLayout = ReaderPageLayout.auto,
    this.paragraphReflow = ParagraphReflowMode.smart,
  });

  final double fontSize;
  final double lineHeight;
  final ReaderFontId font;
  final ReaderThemeId theme;
  final PageTurnMode pageTurn;
  final ReaderMarginLevel margin;
  final ReaderPageLayout pageLayout;
  final ParagraphReflowMode paragraphReflow;

  ReaderSettings copyWith({
    double? fontSize,
    double? lineHeight,
    ReaderFontId? font,
    ReaderThemeId? theme,
    PageTurnMode? pageTurn,
    ReaderMarginLevel? margin,
    ReaderPageLayout? pageLayout,
    ParagraphReflowMode? paragraphReflow,
  }) =>
      ReaderSettings(
        fontSize: (fontSize ?? this.fontSize).clamp(minFontSize, maxFontSize),
        lineHeight: (lineHeight ?? this.lineHeight).clamp(1.3, 2.4),
        font: font ?? this.font,
        theme: theme ?? this.theme,
        pageTurn: pageTurn ?? this.pageTurn,
        margin: margin ?? this.margin,
        pageLayout: pageLayout ?? this.pageLayout,
        paragraphReflow: paragraphReflow ?? this.paragraphReflow,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'font': font.name,
        'theme': theme.name,
        'pageTurn': pageTurn.name,
        'margin': margin.name,
        'pageLayout': pageLayout.name,
        'paragraphReflow': paragraphReflow.name,
      };

  factory ReaderSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const ReaderSettings();
    final rawFontSize = (json['fontSize'] as num?)?.toDouble() ?? 19;
    final rawLineHeight = (json['lineHeight'] as num?)?.toDouble() ?? 1.8;
    return ReaderSettings(
      fontSize: rawFontSize.clamp(minFontSize, maxFontSize).toDouble(),
      lineHeight: rawLineHeight.clamp(1.3, 2.4).toDouble(),
      font: ReaderFontId.values.firstWhere(
        (value) => value.name == json['font'],
        orElse: () => ReaderFontId.wenkai,
      ),
      theme: ReaderThemeId.values.firstWhere(
        (value) => value.name == json['theme'],
        orElse: () => ReaderThemeId.paper,
      ),
      pageTurn: PageTurnMode.values.firstWhere(
        (value) => value.name == json['pageTurn'],
        orElse: () => PageTurnMode.cover,
      ),
      margin: ReaderMarginLevel.values.firstWhere(
        (value) => value.name == json['margin'],
        orElse: () => ReaderMarginLevel.standard,
      ),
      pageLayout: ReaderPageLayout.values.firstWhere(
        (value) => value.name == json['pageLayout'],
        orElse: () => ReaderPageLayout.auto,
      ),
      paragraphReflow: ParagraphReflowMode.values.firstWhere(
        (value) => value.name == json['paragraphReflow'],
        orElse: () => ParagraphReflowMode.smart,
      ),
    );
  }
}

enum ReaderFontId {
  wenkai('文楷', '温润手写', 'Modu WenKai', [
    'Modu Song',
    'serif',
  ]),
  song('宋体', '典雅出版', 'Modu Song', [
    'Modu WenKai',
    'serif',
  ]),
  hei('黑体', '现代清晰', 'Modu Hei', [
    'Modu WenKai',
    'sans-serif',
  ]);

  const ReaderFontId(this.label, this.subtitle, this.family, this.fallback);

  final String label;
  final String subtitle;
  final String family;
  final List<String> fallback;
}

enum ReaderThemeId {
  paper('纸黄'),
  white('纯白'),
  green('护眼'),
  night('夜间'),
  ink('墨黑');

  const ReaderThemeId(this.label);
  final String label;
}

enum PageTurnMode {
  cover('叠翻', '纸页揭开'),
  slide('平移', '轻柔横滑'),
  fade('淡入', '静谧过渡'),
  none('无动画', '即刻翻页');

  const PageTurnMode(this.label, this.description);
  final String label;
  final String description;
}

enum ReaderMarginLevel {
  compact('宽幅'),
  standard('适中'),
  relaxed('舒展');

  const ReaderMarginLevel(this.label);
  final String label;
}

enum ReaderPageLayout {
  auto('自动', '窄单·宽双'),
  single('单页', '居中纸页'),
  doublePage('双页', '对开书卷');

  const ReaderPageLayout(this.label, this.description);
  final String label;
  final String description;
}

enum ParagraphReflowMode {
  smart('智能重排', '断行合并·净杂'),
  compact('紧凑重排', '合并短叙事段'),
  original('原始分段', '保持原有断段');

  const ParagraphReflowMode(this.label, this.description);
  final String label;
  final String description;
}
