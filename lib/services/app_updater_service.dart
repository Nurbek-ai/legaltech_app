import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AppReleaseInfo {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final String releaseNotes;
  final bool forceUpdate;

  const AppReleaseInfo({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.releaseNotes,
    required this.forceUpdate,
  });

  factory AppReleaseInfo.fromMap(Map<String, dynamic> map) {
    return AppReleaseInfo(
      versionCode: (map['version_code'] as num?)?.toInt() ?? 0,
      versionName: (map['version_name']?.toString() ?? '').trim(),
      apkUrl: (map['apk_url']?.toString() ?? '').trim(),
      releaseNotes: (map['release_notes']?.toString() ?? '').trim(),
      forceUpdate: map['force_update'] == true,
    );
  }
}

/// Built-in Android In-App APK Updater for YAN360.
///
/// IMPORTANT: Whenever you bump `version: X.Y.Z+N` in `pubspec.yaml`,
/// update [currentVersionName] ('X.Y.Z') and [currentVersionCode] (N) below
/// before running `flutter build apk --release`.
class AppUpdaterService {
  AppUpdaterService._();
  static final AppUpdaterService instance = AppUpdaterService._();

  /// Keep in sync with `version: 1.0.1+3` in pubspec.yaml
  static const String currentVersionName = '1.0.1';
  static const int currentVersionCode = 3;

  bool _hasCheckedThisSession = false;
  bool _isDialogOpen = false;

  Future<void> checkForUpdate(
    BuildContext context, {
    bool userInitiated = false,
  }) async {
    if (!Platform.isAndroid) return;
    if (_isDialogOpen) return;
    if (!userInitiated && _hasCheckedThisSession) return;
    _hasCheckedThisSession = true;

    try {
      final rows = await Supabase.instance.client
          .from('app_releases')
          .select(
            'version_code, version_name, apk_url, release_notes, force_update',
          )
          .eq('platform', 'android')
          .eq('is_active', true)
          .order('version_code', ascending: false)
          .limit(1);

      if (rows.isEmpty) return;
      final latest = AppReleaseInfo.fromMap(
        Map<String, dynamic>.from(rows.first),
      );

      if (latest.versionCode <= currentVersionCode || latest.apkUrl.isEmpty) {
        if (userInitiated && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Sizda ilovaning eng so‘nggi versiyasi o‘rnatilgan.'),
              duration: Duration(seconds: 2),
            ),
          );
        }
        return;
      }

      if (!context.mounted) return;
      _isDialogOpen = true;
      await showDialog<void>(
        context: context,
        barrierDismissible: !latest.forceUpdate,
        builder: (_) => _AppUpdateDialog(release: latest),
      );
      _isDialogOpen = false;
    } catch (e) {
      debugPrint('AppUpdaterService check skipped: $e');
    }
  }
}

class _AppUpdateDialog extends StatefulWidget {
  final AppReleaseInfo release;

  const _AppUpdateDialog({required this.release});

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  static const Color _primaryBlue = Color(0xFF147DD1);
  static const Color _darkNavy = Color(0xFF102B50);
  static const Color _lightBlue = Color(0xFFEEF5FD);
  static const Color _borderBlue = Color(0xFFD5E6F9);
  static const Color _mutedSlate = Color(0xFF5D7088);

  bool _downloading = false;
  double _progress = 0.0;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  String? _statusText;
  String? _errorText;
  HttpClient? _httpClient;

  @override
  void dispose() {
    _httpClient?.close(force: true);
    super.dispose();
  }

  String _formatMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _startDownloadAndInstall() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _progress = 0.0;
      _receivedBytes = 0;
      _totalBytes = 0;
      _errorText = null;
      _statusText = 'Ruxsat tekshirilmoqda...';
    });

    try {
      // 1. Ensure Android allows this app to launch the APK package installer
      var installPerm = await Permission.requestInstallPackages.status;
      if (!installPerm.isGranted) {
        installPerm = await Permission.requestInstallPackages.request();
      }
      if (!installPerm.isGranted) {
        if (!mounted) return;
        setState(() {
          _downloading = false;
          _statusText = null;
          _errorText =
              'Yangilash uchun ilovalarni o‘rnatish ruxsatini yoqing va qayta urinib ko‘ring.';
        });
        return;
      }

      // 2. Download APK to app cache directory with live progress
      if (mounted) {
        setState(() => _statusText = 'Yangilanish yuklab olinmoqda...');
      }

      final cacheDir = await getTemporaryDirectory();
      final apkFile = File(
        '${cacheDir.path}${Platform.pathSeparator}yan360_v${widget.release.versionCode}.apk',
      );
      if (await apkFile.exists()) {
        await apkFile.delete();
      }

      final uri = Uri.parse(widget.release.apkUrl);
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 25);
      _httpClient = client;

      final request = await client.getUrl(uri);
      final response = await request.close();

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Server xatosi: HTTP ${response.statusCode}');
      }

      final total = response.contentLength;
      final sink = apkFile.openWrite();
      var received = 0;
      var lastUiUpdate = DateTime.now();

      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (mounted && now.difference(lastUiUpdate).inMilliseconds >= 90) {
          lastUiUpdate = now;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
            _progress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
          });
        }
      }

      await sink.flush();
      await sink.close();
      client.close();
      _httpClient = null;

      if (!mounted) return;
      setState(() {
        _receivedBytes = received;
        _totalBytes = total > 0 ? total : received;
        _progress = 1.0;
        _statusText = 'O‘rnatish oynasi ochilmoqda...';
      });

      // 3. Hand off APK to Android's native Package Installer via OpenFilex
      final result = await OpenFilex.open(
        apkFile.path,
        type: 'application/vnd.android.package-archive',
      );

      if (!mounted) return;
      if (result.type != ResultType.done) {
        setState(() {
          _downloading = false;
          _statusText = null;
          _errorText =
              'O‘rnatish oynasini ochib bo‘lmadi: ${result.message}';
        });
      } else {
        setState(() {
          _downloading = false;
          _statusText = 'O‘rnatishni tasdiqlang.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _statusText = null;
        _errorText =
            'Yuklab olishda xatolik yuz berdi. Internet aloqasini tekshirib, qayta urinib ko‘ring.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final percent = (_progress * 100).round();

    return PopScope(
      canPop: !release.forceUpdate && !_downloading,
      child: Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: _borderBlue),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: _lightBlue,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _borderBlue),
                    ),
                    child: const Icon(
                      Icons.system_update_rounded,
                      color: _primaryBlue,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'Yangi versiya mavjud',
                          style: TextStyle(
                            color: _darkNavy,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'v${AppUpdaterService.currentVersionName} → v${release.versionName}',
                          style: const TextStyle(
                            color: _primaryBlue,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (release.releaseNotes.isNotEmpty) ...<Widget>[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _lightBlue,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _borderBlue),
                  ),
                  child: Text(
                    release.releaseNotes,
                    style: const TextStyle(
                      color: _darkNavy,
                      fontSize: 13,
                      height: 1.42,
                    ),
                  ),
                ),
              ],
              if (_downloading || _statusText != null) ...<Widget>[
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        _statusText ?? 'Yuklab olinmoqda...',
                        style: const TextStyle(
                          color: _mutedSlate,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (_totalBytes > 0)
                      Text(
                        '$percent% (${_formatMb(_receivedBytes)} / ${_formatMb(_totalBytes)})',
                        style: const TextStyle(
                          color: _primaryBlue,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: _totalBytes > 0 ? _progress : null,
                    minHeight: 7,
                    backgroundColor: _lightBlue,
                    valueColor: const AlwaysStoppedAnimation<Color>(_primaryBlue),
                  ),
                ),
              ],
              if (_errorText != null) ...<Widget>[
                const SizedBox(height: 12),
                Text(
                  _errorText!,
                  style: const TextStyle(
                    color: Color(0xFFC62828),
                    fontSize: 12.2,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: <Widget>[
                  if (!release.forceUpdate && !_downloading) ...<Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _mutedSlate,
                          side: const BorderSide(color: _borderBlue),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: const Text(
                          'Keyinroq',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    flex: 2,
                    child: ElevatedButton(
                      onPressed: _downloading ? null : _startDownloadAndInstall,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _primaryBlue,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: _primaryBlue.withValues(
                          alpha: 0.55,
                        ),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: Text(
                        _downloading
                            ? 'Yuklanmoqda...'
                            : (_errorText != null
                                  ? 'Qayta urinish'
                                  : 'Yangilash'),
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}