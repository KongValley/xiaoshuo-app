import 'package:flutter/services.dart';

import 'library_repository.dart';

class AndroidImportSession {
  const AndroidImportSession({
    required this.sessionId,
    required this.totalCount,
    this.rootName,
  });

  final String sessionId;
  final int totalCount;
  final String? rootName;
}

/// Bridge to the native Android SAF helper in `MainActivity.kt`.
///
/// The app has no third-party plugins, so Android uses Storage Access Framework
/// for both multi-file selection and recursive folder tree selection. Metadata
/// is paged and bytes are staged in small batches on a background IO thread so
/// 5,000+ books can be imported without ANRs or excessive cache usage.
class NativeImport {
  NativeImport._();

  static const MethodChannel _channel = MethodChannel('shijuan/native');

  /// Legacy single-shot picker returning staged file paths.
  static Future<List<String>> pickTxtFiles() async {
    final result = await _channel.invokeMethod<List<dynamic>>('pickBookFiles');
    if (result == null) return const [];
    return [
      for (final item in result)
        if (item is String && item.isNotEmpty) item,
    ];
  }

  /// Opens Android's multi-file picker and prepares a lazy SAF import session.
  static Future<AndroidImportSession?> prepareBookFilesSession() async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'prepareBookFilesSession',
    );
    return _parseSession(result);
  }

  /// Opens Android's folder picker (`ACTION_OPEN_DOCUMENT_TREE`) and scans
  /// supported book files recursively into a lazy SAF import session.
  static Future<AndroidImportSession?> prepareBookFolderSession() async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'prepareBookFolderSession',
    );
    return _parseSession(result);
  }

  static AndroidImportSession? _parseSession(Map<dynamic, dynamic>? raw) {
    if (raw == null) return null;
    final id = raw['sessionId'] as String?;
    final total = (raw['total'] as num?)?.toInt() ?? 0;
    final rootName = (raw['rootName'] as String?)?.trim();
    if (id == null || id.isEmpty) return null;
    return AndroidImportSession(
      sessionId: id,
      totalCount: total,
      rootName: (rootName == null || rootName.isEmpty) ? null : rootName,
    );
  }

  /// Fetches lightweight metadata entries (`token`, `name`, `size`,
  /// `relativeDir`) in pages.
  static Future<List<AndroidImportEntry>> listSessionEntries(
    String sessionId, {
    required int offset,
    required int limit,
  }) async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
      'listSessionEntries',
      <String, dynamic>{
        'sessionId': sessionId,
        'offset': offset,
        'limit': limit,
      },
    );
    if (raw == null) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          AndroidImportEntry(
            token: (item['token'] as num?)?.toInt() ?? 0,
            name: item['name'] as String? ?? '',
            size: (item['size'] as num?)?.toInt() ?? 0,
            relativeDir: item['relativeDir'] as String? ?? '',
          ),
    ];
  }

  /// Copies a bounded batch of SAF tokens into temporary local cache on
  /// Android's background IO executor.
  static Future<List<AndroidStagedFile>> stageSessionBatch(
    String sessionId,
    List<int> tokens,
  ) async {
    final raw = await _channel.invokeMethod<List<dynamic>>(
      'stageSessionBatch',
      <String, dynamic>{
        'sessionId': sessionId,
        'tokens': tokens,
      },
    );
    if (raw == null) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          AndroidStagedFile(
            token: (item['token'] as num?)?.toInt() ?? 0,
            name: item['name'] as String? ?? '',
            size: (item['size'] as num?)?.toInt() ?? 0,
            path: item['path'] as String?,
            error: item['error'] as String?,
          ),
    ];
  }

  /// Signals an active Android SAF folder scan to abort early.
  static Future<void> cancelPrepareSession() async {
    try {
      await _channel.invokeMethod<void>('cancelPrepareSession');
    } catch (_) {
      // Ignore if channel unavailable.
    }
  }

  static Future<void> closeImportSession(String sessionId) async {
    try {
      await _channel.invokeMethod<void>(
        'closeImportSession',
        <String, dynamic>{'sessionId': sessionId},
      );
    } catch (_) {
      // Non-fatal cleanup.
    }
  }

  /// Clears temporary Android SAF import caches once copied into the library.
  static Future<void> clearImportCache() async {
    try {
      await _channel.invokeMethod<void>('clearImportCache');
    } catch (_) {
      // Non-fatal cleanup.
    }
  }
}
