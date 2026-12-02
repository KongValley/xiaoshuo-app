import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/brand_logo.dart';
import '../../core/formatters.dart';
import '../../core/responsive.dart';
import '../../core/theme.dart';

/// Metadata for a single book candidate discovered when scanning a folder.
class ImportManifestEntry {
  ImportManifestEntry({
    required this.name,
    required this.size,
    this.path,
    this.token,
    this.relativeDir = '',
    this.isDuplicate = false,
    this.isIntraFolderDuplicate = false,
  })  : lowerName = name.toLowerCase(),
        lowerDir = relativeDir.toLowerCase(),
        formatTag = Fmt.formatTagForPath(name);

  final String name;
  final String lowerName;
  final String formatTag;
  final int size;
  final String relativeDir;
  final String lowerDir;
  final String? path;
  final int? token;
  final bool isDuplicate;
  final bool isIntraFolderDuplicate;

  /// Builds a deduplicated manifest list, marking both items already present in
  /// [knownBookKeys] and duplicate copies appearing within the same folder scan.
  static List<ImportManifestEntry> buildList({
    required Iterable<
            ({
              String name,
              int size,
              String relativeDir,
              String? path,
              int? token,
            })>
        items,
    required Set<String>? knownBookKeys,
    required String Function(String name, int size) keyFor,
    bool dedupZeroSize = false,
  }) {
    final inLibrary = knownBookKeys ?? const <String>{};
    final seenInBatch = <String>{};
    final out = <ImportManifestEntry>[];
    for (final item in items) {
      var inLib = false;
      var inBatch = false;
      if (item.size > 0 || dedupZeroSize) {
        final key = keyFor(item.name, item.size);
        inLib = inLibrary.contains(key);
        inBatch = !inLib && !seenInBatch.add(key);
      }
      out.add(
        ImportManifestEntry(
          name: item.name,
          size: item.size,
          path: item.path,
          token: item.token,
          relativeDir: item.relativeDir,
          isDuplicate: inLib || inBatch,
          isIntraFolderDuplicate: inBatch,
        ),
      );
    }
    return out;
  }
}

enum _ManifestStatusFilter {
  all('全部'),
  pending('待导入'),
  duplicate('已在书架');

  const _ManifestStatusFilter(this.label);
  final String label;
}

/// Review and confirmation page shown after sniffing a folder so the user can
/// inspect discovered books, filter or uncheck items, and confirm before
/// copying/importing into the library.
class ImportManifestPage extends StatefulWidget {
  const ImportManifestPage({
    super.key,
    required this.sourceLabel,
    required this.entries,
    this.sourcePath,
  });

  final String sourceLabel;
  final String? sourcePath;
  final List<ImportManifestEntry> entries;

  @override
  State<ImportManifestPage> createState() => _ImportManifestPageState();
}

class _ImportManifestPageState extends State<ImportManifestPage> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  late final List<bool> _selected;
  late final int _newCount;
  late final int _duplicateCount;
  late final int _libraryDuplicateCount;
  late final int _intraDuplicateCount;
  late final Map<String, int> _formatCounts;
  late final List<String> _formats;

  int _selectedCount = 0;
  int _selectedBytes = 0;
  String _query = '';
  _ManifestStatusFilter _statusFilter = _ManifestStatusFilter.all;
  String? _formatFilter;
  late List<int> _visibleIndices;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    final entries = widget.entries;
    _selected = List<bool>.filled(entries.length, false);
    final formats = <String, int>{};
    var newCount = 0;
    var libDupCount = 0;
    var intraDupCount = 0;
    var selectedCount = 0;
    var selectedBytes = 0;

    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      formats.update(entry.formatTag, (c) => c + 1, ifAbsent: () => 1);
      if (entry.isDuplicate) {
        if (entry.isIntraFolderDuplicate) {
          intraDupCount++;
        } else {
          libDupCount++;
        }
      } else {
        newCount++;
        _selected[i] = true;
        selectedCount++;
        selectedBytes += entry.size;
      }
    }

    final sortedFormats = formats.keys.toList()
      ..sort((a, b) => formats[b]!.compareTo(formats[a]!));

    _newCount = newCount;
    _libraryDuplicateCount = libDupCount;
    _intraDuplicateCount = intraDupCount;
    _duplicateCount = libDupCount + intraDupCount;
    _formatCounts = formats;
    _formats = sortedFormats;
    _selectedCount = selectedCount;
    _selectedBytes = selectedBytes;
    _visibleIndices = List<int>.generate(entries.length, (i) => i);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _searchDebounce?.cancel();
    if (widget.entries.length <= 400 || value.trim().isEmpty) {
      setState(() {
        _query = value;
        _rebuildVisibleIndices();
      });
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 70), () {
      if (!mounted) return;
      setState(() {
        _query = value;
        _rebuildVisibleIndices();
      });
    });
  }

  void _rebuildVisibleIndices() {
    final q = _query.trim().toLowerCase();
    final hasQuery = q.isNotEmpty;
    final status = _statusFilter;
    final format = _formatFilter;
    final entries = widget.entries;

    if (!hasQuery &&
        status == _ManifestStatusFilter.all &&
        format == null) {
      _visibleIndices = List<int>.generate(entries.length, (i) => i);
      return;
    }

    final out = <int>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (status == _ManifestStatusFilter.pending && entry.isDuplicate) {
        continue;
      }
      if (status == _ManifestStatusFilter.duplicate && !entry.isDuplicate) {
        continue;
      }
      if (format != null && entry.formatTag != format) {
        continue;
      }
      if (hasQuery &&
          !entry.lowerName.contains(q) &&
          !entry.lowerDir.contains(q)) {
        continue;
      }
      out.add(i);
    }
    _visibleIndices = out;
  }

  void _toggleEntry(int index) {
    final entry = widget.entries[index];
    if (entry.isDuplicate) return;
    setState(() {
      final next = !_selected[index];
      _selected[index] = next;
      if (next) {
        _selectedCount++;
        _selectedBytes += entry.size;
      } else {
        _selectedCount--;
        _selectedBytes -= entry.size;
      }
    });
  }

  void _toggleSelectAllVisible() {
    var selectableInView = 0;
    var selectedInView = 0;
    for (final index in _visibleIndices) {
      if (widget.entries[index].isDuplicate) continue;
      selectableInView++;
      if (_selected[index]) selectedInView++;
    }
    if (selectableInView == 0) return;

    final target = selectedInView < selectableInView;
    setState(() {
      for (final index in _visibleIndices) {
        final entry = widget.entries[index];
        if (entry.isDuplicate || _selected[index] == target) continue;
        _selected[index] = target;
        if (target) {
          _selectedCount++;
          _selectedBytes += entry.size;
        } else {
          _selectedCount--;
          _selectedBytes -= entry.size;
        }
      }
    });
  }

  void _clearSelection() {
    if (_selectedCount == 0) return;
    setState(() {
      _selected.fillRange(0, _selected.length, false);
      _selectedCount = 0;
      _selectedBytes = 0;
    });
  }

  void _confirm() {
    final confirmed = <ImportManifestEntry>[];
    for (var i = 0; i < widget.entries.length; i++) {
      final entry = widget.entries[i];
      if (!entry.isDuplicate && _selected[i]) {
        confirmed.add(entry);
      }
    }
    Navigator.of(context).pop(confirmed);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    final adaptive = AppAdaptive.of(context);
    final entries = widget.entries;

    var selectableInView = 0;
    var selectedInView = 0;
    for (final index in _visibleIndices) {
      if (entries[index].isDuplicate) continue;
      selectableInView++;
      if (_selected[index]) selectedInView++;
    }
    final allVisibleSelected =
        selectableInView > 0 && selectedInView == selectableInView;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(theme, surface, adaptive),
            _buildSummaryCard(theme, surface, adaptive),
            _buildFilterControls(
              theme,
              surface,
              selectableInView: selectableInView,
              allVisibleSelected: allVisibleSelected,
            ),
            Divider(height: 1, color: surface.hairline),
            Expanded(
              child: _visibleIndices.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.filter_none_rounded,
                            size: 38,
                            color: surface.muted,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '当前筛选条件下没有可显示的书籍',
                            style: TextStyle(fontSize: 13, color: surface.muted),
                          ),
                        ],
                      ),
                    )
                  : Scrollbar(
                      controller: _scrollController,
                      interactive: true,
                      child: ListView.builder(
                        controller: _scrollController,
                        padding: EdgeInsets.symmetric(
                          horizontal: adaptive.isCompact ? 12 : 18,
                          vertical: 8,
                        ),
                        itemExtent: 66,
                        itemCount: _visibleIndices.length,
                        addAutomaticKeepAlives: false,
                        itemBuilder: (context, viewIndex) {
                          final entryIndex = _visibleIndices[viewIndex];
                          final entry = entries[entryIndex];
                          return _ManifestEntryTile(
                            entry: entry,
                            checked: !entry.isDuplicate && _selected[entryIndex],
                            theme: theme,
                            surface: surface,
                            onTap: entry.isDuplicate
                                ? null
                                : () => _toggleEntry(entryIndex),
                          );
                        },
                      ),
                    ),
            ),
            _buildBottomBar(theme, surface, adaptive),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    AppSurface surface,
    AppAdaptive adaptive,
  ) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        adaptive.isCompact ? 8 : 14,
        10,
        adaptive.isCompact ? 14 : 20,
        6,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: '返回',
            icon: Icon(
              Icons.arrow_back_rounded,
              color: theme.colorScheme.onSurface,
            ),
          ),
          const SizedBox(width: 4),
          const ShijuanLogo(size: 28, variant: ShijuanLogoVariant.emblem),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '导入清单确认',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.serif(
                    19,
                    color: theme.colorScheme.onSurface,
                    height: 1.2,
                  ),
                ),
                Text(
                  widget.sourcePath != null && widget.sourcePath!.isNotEmpty
                      ? '${widget.sourceLabel} · ${widget.sourcePath}'
                      : widget.sourceLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: surface.muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(
    ThemeData theme,
    AppSurface surface,
    AppAdaptive adaptive,
  ) {
    final total = widget.entries.length;
    final cs = theme.colorScheme;
    final String summaryLine;
    if (_duplicateCount == 0) {
      summaryLine = '共嗅探到 ${Fmt.number(total)} 本可导入书籍';
    } else if (_intraDuplicateCount == 0) {
      summaryLine =
          '共嗅探 ${Fmt.number(total)} 个文件 · ${Fmt.number(_newCount)} 本待导入 · ${Fmt.number(_libraryDuplicateCount)} 本已在书架';
    } else {
      final parts = <String>[
        '共嗅探 ${Fmt.number(total)} 个文件',
        '${Fmt.number(_newCount)} 本待导入',
        if (_libraryDuplicateCount > 0)
          '${Fmt.number(_libraryDuplicateCount)} 本已在书架',
        '${Fmt.number(_intraDuplicateCount)} 本目录内重复',
      ];
      summaryLine = parts.join(' · ');
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(
        adaptive.isCompact ? 14 : 20,
        4,
        adaptive.isCompact ? 14 : 20,
        8,
      ),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: surface.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: surface.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.fact_check_outlined,
                  size: 18,
                  color: cs.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    summaryLine,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            if (_formats.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _FilterPill(
                    label: '全部 (${Fmt.number(total)})',
                    selected: _formatFilter == null &&
                        _statusFilter == _ManifestStatusFilter.all,
                    theme: theme,
                    surface: surface,
                    onTap: () {
                      setState(() {
                        _formatFilter = null;
                        _statusFilter = _ManifestStatusFilter.all;
                        _rebuildVisibleIndices();
                      });
                    },
                  ),
                  if (_duplicateCount > 0) ...[
                    _FilterPill(
                      label: '仅看新增 (${Fmt.number(_newCount)})',
                      selected:
                          _statusFilter == _ManifestStatusFilter.pending,
                      theme: theme,
                      surface: surface,
                      onTap: () {
                        setState(() {
                          _statusFilter =
                              _statusFilter == _ManifestStatusFilter.pending
                                  ? _ManifestStatusFilter.all
                                  : _ManifestStatusFilter.pending;
                          _rebuildVisibleIndices();
                        });
                      },
                    ),
                    _FilterPill(
                      label: _intraDuplicateCount > 0
                          ? '重复跳过 (${Fmt.number(_duplicateCount)})'
                          : '已在书架 (${Fmt.number(_duplicateCount)})',
                      selected:
                          _statusFilter == _ManifestStatusFilter.duplicate,
                      theme: theme,
                      surface: surface,
                      onTap: () {
                        setState(() {
                          _statusFilter =
                              _statusFilter == _ManifestStatusFilter.duplicate
                                  ? _ManifestStatusFilter.all
                                  : _ManifestStatusFilter.duplicate;
                          _rebuildVisibleIndices();
                        });
                      },
                    ),
                  ],
                  if (_formats.length > 1)
                    for (final fmt in _formats)
                      _FilterPill(
                        label: '$fmt · ${Fmt.number(_formatCounts[fmt] ?? 0)}',
                        selected: _formatFilter == fmt,
                        theme: theme,
                        surface: surface,
                        onTap: () {
                          setState(() {
                            _formatFilter = _formatFilter == fmt ? null : fmt;
                            _rebuildVisibleIndices();
                          });
                        },
                      ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFilterControls(
    ThemeData theme,
    AppSurface surface, {
    required int selectableInView,
    required bool allVisibleSelected,
  }) {
    final adaptive = AppAdaptive.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        adaptive.isCompact ? 14 : 20,
        0,
        adaptive.isCompact ? 14 : 20,
        10,
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 36,
              child: TextField(
                controller: _searchController,
                onChanged: _onQueryChanged,
                style: TextStyle(
                  fontSize: 12.5,
                  color: theme.colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索文件名或子目录…',
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 16,
                    color: surface.muted,
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.close_rounded,
                            size: 15,
                            color: surface.muted,
                          ),
                          onPressed: () {
                            _searchDebounce?.cancel();
                            _searchController.clear();
                            setState(() {
                              _query = '';
                              _rebuildVisibleIndices();
                            });
                          },
                        )
                      : null,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                ),
              ),
            ),
          ),
          if (selectableInView > 0) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: _toggleSelectAllVisible,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              child: Text(
                allVisibleSelected
                    ? '取消当前'
                    : '全选当前 ($selectableInView)',
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
          if (_selectedCount > 0 && !adaptive.isCompact)
            TextButton(
              onPressed: _clearSelection,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              ),
              child: const Text('清空', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(
    ThemeData theme,
    AppSurface surface,
    AppAdaptive adaptive,
  ) {
    final cs = theme.colorScheme;
    final hasSelection = _selectedCount > 0;
    final sizeLabel =
        _selectedBytes > 0 ? ' · 约 ${Fmt.fileSize(_selectedBytes)}' : '';
    final statusText = _newCount == 0
        ? '所选目录中文件均已在书架中'
        : (hasSelection
            ? '已确认 ${Fmt.number(_selectedCount)} 本待导入$sizeLabel'
            : '请至少勾选一本书籍');

    return Container(
      padding: EdgeInsets.fromLTRB(
        adaptive.isCompact ? 14 : 20,
        12,
        adaptive.isCompact ? 14 : 20,
        14,
      ),
      decoration: BoxDecoration(
        color: surface.card,
        border: Border(top: BorderSide(color: surface.hairline)),
      ),
      child: Row(
        children: [
          Icon(
            hasSelection
                ? Icons.check_circle_rounded
                : Icons.info_outline_rounded,
            size: 18,
            color: hasSelection ? cs.primary : surface.muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              statusText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: hasSelection ? cs.onSurface : surface.muted,
                fontWeight: hasSelection ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: hasSelection ? _confirm : null,
            icon: const Icon(Icons.download_done_rounded, size: 18),
            label: Text(
              hasSelection ? '确认导入 (${Fmt.number(_selectedCount)})' : '确认导入',
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.theme,
    required this.surface,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = theme.colorScheme;
    return Material(
      color: selected ? cs.primary.withValues(alpha: 0.12) : surface.tint,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected
                  ? cs.primary.withValues(alpha: 0.45)
                  : surface.hairline,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? cs.primary : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _ManifestEntryTile extends StatelessWidget {
  const _ManifestEntryTile({
    required this.entry,
    required this.checked,
    required this.theme,
    required this.surface,
    required this.onTap,
  });

  final ImportManifestEntry entry;
  final bool checked;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = theme.colorScheme;
    final dirLabel = entry.relativeDir.isEmpty ? '根目录' : entry.relativeDir;
    final sizeLabel = entry.size > 0 ? ' · ${Fmt.fileSize(entry.size)}' : '';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: entry.isDuplicate
            ? surface.tint.withValues(alpha: 0.45)
            : (checked
                ? cs.primary.withValues(alpha: 0.07)
                : surface.card),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: checked
                    ? cs.primary.withValues(alpha: 0.35)
                    : surface.hairline,
              ),
            ),
            child: Row(
              children: [
                Checkbox(
                  value: checked,
                  onChanged: onTap == null ? null : (_) => onTap!(),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: entry.isDuplicate
                        ? surface.muted.withValues(alpha: 0.12)
                        : cs.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    entry.formatTag,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      color: entry.isDuplicate ? surface.muted : cs.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: entry.isDuplicate
                              ? surface.muted
                              : cs.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$dirLabel$sizeLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: surface.muted),
                      ),
                    ],
                  ),
                ),
                if (entry.isDuplicate) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: surface.muted.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      entry.isIntraFolderDuplicate ? '目录内重复' : '已在书架',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w500,
                        color: surface.muted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
