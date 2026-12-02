import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/brand_logo.dart';
import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../data/library_repository.dart';
import 'import_manifest_page.dart';

enum _FileSort {
  name('名称'),
  size('大小'),
  modified('时间');

  const _FileSort(this.label);
  final String label;
}

/// A self-contained local file browser used for importing local books.
///
/// Supports interactive breadcrumbs, direct path entry, background isolate
/// directory scanning, recursive folder import, filtering, sorting, and
/// multi-select across thousands of files without UI jank.
class FileBrowserPage extends StatefulWidget {
  const FileBrowserPage({
    super.key,
    this.initialDirectory,
    this.scanInIsolate = true,
    this.knownBookKeys,
    this.onImportDirectoryPicked,
  });

  final String? initialDirectory;
  final bool scanInIsolate;
  final Set<String>? knownBookKeys;
  final ValueChanged<String>? onImportDirectoryPicked;

  @override
  State<FileBrowserPage> createState() => _FileBrowserPageState();
}

class _FileBrowserPageState extends State<FileBrowserPage> {
  final TextEditingController _pathController = TextEditingController();
  final TextEditingController _filterController = TextEditingController();
  final ScrollController _listScrollController = ScrollController();
  final FocusNode _pathFocus = FocusNode();
  final Set<String> _selected = <String>{};
  final List<String> _history = <String>[];
  final List<_QuickLink> _quickLinks = [];
  final List<String> _drives = [];

  Directory? _current;
  List<_FolderEntry> _folders = const [];
  List<_FileEntry> _files = const [];
  List<_FolderEntry> _visibleFolders = const [];
  List<_FileEntry> _visibleFiles = const [];
  bool _loading = true;
  bool _scanningFolder = false;
  bool _editingPath = false;
  String _filter = '';
  _FileSort _sort = _FileSort.name;
  String? _error;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _buildLocations();
    final initial = _resolveInitialDirectory();
    _load(initial, pushHistory: false);
  }

  @override
  void dispose() {
    _pathController.dispose();
    _filterController.dispose();
    _listScrollController.dispose();
    _pathFocus.dispose();
    super.dispose();
  }

  void _buildLocations() {
    final home = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        '';
    final candidates = <_QuickLink>[
      if (Platform.isWindows)
        _QuickLink('桌面', p.join(home, 'Desktop'), Icons.desktop_windows_outlined),
      if (Platform.isWindows)
        _QuickLink('文档', p.join(home, 'Documents'), Icons.description_outlined),
      if (Platform.isWindows)
        _QuickLink('下载', p.join(home, 'Downloads'), Icons.download_outlined),
      if (Platform.isMacOS)
        _QuickLink('桌面', p.join(home, 'Desktop'), Icons.desktop_mac_outlined),
      if (Platform.isMacOS)
        _QuickLink('文稿', p.join(home, 'Documents'), Icons.description_outlined),
      if (Platform.isMacOS)
        _QuickLink('下载', p.join(home, 'Downloads'), Icons.download_outlined),
      if (Platform.isLinux)
        _QuickLink('桌面', p.join(home, 'Desktop'), Icons.desktop_windows_outlined),
      if (Platform.isLinux)
        _QuickLink('文档', p.join(home, 'Documents'), Icons.description_outlined),
      if (Platform.isLinux)
        _QuickLink('下载', p.join(home, 'Downloads'), Icons.download_outlined),
      if (home.isNotEmpty)
        _QuickLink('主目录', home, Icons.home_outlined),
      if (Platform.isAndroid) ...[
        const _QuickLink('内部存储', '/storage/emulated/0', Icons.smartphone_outlined),
        const _QuickLink(
          '下载',
          '/storage/emulated/0/Download',
          Icons.download_outlined,
        ),
      ],
    ];
    final seen = <String>{};
    for (final link in candidates) {
      if (link.path.isEmpty) continue;
      final normalized = p.normalize(link.path);
      if (!seen.add(normalized)) continue;
      if (Directory(normalized).existsSync()) {
        _quickLinks.add(_QuickLink(link.label, normalized, link.icon));
      }
    }

    if (Platform.isWindows) {
      for (var code = 0x43; code <= 0x5A; code++) {
        final root = '${String.fromCharCode(code)}:\\';
        if (Directory(root).existsSync()) _drives.add(root);
      }
    } else {
      final root = Directory(p.separator).path;
      if (Directory(root).existsSync()) _drives.add(root);
    }
  }

  Directory _resolveInitialDirectory() {
    final initial = widget.initialDirectory;
    if (initial != null && initial.trim().isNotEmpty) {
      final dir = Directory(initial.trim());
      if (dir.existsSync()) return dir;
    }
    for (final link in _quickLinks) {
      final dir = Directory(link.path);
      if (dir.existsSync()) return dir;
    }
    for (final drive in _drives) {
      final dir = Directory(drive);
      if (dir.existsSync()) return dir;
    }
    return Directory.current;
  }

  Future<void> _load(Directory dir, {bool pushHistory = true}) async {
    final token = ++_loadToken;
    if (pushHistory && _current != null && _current!.path != dir.path) {
      _history.add(_current!.path);
    }
    setState(() {
      _loading = true;
      _error = null;
      _editingPath = false;
    });

    try {
      final entities = await dir.list(followLinks: false).toList();
      if (!mounted || token != _loadToken) return;
      final sort = _sort;
      final dirPaths = <String>[];
      final filePaths = <String>[];
      for (final entity in entities) {
        if (entity is Directory) {
          dirPaths.add(entity.path);
        } else if (entity is File) {
          filePaths.add(entity.path);
        }
      }
      final _DirScanResult scan;
      if (widget.scanInIsolate && entities.length > 64) {
        scan = await _scanPathsIsolate(dirPaths, filePaths, sort);
      } else {
        scan = _scanPathsSync(dirPaths, filePaths, sort);
      }
      if (!mounted || token != _loadToken) return;

      setState(() {
        _current = dir;
        _folders = scan.folders;
        _files = scan.files;
        _visibleFolders = scan.folders;
        _visibleFiles = scan.files;
        _loading = false;
        _filter = '';
        _filterController.clear();
        _pathController.text = dir.path;
        _pathController.selection = TextSelection.collapsed(
          offset: _pathController.text.length,
        );
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _current = dir;
        _loading = false;
        _error = error is FileSystemException ? '没有权限访问这个文件夹' : '无法读取这个文件夹';
        _pathController.text = dir.path;
      });
    }
  }

  void _applyFilter(String rawQuery) {
    final query = rawQuery.trim().toLowerCase();
    setState(() {
      _filter = rawQuery;
      if (query.isEmpty) {
        _visibleFolders = _folders;
        _visibleFiles = _files;
      } else {
        _visibleFolders = [
          for (final folder in _folders)
            if (folder.lowerName.contains(query)) folder,
        ];
        _visibleFiles = [
          for (final entry in _files)
            if (entry.lowerName.contains(query)) entry,
        ];
      }
    });
  }

  Future<void> _importCurrentFolder() async {
    final current = _current;
    if (current == null || _scanningFolder || _loading) return;
    setState(() => _scanningFolder = true);
    try {
      final dirPath = current.path;
      final sniffed = widget.scanInIsolate
          ? await _collectFolderManifestIsolate(dirPath)
          : _collectFolderManifestSync(dirPath);
      if (!mounted) return;
      setState(() => _scanningFolder = false);
      if (sniffed.isEmpty) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('当前目录及子目录中没有嗅探到受支持的书籍文件')),
          );
        return;
      }

      final manifestEntries = ImportManifestEntry.buildList(
        items: [
          for (final item in sniffed)
            (
              name: item.name,
              size: item.size,
              relativeDir: item.relativeDir,
              path: item.path,
              token: null,
            ),
        ],
        knownBookKeys: widget.knownBookKeys,
        keyFor: LibraryRepository.dedupKeyFor,
        dedupZeroSize: true,
      );

      final folderLabel = p.basename(dirPath);
      final confirmed = await Navigator.of(context).push<List<ImportManifestEntry>>(
        MaterialPageRoute<List<ImportManifestEntry>>(
          builder: (_) => ImportManifestPage(
            sourceLabel: folderLabel.isEmpty ? dirPath : folderLabel,
            sourcePath: dirPath,
            entries: manifestEntries,
          ),
        ),
      );
      if (!mounted || confirmed == null || confirmed.isEmpty) return;
      widget.onImportDirectoryPicked?.call(dirPath);
      _finish([
        for (final entry in confirmed)
          if (entry.path != null) entry.path!,
      ]);
    } catch (_) {
      if (!mounted) return;
      setState(() => _scanningFolder = false);
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('扫描目录失败，请检查访问权限')));
    }
  }

  List<_Breadcrumb> _breadcrumbs() {
    final current = _current;
    if (current == null) return const [];
    final normalized = p.normalize(current.path);
    final parts = <_Breadcrumb>[];
    var cursor = Directory(normalized);
    while (true) {
      final base = p.basename(cursor.path);
      final label = base.isEmpty ? cursor.path : base;
      parts.add(_Breadcrumb(label, cursor.path));
      final parent = cursor.parent;
      if (parent.path == cursor.path) break;
      cursor = parent;
    }
    return parts.reversed.toList();
  }

  void _goBack() {
    if (_history.isEmpty) return;
    final path = _history.removeLast();
    _load(Directory(path), pushHistory: false);
  }

  void _goUp() {
    final current = _current;
    if (current == null) return;
    final parent = current.parent;
    if (parent.path == current.path) return;
    _load(parent);
  }

  Future<void> _goPath(String rawValue) async {
    var value = rawValue.trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1).trim();
    }
    if (value.isEmpty) return;

    final file = File(value);
    if (await file.exists()) {
      if (!mounted) return;
      await _load(file.parent);
      if (!mounted) return;
      setState(() => _selected.add(file.path));
      return;
    }
    final dir = Directory(value);
    if (await dir.exists()) {
      if (!mounted) return;
      await _load(dir);
      return;
    }
    if (!mounted) return;
    setState(() => _error = '路径不存在：$value');
  }

  void _togglePathEdit() {
    setState(() {
      _editingPath = !_editingPath;
      if (_editingPath && _current != null) {
        _pathController.text = _current!.path;
        _pathController.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _pathController.text.length,
        );
      }
    });
    if (_editingPath) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _pathFocus.requestFocus();
      });
    }
  }

  void _toggleSelection(String filePath) {
    setState(() {
      if (!_selected.add(filePath)) _selected.remove(filePath);
    });
  }

  void _toggleSelectAllVisible(List<_FileEntry> visibleFiles) {
    if (visibleFiles.isEmpty) return;
    final allSelected = visibleFiles.length <= _selected.length &&
        visibleFiles.every((entry) => _selected.contains(entry.path));
    setState(() {
      if (allSelected) {
        for (final entry in visibleFiles) {
          _selected.remove(entry.path);
        }
      } else {
        for (final entry in visibleFiles) {
          _selected.add(entry.path);
        }
      }
    });
  }

  void _finish(List<String> paths) {
    if (paths.isEmpty) return;
    final current = _current;
    if (current != null) {
      widget.onImportDirectoryPicked?.call(current.path);
    }
    Navigator.of(context).pop(paths);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_editingPath) {
            setState(() => _editingPath = false);
          } else if (_selected.isNotEmpty) {
            setState(_selected.clear);
          } else {
            Navigator.of(context).maybePop();
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyL, control: true):
            _togglePathEdit,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          body: SafeArea(
            child: Column(
              children: [
                _buildHeader(theme, surface),
                _buildPathBar(theme, surface),
                Divider(height: 1, color: surface.hairline),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 720;
                      final body = _buildFileArea(theme, surface);
                      if (!wide) {
                        return Column(
                          children: [
                            _buildQuickChips(theme, surface),
                            Expanded(child: body),
                          ],
                        );
                      }
                      final sidebarWidth =
                          constraints.maxWidth >= 960 ? 224.0 : 196.0;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: sidebarWidth,
                            child: _buildSidebar(theme, surface),
                          ),
                          VerticalDivider(width: 1, color: surface.hairline),
                          Expanded(child: body),
                        ],
                      );
                    },
                  ),
                ),
                _buildBottomBar(theme, surface),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, AppSurface surface) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 18, 10),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: '返回书架',
            icon: Icon(Icons.close_rounded, color: theme.colorScheme.onSurface),
          ),
          const SizedBox(width: 4),
          const ShijuanLogo(size: 28, variant: ShijuanLogoVariant.emblem),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '导入本地书籍',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.serif(
                    19,
                    color: theme.colorScheme.onSurface,
                    letterSpacing: 0.4,
                    height: 1.2,
                  ),
                ),
                Text(
                  '点击勾选支持多选 · 双击单个文件直接导入',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: surface.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: surface.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: surface.hairline),
            ),
            child: Text(
              'TXT · EPUB · MOBI · PDF · Word',
              style: TextStyle(fontSize: 10.5, color: surface.muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPathBar(ThemeData theme, AppSurface surface) {
    final crumbs = _breadcrumbs();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          IconButton(
            onPressed: _history.isEmpty ? null : _goBack,
            tooltip: '后退',
            icon: const Icon(Icons.arrow_back_rounded, size: 20),
          ),
          IconButton(
            onPressed: _goUp,
            tooltip: '上一级',
            icon: const Icon(Icons.drive_folder_upload_outlined, size: 20),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _editingPath
                ? TextField(
                    controller: _pathController,
                    focusNode: _pathFocus,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.colorScheme.onSurface,
                    ),
                    onSubmitted: _goPath,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '输入文件夹路径后回车',
                      prefixIcon: Icon(
                        Icons.folder_open_rounded,
                        size: 18,
                        color: surface.muted,
                      ),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '跳转',
                            icon: Icon(
                              Icons.subdirectory_arrow_left_rounded,
                              size: 18,
                              color: theme.colorScheme.primary,
                            ),
                            onPressed: () => _goPath(_pathController.text),
                          ),
                          IconButton(
                            tooltip: '返回面包屑',
                            icon: Icon(
                              Icons.close_rounded,
                              size: 17,
                              color: surface.muted,
                            ),
                            onPressed: _togglePathEdit,
                          ),
                        ],
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                    ),
                  )
                : Container(
                    height: 40,
                    padding: const EdgeInsets.only(left: 10, right: 4),
                    decoration: BoxDecoration(
                      color: surface.card,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: surface.hairline),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.folder_open_rounded,
                          size: 17,
                          color: surface.muted,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: crumbs.length,
                            separatorBuilder: (context, _) => Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: Icon(
                                Icons.chevron_right_rounded,
                                size: 16,
                                color: surface.muted.withValues(alpha: 0.6),
                              ),
                            ),
                            itemBuilder: (context, index) {
                              final crumb = crumbs[index];
                              final isLast = index == crumbs.length - 1;
                              return Center(
                                child: InkWell(
                                  onTap: isLast
                                      ? null
                                      : () => _load(Directory(crumb.path)),
                                  borderRadius: BorderRadius.circular(6),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      crumb.label,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: isLast
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: isLast
                                            ? theme.colorScheme.primary
                                            : theme.colorScheme.onSurface
                                                .withValues(alpha: 0.8),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        IconButton(
                          tooltip: '手动输入路径 (Ctrl+L)',
                          visualDensity: VisualDensity.compact,
                          onPressed: _togglePathEdit,
                          icon: Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: surface.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: _scanningFolder || _current == null
                ? null
                : _importCurrentFolder,
            tooltip: '嗅探导入当前文件夹（含子目录）',
            icon: _scanningFolder
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.colorScheme.primary,
                    ),
                  )
                : const Icon(Icons.create_new_folder_outlined, size: 20),
          ),
          IconButton(
            onPressed: () {
              final current = _current;
              if (current != null) _load(current, pushHistory: false);
            },
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(ThemeData theme, AppSurface surface) {
    return Container(
      color: surface.tint.withValues(alpha: 0.35),
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text(
              '快捷访问',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 1,
                color: surface.muted,
              ),
            ),
          ),
          for (final link in _quickLinks)
            _QuickTile(
              link: link,
              currentPath: _current?.path,
              onTap: () => _load(Directory(link.path)),
            ),
          if (_drives.isNotEmpty) ...[
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                '磁盘',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1,
                  color: surface.muted,
                ),
              ),
            ),
            for (final drive in _drives)
              _QuickTile(
                link: _QuickLink(drive, drive, Icons.storage_rounded),
                currentPath: _current?.path,
                onTap: () => _load(Directory(drive)),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickChips(ThemeData theme, AppSurface surface) {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        children: [
          for (final link in _quickLinks)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: Icon(link.icon, size: 15, color: surface.muted),
                label: Text(link.label),
                labelStyle: TextStyle(
                  fontSize: 11.5,
                  color: _current?.path == link.path
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                ),
                backgroundColor: _current?.path == link.path
                    ? surface.tint
                    : surface.card,
                side: BorderSide(color: surface.hairline),
                onPressed: () => _load(Directory(link.path)),
              ),
            ),
          if (_drives.isNotEmpty)
            for (final drive in _drives)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  avatar: Icon(
                    Icons.storage_rounded,
                    size: 15,
                    color: surface.muted,
                  ),
                  label: Text(drive),
                  labelStyle: TextStyle(
                    fontSize: 11.5,
                    color: theme.colorScheme.onSurface,
                  ),
                  backgroundColor: surface.card,
                  side: BorderSide(color: surface.hairline),
                  onPressed: () => _load(Directory(drive)),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildFileArea(ThemeData theme, AppSurface surface) {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: theme.colorScheme.primary,
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.folder_off_outlined, size: 40, color: surface.muted),
              const SizedBox(height: 14),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: surface.muted),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: () {
                  final current = _current;
                  if (current != null) _load(current, pushHistory: false);
                },
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_folders.isEmpty && _files.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_open_rounded, size: 44, color: surface.muted),
            const SizedBox(height: 14),
            Text(
              '这个文件夹里没有受支持的书籍文件',
              style: TextStyle(fontSize: 14, color: theme.colorScheme.onSurface),
            ),
            const SizedBox(height: 6),
            Text(
              '支持 TXT、EPUB、MOBI、AZW3、PDF、Word (.docx / .doc)',
              style: TextStyle(fontSize: 11.5, color: surface.muted),
            ),
          ],
        ),
      );
    }

    final visibleFolders = _visibleFolders;
    final visibleFiles = _visibleFiles;
    final allFilesSelected = visibleFiles.isNotEmpty &&
        visibleFiles.length <= _selected.length &&
        visibleFiles.every((entry) => _selected.contains(entry.path));

    final total = visibleFolders.length + visibleFiles.length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: TextField(
                    controller: _filterController,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.colorScheme.onSurface,
                    ),
                    onChanged: _applyFilter,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '筛选当前目录…',
                      prefixIcon: Icon(
                        Icons.filter_list_rounded,
                        size: 16,
                        color: surface.muted,
                      ),
                      suffixIcon: _filter.isNotEmpty
                          ? IconButton(
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: surface.muted,
                              ),
                              onPressed: () {
                                _filterController.clear();
                                _applyFilter('');
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                  ),
                ),
              ),
              if (visibleFiles.isNotEmpty) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _toggleSelectAllVisible(visibleFiles),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  child: Text(
                    allFilesSelected ? '取消全选' : '全选本页 (${visibleFiles.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                PopupMenuButton<_FileSort>(
                  tooltip: '排序：${_sort.label}',
                  initialValue: _sort,
                  color: theme.colorScheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  onSelected: (value) {
                    final copy = List<_FileEntry>.from(_files);
                    _sortFileEntries(copy, value);
                    setState(() {
                      _sort = value;
                      _files = copy;
                      final q = _filter.trim().toLowerCase();
                      _visibleFiles = q.isEmpty
                          ? copy
                          : [
                              for (final e in copy)
                                if (e.lowerName.contains(q)) e,
                            ];
                    });
                  },
                  itemBuilder: (context) => [
                    for (final s in _FileSort.values)
                      PopupMenuItem(
                        value: s,
                        child: Row(
                          children: [
                            Text(s.label, style: const TextStyle(fontSize: 13)),
                            const Spacer(),
                            if (s == _sort)
                              Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: theme.colorScheme.primary,
                              ),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: surface.card,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: surface.hairline),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sort_rounded, size: 15, color: surface.muted),
                        const SizedBox(width: 4),
                        Text(
                          _sort.label,
                          style: TextStyle(fontSize: 11.5, color: surface.muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: total == 0
              ? Center(
                  child: Text(
                    '没有匹配「$_filter」的项目',
                    style: TextStyle(fontSize: 13, color: surface.muted),
                  ),
                )
              : Scrollbar(
                  controller: _listScrollController,
                  interactive: true,
                  child: ListView.builder(
                    controller: _listScrollController,
                    padding: const EdgeInsets.fromLTRB(12, 4, 16, 20),
                    itemExtent: 58,
                    itemCount: total,
                    itemBuilder: (context, index) {
                      if (index < visibleFolders.length) {
                        final folder = visibleFolders[index];
                        return _FolderTile(
                          folder: folder,
                          theme: theme,
                          surface: surface,
                          onTap: () => _load(Directory(folder.path)),
                        );
                      }
                      final entry =
                          visibleFiles[index - visibleFolders.length];
                      final selected = _selected.contains(entry.path);
                      return _FileTile(
                        entry: entry,
                        selected: selected,
                        theme: theme,
                        surface: surface,
                        onTap: () => _toggleSelection(entry.path),
                        onDoubleTap: () => _finish([entry.path]),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildBottomBar(ThemeData theme, AppSurface surface) {
    final count = _selected.length;
    final preview = _selected.take(3).map(p.basename).join('、');
    final summaryText = count == 0
        ? '请选择一个或多个电子书或文档'
        : (count <= 3
            ? '已选择 $count 个：$preview'
            : '已选择 $count 个：$preview 等');
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      decoration: BoxDecoration(
        color: surface.card,
        border: Border(top: BorderSide(color: surface.hairline)),
      ),
      child: Row(
        children: [
          Icon(
            count > 0 ? Icons.check_circle_rounded : Icons.info_outline_rounded,
            size: 18,
            color: count > 0 ? theme.colorScheme.primary : surface.muted,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: count <= 10 ? preview : '已选择 $count 个文件',
              waitDuration: const Duration(milliseconds: 500),
              child: Text(
                summaryText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: count > 0 ? theme.colorScheme.onSurface : surface.muted,
                ),
              ),
            ),
          ),
          if (count > 0)
            TextButton(
              onPressed: () => setState(_selected.clear),
              child: const Text('清空'),
            )
          else if (_current != null)
            OutlinedButton.icon(
              onPressed: _scanningFolder || _loading
                  ? null
                  : _importCurrentFolder,
              icon: _scanningFolder
                  ? SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: theme.colorScheme.primary,
                      ),
                    )
                  : const Icon(Icons.folder_copy_outlined, size: 16),
              label: Text(_scanningFolder ? '嗅探中…' : '导入文件夹'),
            ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: count > 0 ? () => _finish(_selected.toList()) : null,
            icon: const Icon(Icons.download_done_rounded, size: 18),
            label: Text(count > 0 ? '导入 $count 个' : '导入'),
          ),
        ],
      ),
    );
  }
}

class _Breadcrumb {
  const _Breadcrumb(this.label, this.path);

  final String label;
  final String path;
}

class _QuickLink {
  const _QuickLink(this.label, this.path, this.icon);

  final String label;
  final String path;
  final IconData icon;
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({
    required this.link,
    required this.currentPath,
    required this.onTap,
  });

  final _QuickLink link;
  final String? currentPath;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.extension<AppSurface>()!;
    final active = currentPath == link.path;
    return Semantics(
      button: true,
      selected: active,
      label: '打开 ${link.label}',
      onTap: onTap,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        child: Material(
          color: active
              ? theme.colorScheme.primary.withValues(alpha: 0.09)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  Icon(
                    link.icon,
                    size: 17,
                    color: active ? theme.colorScheme.primary : surface.muted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      link.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                        color: active
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FolderEntry {
  const _FolderEntry({
    required this.path,
    required this.name,
    required this.lowerName,
  });

  final String path;
  final String name;
  final String lowerName;
}

class _FileEntry {
  const _FileEntry({
    required this.path,
    required this.name,
    required this.lowerName,
    required this.size,
    required this.modified,
  });

  final String path;
  final String name;
  final String lowerName;
  final int size;
  final DateTime? modified;
}

class _DirScanResult {
  const _DirScanResult({required this.folders, required this.files});

  final List<_FolderEntry> folders;
  final List<_FileEntry> files;
}

const Set<String> _browserHiddenNames = {
  r'$RECYCLE.BIN',
  'System Volume Information',
  'Recovery',
  'Config.Msi',
  'Documents and Settings',
};

void _sortFileEntries(List<_FileEntry> list, _FileSort sort) {
  switch (sort) {
    case _FileSort.name:
      list.sort((a, b) => a.lowerName.compareTo(b.lowerName));
      break;
    case _FileSort.size:
      list.sort((a, b) => b.size.compareTo(a.size));
      break;
    case _FileSort.modified:
      list.sort((a, b) {
        final ta = a.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
        final tb = b.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
        return tb.compareTo(ta);
      });
      break;
  }
}

bool _isVisibleEntryName(String name) =>
    name.isNotEmpty &&
    !name.startsWith('.') &&
    !_browserHiddenNames.contains(name);

Future<_DirScanResult> _scanPathsIsolate(
  List<String> dirPaths,
  List<String> filePaths,
  _FileSort sort,
) =>
    Isolate.run(() => _scanPathsSync(dirPaths, filePaths, sort));

_DirScanResult _scanPathsSync(
  List<String> dirPaths,
  List<String> filePaths,
  _FileSort sort,
) {
  final folders = <_FolderEntry>[];
  final files = <_FileEntry>[];

  for (final path in dirPaths) {
    final name = p.basename(path);
    if (!_isVisibleEntryName(name)) continue;
    folders.add(
      _FolderEntry(
        path: path,
        name: name,
        lowerName: name.toLowerCase(),
      ),
    );
  }

  for (final path in filePaths) {
    final name = p.basename(path);
    if (!_isVisibleEntryName(name) || !Fmt.isSupportedBookFile(name)) {
      continue;
    }
    var size = 0;
    DateTime? modified;
    try {
      final stat = File(path).statSync();
      size = stat.size;
      modified = stat.modified;
    } catch (_) {
      // Keep the file even if its stat fails.
    }
    files.add(
      _FileEntry(
        path: path,
        name: name,
        lowerName: name.toLowerCase(),
        size: size,
        modified: modified,
      ),
    );
  }

  folders.sort((a, b) => a.lowerName.compareTo(b.lowerName));
  _sortFileEntries(files, sort);
  return _DirScanResult(folders: folders, files: files);
}

class _SniffedFileInfo {
  const _SniffedFileInfo({
    required this.path,
    required this.name,
    required this.relativeDir,
    required this.size,
  });

  final String path;
  final String name;
  final String relativeDir;
  final int size;
}

Future<List<_SniffedFileInfo>> _collectFolderManifestIsolate(String rootPath) =>
    Isolate.run(() => _collectFolderManifestSync(rootPath));

List<_SniffedFileInfo> _collectFolderManifestSync(String rootPath) {
  final out = <_SniffedFileInfo>[];
  final queue = Queue<({String dirPath, String relativeDir})>()
    ..add((dirPath: rootPath, relativeDir: ''));
  final visited = HashSet<String>()..add(p.normalize(rootPath));

  while (queue.isNotEmpty) {
    final current = queue.removeFirst();
    List<FileSystemEntity> entities;
    try {
      entities = Directory(current.dirPath).listSync(followLinks: false);
    } catch (_) {
      continue;
    }

    final subDirs = <({String dirPath, String relativeDir})>[];
    final files = <_SniffedFileInfo>[];
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (!_isVisibleEntryName(name)) continue;
      if (entity is Directory) {
        final normalized = p.normalize(entity.path);
        if (visited.add(normalized)) {
          final nextRel = current.relativeDir.isEmpty
              ? name
              : '${current.relativeDir}/$name';
          subDirs.add((dirPath: entity.path, relativeDir: nextRel));
        }
      } else if (entity is File && Fmt.isSupportedBookFile(name)) {
        var size = 0;
        try {
          size = entity.statSync().size;
        } catch (_) {
          // Keep entry even if stat fails.
        }
        files.add(
          _SniffedFileInfo(
            path: entity.path,
            name: name,
            relativeDir: current.relativeDir,
            size: size,
          ),
        );
      }
    }
    subDirs.sort(
      (a, b) => a.dirPath.toLowerCase().compareTo(b.dirPath.toLowerCase()),
    );
    files.sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
    out.addAll(files);
    queue.addAll(subDirs);
  }
  return out;
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
    required this.folder,
    required this.theme,
    required this.surface,
    required this.onTap,
  });

  final _FolderEntry folder;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = folder.name;
    return Semantics(
      button: true,
      label: '打开文件夹 ${name.isEmpty ? folder.path : name}',
      onTap: onTap,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: surface.tint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.folder_rounded,
                      size: 19,
                      color: theme.colorScheme.secondary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      name.isEmpty ? folder.path : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: surface.muted.withValues(alpha: 0.7),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({
    required this.entry,
    required this.selected,
    required this.theme,
    required this.surface,
    required this.onTap,
    required this.onDoubleTap,
  });

  final _FileEntry entry;
  final bool selected;
  final ThemeData theme;
  final AppSurface surface;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final name = entry.name;
    final formatTag = Fmt.formatTagForPath(entry.path);
    final fileIcon = switch (formatTag) {
      'PDF' => Icons.picture_as_pdf_outlined,
      'DOCX' || 'WORD' => Icons.description_outlined,
      'EPUB' || 'MOBI' || 'AZW' || 'AZW3' => Icons.menu_book_outlined,
      _ => Icons.article_outlined,
    };
    final meta = <String>[
      formatTag,
      Fmt.fileSize(entry.size),
      if (entry.modified != null) Fmt.date(entry.modified!),
    ].join('  ·  ');

    return Semantics(
      button: true,
      selected: selected,
      label: '${selected ? '取消选择' : '选择'} $name，$meta',
      onTap: onTap,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Material(
          color: selected
              ? theme.colorScheme.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: selected
                          ? theme.colorScheme.primary.withValues(alpha: 0.14)
                          : surface.tint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      fileIcon,
                      size: 18,
                      color: selected
                          ? theme.colorScheme.primary
                          : surface.muted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, color: surface.muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 18,
                    color: selected
                        ? theme.colorScheme.primary
                        : surface.muted.withValues(alpha: 0.5),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
