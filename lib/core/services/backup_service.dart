import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:lute_for_mobile/core/services/backup_folder_service.dart';

class BackupService {
  static const Duration defaultTimeout = Duration(seconds: 30);

  /// Large Lute databases on slow devices can take minutes to copy,
  /// gzip, transfer, or restore. Use a generous timeout for those
  /// operations instead of the short settings/listing timeout.
  static const Duration backupTransferTimeout = Duration(minutes: 5);
  // Snapshot taken from the Settings page served by 192.168.1.42:5001 on
  // 2026-03-13, then pinned to the Termux backup directory.
  static const String termuxBackupDir =
      '/data/data/com.termux/files/home/.local/share/Lute3/backups';
  static const List<String> _defaultSettingsEnabledCheckboxes = [
    'backup_enabled',
    'backup_auto',
    'backup_warn',
    'show_highlights',
    'term_popup_promote_parent_translation',
    'term_popup_show_components',
    'use_ankiconnect',
  ];
  static const Map<String, String> _defaultSettingsFieldValues = {
    'backup_dir': termuxBackupDir,
    'backup_count': '5',
    'current_theme': '-',
    'custom_styles': '',
    'stats_calc_sample_size': '5',
    'ankiconnect_url': 'http://127.0.0.1:8765',
    'mecab_path': '',
    'japanese_reading': 'katakana',
  };

  static Future<List<Map<String, dynamic>>> listBackups(
    String serverUrl, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      final response = await http
          .get(Uri.parse('$serverUrl/backup/index'))
          .timeout(timeout);

      if (response.statusCode == 200) {
        final html = response.body;
        final backups = <Map<String, dynamic>>[];

        final tableRegex = RegExp(
          r'<table[^>]*class="[^"]*dataTable[^"]*"[^>]*>(.*?)</table>',
          dotAll: true,
        );
        final tableMatch = tableRegex.firstMatch(html);

        if (tableMatch == null) {
          return backups;
        }

        final tableContent = tableMatch.group(1)!;
        final rowRegex = RegExp(r'<tr[^>]*>(.*?)</tr>', dotAll: true);
        final rowMatches = rowRegex.allMatches(tableContent);

        for (final rowMatch in rowMatches) {
          final row = rowMatch.group(1)!;
          final cellRegex = RegExp(r'<td[^>]*>(.*?)</td>', dotAll: true);
          final cellMatches = cellRegex.allMatches(row).toList();

          if (cellMatches.length >= 3) {
            final filename = _stripHtml(cellMatches[0].group(1)!.trim());
            final size = _stripHtml(cellMatches[1].group(1)!.trim());
            final lastModifiedStr = _stripHtml(cellMatches[2].group(1)!.trim());

            final linkRegex = RegExp(r'href="(/backup/download/[^"]+)"');
            final linkSource = cellMatches.length > 3
                ? cellMatches[3].group(1)!
                : row;
            final linkMatch = linkRegex.firstMatch(linkSource);
            final downloadFilename = linkMatch != null
                ? linkMatch.group(1)!.split('/').last
                : filename;

            final isManual = filename.startsWith('manual_');
            final lastModified = _parseDateTime(lastModifiedStr);

            backups.add({
              'filename': filename,
              'size': size,
              'lastModified': lastModified,
              'isManual': isManual,
              'downloadFilename': downloadFilename,
            });
          }
        }

        return backups;
      } else {
        throw Exception('Failed to load backups: ${response.statusCode}');
      }
    } catch (e) {
      throw Exception('Failed to load backups: $e');
    }
  }

  static String _stripHtml(String html) {
    return html.replaceAll(RegExp(r'<[^>]*>'), '').trim();
  }

  static String _extractErrorMessage(String body, String fallback) {
    try {
      final decoded = json.decode(body);
      if (decoded is Map<String, dynamic>) {
        final message = decoded['errmsg']?.toString().trim();
        if (message != null && message.isNotEmpty) {
          return message;
        }
      }
    } catch (_) {
      // Ignore and use the fallback below.
    }
    return fallback;
  }

  static int _parseDateTime(String dateStr) {
    try {
      final parts = dateStr.split(' ');
      final dateParts = parts[0].split('-');
      final timeParts = parts[1].split(':');

      final year = int.parse(dateParts[0]);
      final month = int.parse(dateParts[1]);
      final day = int.parse(dateParts[2]);
      final hour = int.parse(timeParts[0]);
      final minute = int.parse(timeParts[1]);
      final second = int.parse(timeParts[2]);

      return DateTime(
        year,
        month,
        day,
        hour,
        minute,
        second,
      ).millisecondsSinceEpoch;
    } catch (e) {
      return DateTime.now().millisecondsSinceEpoch;
    }
  }

  static Future<String> createBackup(
    String serverUrl, {
    Duration timeout = backupTransferTimeout,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$serverUrl/backup/do_backup'),
            body: {'type': 'manual'},
          )
          .timeout(timeout);

      if (response.statusCode == 200) {
        return 'Backup created successfully';
      } else {
        throw Exception('Failed to create backup: ${response.statusCode}');
      }
    } on TimeoutException {
      throw Exception(
        'Backup creation timed out after ${timeout.inSeconds} seconds',
      );
    } catch (e) {
      throw Exception('Failed to create backup: $e');
    }
  }

  static Future<String> downloadBackup(
    String serverUrl,
    String filename, {
    String serverType = 'termux',
    Duration timeout = backupTransferTimeout,
  }) async {
    try {
      final response = await http
          .get(Uri.parse('$serverUrl/backup/download/$filename'))
          .timeout(timeout);

      if (response.statusCode == 200) {
        final downloadsDir = Directory('/storage/emulated/0/Download');
        await downloadsDir.create(recursive: true);
        final prefix = serverType == 'termux' ? 'termux' : 'localurl';
        final renamedFilename = '${prefix}_$filename';
        final file = File('${downloadsDir.path}/$renamedFilename');
        await file.writeAsBytes(response.bodyBytes);
        return file.path;
      } else {
        throw Exception('Failed to download backup: ${response.statusCode}');
      }
    } catch (e) {
      throw Exception('Failed to download backup: $e');
    }
  }

  static Future<Uint8List> fetchBackupBytes(
    String serverUrl,
    String filename, {
    Duration timeout = backupTransferTimeout,
  }) async {
    final response = await http
        .get(Uri.parse('$serverUrl/backup/download/$filename'))
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw Exception('Failed to download backup: ${response.statusCode}');
    }
    return response.bodyBytes;
  }

  /// Export the newest backup on the server into the user-chosen SAF
  /// backup folder (if configured). Returns the exported filename, or
  /// null if no folder is configured / nothing to export / failure.
  ///
  /// Retention: the folder is pruned to [maxKeep] newest lute backups
  /// so we never pile up dozens of .db files there.
  static Future<String?> exportLatestBackupToFolder(
    String serverUrl, {
    int? maxKeep,
    Duration timeout = backupTransferTimeout,
  }) async {
    final folder = await BackupFolderService.instance.getFolder();
    if (folder == null) return null;

    final backups = await listBackups(serverUrl, timeout: timeout);
    if (backups.isEmpty) return null;
    backups.sort((a, b) =>
        (b['lastModified'] as int? ?? 0).compareTo(a['lastModified'] as int? ?? 0));
    final newest = backups.first;
    final filename = (newest['downloadFilename'] as String? ??
            newest['filename'] as String?)
        ?.toString();
    if (filename == null || filename.isEmpty) return null;

    try {
      final bytes = await fetchBackupBytes(
        serverUrl,
        filename,
        timeout: timeout,
      );
      await BackupFolderService.instance.exportBackup(
        bytes,
        filename,
        maxKeep: maxKeep ?? BackupFolderService.defaultMaxKeep,
      );
      return filename;
    } catch (e) {
      debugPrint('exportLatestBackupToFolder: failed: $e');
      return null;
    }
  }

  static Future<String> restoreBackup(
    String serverUrl,
    String filename, {
    Duration timeout = backupTransferTimeout,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$serverUrl/backup/do_restore'),
            body: {'filename': filename},
          )
          .timeout(timeout);

      if (response.statusCode == 200) {
        return 'Restore completed successfully';
      } else {
        throw Exception(
          _extractErrorMessage(
            response.body,
            'Failed to restore backup: ${response.statusCode}',
          ),
        );
      }
    } on TimeoutException {
      throw Exception('Restore timed out after ${timeout.inSeconds} seconds');
    } catch (e) {
      throw Exception('Failed to restore backup: $e');
    }
  }

  static Future<void> uploadBackup(
    String serverUrl,
    String localFilePath, {
    Duration timeout = backupTransferTimeout,
  }) async {
    try {
      final filename = localFilePath.split(Platform.pathSeparator).last;
      if (!filename.endsWith('.db.gz')) {
        throw Exception('Backup file must end with .db.gz');
      }

      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$serverUrl/backup/upload'),
      );
      request.files.add(
        await http.MultipartFile.fromPath(
          'backup_file',
          localFilePath,
          filename: filename,
        ),
      );

      final response = await request.send().timeout(timeout);
      if (response.statusCode != 200 &&
          response.statusCode != 302 &&
          response.statusCode != 303) {
        throw Exception('Failed to upload backup: ${response.statusCode}');
      }
    } on TimeoutException {
      throw Exception(
        'Backup upload timed out after ${timeout.inSeconds} seconds',
      );
    } catch (e) {
      throw Exception('Failed to upload backup: $e');
    }
  }

  static Future<void> deleteBackup(
    String serverUrl,
    String filename, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$serverUrl/backup/do_delete'),
            body: {'filename': filename},
          )
          .timeout(timeout);

      if (response.statusCode != 200) {
        throw Exception(
          _extractErrorMessage(
            response.body,
            'Failed to delete backup: ${response.statusCode}',
          ),
        );
      }
    } on TimeoutException {
      throw Exception('Delete timed out after ${timeout.inSeconds} seconds');
    } catch (e) {
      throw Exception('Failed to delete backup: $e');
    }
  }

  static Future<String> getBackupDir(
    String serverUrl, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      final response = await http
          .get(Uri.parse('$serverUrl/settings/index'))
          .timeout(timeout);

      if (response.statusCode == 200) {
        final html = response.body;
        final regex = RegExp(r'name="backup_dir"[^>]*value="([^"]*)"');
        final match = regex.firstMatch(html);
        if (match != null) {
          return match.group(1) ?? '';
        }
        throw Exception('backup_dir field not found in settings page');
      } else {
        throw Exception('Failed to load settings: ${response.statusCode}');
      }
    } on TimeoutException {
      throw Exception(
        'Getting backup_dir timed out after ${timeout.inSeconds} seconds',
      );
    } catch (e) {
      throw Exception('Failed to get backup_dir: $e');
    }
  }

  static Future<void> updateBackupDir(String serverUrl, String newPath) async {
    try {
      final encodedPath = Uri.encodeComponent(newPath);
      final response = await http.post(
        Uri.parse('$serverUrl/settings/set/backup_dir/$encodedPath'),
      );

      if (response.statusCode == 200) {
        return;
      } else {
        throw Exception('Failed to update backup_dir: ${response.statusCode}');
      }
    } catch (e) {
      throw Exception('Failed to update backup_dir: $e');
    }
  }

  static Future<Map<String, dynamic>> getAllSettings(
    String serverUrl, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      // ignore: avoid_print
      print('getAllSettings: GET $serverUrl/settings/index');
      final response = await http
          .get(Uri.parse('$serverUrl/settings/index'))
          .timeout(timeout);
      // ignore: avoid_print
      print(
        'getAllSettings: GET returned status=${response.statusCode}, '
        'body length=${response.body.length}',
      );

      if (response.statusCode == 200) {
        final html = response.body;
        final jsonStr = _extractLuteUserSettingsJson(html);
        final settings = Map<String, dynamic>.from(json.decode(jsonStr));
        // ignore: avoid_print
        print(
          'getAllSettings: parsed ${settings.length} keys, '
          'backup_dir=${settings['backup_dir']}',
        );
        return settings;
      } else {
        throw Exception('Failed to load settings: ${response.statusCode}');
      }
    } on TimeoutException {
      throw Exception(
        'Getting settings timed out after ${timeout.inSeconds} seconds',
      );
    } catch (e) {
      throw Exception('Failed to get all settings: $e');
    }
  }

  static Future<void> restoreDefaultTermuxSettings(
    String serverUrl, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      final formBody = <String, String>{
        for (final field in _defaultSettingsEnabledCheckboxes) field: 'y',
        ..._defaultSettingsFieldValues,
        'submit': 'Save',
      };

      final response = await http
          .post(
            Uri.parse('$serverUrl/settings/index'),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: formBody,
          )
          .timeout(timeout);

      if (response.statusCode != 200) {
        throw Exception(
          'Failed to restore default settings: ${response.statusCode}',
        );
      }
    } on TimeoutException {
      throw Exception(
        'Restoring default settings timed out after ${timeout.inSeconds} seconds',
      );
    } catch (e) {
      throw Exception('Failed to restore default Termux settings: $e');
    }
  }

  /// Extracts the JSON object assigned to `LUTE_USER_SETTINGS` from HTML/JS.
  /// Uses balanced brace parsing so values containing CSS/braces are handled.
  static String _extractLuteUserSettingsJson(String html) {
    const marker = 'LUTE_USER_SETTINGS';
    final markerIndex = html.indexOf(marker);
    if (markerIndex == -1) {
      throw Exception('LUTE_USER_SETTINGS not found in settings page');
    }

    final equalsIndex = html.indexOf('=', markerIndex);
    if (equalsIndex == -1) {
      throw Exception('LUTE_USER_SETTINGS assignment not found');
    }

    final objectStart = html.indexOf('{', equalsIndex);
    if (objectStart == -1) {
      throw Exception('LUTE_USER_SETTINGS object start not found');
    }

    int depth = 0;
    bool inString = false;
    String? stringDelimiter;
    bool escaping = false;

    for (int i = objectStart; i < html.length; i++) {
      final ch = html[i];

      if (inString) {
        if (escaping) {
          escaping = false;
          continue;
        }
        if (ch == r'\') {
          escaping = true;
          continue;
        }
        if (ch == stringDelimiter) {
          inString = false;
          stringDelimiter = null;
        }
        continue;
      }

      if (ch == '"' || ch == "'") {
        inString = true;
        stringDelimiter = ch;
        continue;
      }

      if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          return html.substring(objectStart, i + 1);
        }
      }
    }

    throw Exception('Unterminated LUTE_USER_SETTINGS object');
  }

  static const _checkboxFields = [
    'backup_enabled',
    'backup_auto',
    'backup_warn',
    'show_highlights',
    'open_popup_in_new_tab',
    'stop_audio_on_term_form_open',
    'term_popup_promote_parent_translation',
    'term_popup_show_components',
    'use_ankiconnect',
  ];

  static const _textFieldFields = [
    'backup_dir',
    'backup_count',
    'current_theme',
    'custom_styles',
    'mecab_path',
    'japanese_reading',
    'stats_calc_sample_size',
    'ankiconnect_url',
  ];

  static bool _isCheckboxTrue(dynamic value) {
    if (value is bool) return value;
    if (value is String) return value == '1' || value.toLowerCase() == 'true';
    return false;
  }

  static Future<void> updateBackupDirSafe(
    String serverUrl,
    String newBackupDir, {
    Duration timeout = defaultTimeout,
  }) async {
    // ignore: avoid_print
    print(
      'updateBackupDirSafe: enter serverUrl=$serverUrl newDir=$newBackupDir',
    );
    try {
      final settings = await getAllSettings(serverUrl, timeout: timeout);
      // ignore: avoid_print
      print(
        'updateBackupDirSafe: getAllSettings returned, current backup_dir = '
        '${settings['backup_dir']}',
      );

      // The form has a SelectField for current_theme that only
      // accepts theme filenames bundled with the running lute.
      // A restored DB may carry a theme name from a different
      // lute (e.g. Termux) that's not in this build, and
      // validation would fail. Fetch the live choice list and
      // substitute a valid default if the stored value isn't
      // present.
      final validThemes = await _fetchThemeChoices(serverUrl, timeout: timeout);
      final currentTheme = settings['current_theme']?.toString() ?? '';
      final safeTheme = validThemes.contains(currentTheme) ? currentTheme : '-';

      final formBody = <MapEntry<String, String>>[];

      for (final field in _checkboxFields) {
        final value = settings[field];
        if (_isCheckboxTrue(value)) {
          formBody.add(MapEntry(field, 'y'));
        }
      }

      for (final field in _textFieldFields) {
        final value = settings[field];
        String strValue = value?.toString() ?? '';
        if (field == 'current_theme') strValue = safeTheme;
        formBody.add(MapEntry(field, strValue));
      }

      final backupDirIndex = formBody.indexWhere((e) => e.key == 'backup_dir');
      if (backupDirIndex >= 0) {
        formBody[backupDirIndex] = MapEntry('backup_dir', newBackupDir);
      } else {
        formBody.add(MapEntry('backup_dir', newBackupDir));
      }

      formBody.add(const MapEntry('submit', 'Save'));

      // ignore: avoid_print
      print(
        'updateBackupDirSafe: formBody values = '
        '${formBody.map((e) => '${e.key}=${e.value}').toList()}',
      );

      final response = await http
          .post(
            Uri.parse('$serverUrl/settings/index'),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: Map<String, String>.fromEntries(formBody),
          )
          .timeout(timeout);

      final body = response.body;
      final saved = !body.contains('name="backup_dir"');
      // ignore: avoid_print
      print(
        'updateBackupDirSafe: POST status=${response.statusCode}, '
        'body_len=${body.length}, saved=$saved',
      );
      if (!saved) {
        throw Exception(
          'Form validation failed; backup_dir was NOT saved.',
        );
      }
    } on TimeoutException {
      throw Exception(
        'Updating backup_dir timed out after ${timeout.inSeconds} seconds',
      );
    } catch (e) {
      throw Exception('Failed to update backup_dir safely: $e');
    }
  }

  /// Scrape the current theme <option> values from the rendered
  /// settings form. The form is rendered server-side with all
  /// available themes, so we can read them straight from the
  /// <select> element. Returns an empty set if scraping fails;
  /// the caller will then fall back to the default theme.
  static Future<Set<String>> _fetchThemeChoices(
    String serverUrl, {
    Duration timeout = defaultTimeout,
  }) async {
    try {
      final response = await http
          .get(Uri.parse('$serverUrl/settings/index'))
          .timeout(timeout);
      if (response.statusCode != 200) return <String>{};
      final html = response.body;
      final choices = <String>{};
      final optionRegex = RegExp(
        r'<option[^>]*value="([^"]+)"[^>]*>',
        dotAll: true,
      );
      for (final m in optionRegex.allMatches(html)) {
        choices.add(m.group(1)!);
      }
      return choices;
    } catch (_) {
      return <String>{};
    }
  }
}
