import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateChecker {
  static bool _checkedThisSession = false;

  static Future<void> checkForUpdate(
    BuildContext context, {
    bool force = false,
  }) async {
    if (_checkedThisSession && !force) return;
    _checkedThisSession = true;

    try {
      final info = await PackageInfo.fromPlatform();
      final currentVersion = info.version.trim();
      final currentBuild = int.tryParse(info.buildNumber.trim()) ?? 0;

      final doc = await FirebaseFirestore.instance
          .collection('app_config')
          .doc('version')
          .get();

      if (!doc.exists) return;
      final data = doc.data() ?? <String, dynamic>{};

      final latestVersion = (data['latest_version'] ?? '').toString().trim();
      final latestBuild = _toInt(data['latest_build']);
      final forceUpdate = data['force_update'] == true;
      final notes = (data['notes'] ?? '').toString().trim();
      final apkUrl = (data['apk_url'] ?? '').toString().trim();

      final hasUpdate = _isNewer(
        currentVersion: currentVersion,
        currentBuild: currentBuild,
        latestVersion: latestVersion,
        latestBuild: latestBuild,
      );

      if (!hasUpdate || !context.mounted) return;

      await showDialog<void>(
        context: context,
        barrierDismissible: !forceUpdate,
        builder: (ctx) => PopScope(
          canPop: !forceUpdate,
          child: AlertDialog(
            title: const Text('يتوفر تحديث جديد'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('الإصدار الحالي: $currentVersion+$currentBuild'),
                Text('الإصدار الجديد: $latestVersion+$latestBuild'),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(notes),
                ],
                if (apkUrl.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SelectableText(
                    apkUrl,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ],
            ),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('لاحقاً'),
                ),
              FilledButton(
                onPressed: () async {
                  if (!forceUpdate) Navigator.pop(ctx);
                  if (apkUrl.isNotEmpty) {
                    final uri = Uri.tryParse(apkUrl);
                    if (uri != null) {
                      unawaited(
                        launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        ),
                      );
                    }
                  }
                },
                child: Text(apkUrl.isNotEmpty ? 'تحديث الآن' : 'حسناً'),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      // تجاهل أخطاء الشبكة بصمت حتى لا تعطل فتح التطبيق
    }
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString().trim() ?? '') ?? 0;
  }

  static bool _isNewer({
    required String currentVersion,
    required int currentBuild,
    required String latestVersion,
    required int latestBuild,
  }) {
    final cmp = _compareSemver(latestVersion, currentVersion);
    if (cmp != 0) return cmp > 0;
    return latestBuild > currentBuild;
  }

  static int _compareSemver(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }
}
