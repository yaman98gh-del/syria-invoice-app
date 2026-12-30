import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

enum AppThemeChoice { green, blue, dark, custom }

class AppSettings extends ChangeNotifier {
  static const String _path = '/data/data/com.team.app/files/taim_settings.json';
  static const Color _green = Color(0xFF1B5E20);

  AppThemeChoice theme = AppThemeChoice.green;
  Color customColor = const Color(0xFF6A1B9A);
  String languageCode = 'ar';
  String lastSeenEditId = '';
  Future<void> _writes = Future<void>.value();

  bool get isEnglish => languageCode == 'en';

  Locale get locale => Locale(languageCode);

  Future<void> load() async {
    try {
      final data = jsonDecode(await File(_path).readAsString());
      if (data is! Map) return;
      theme = AppThemeChoice.values.firstWhere(
        (t) => t.name == data['theme'],
        orElse: () => AppThemeChoice.green,
      );
      final color = data['customColor'];
      if (color is int) customColor = Color(color);
      languageCode = data['language'] == 'en' ? 'en' : 'ar';
      lastSeenEditId = (data['lastSeenEditId'] ?? '').toString();
    } catch (_) {}
  }

  Future<void> _save() {
    final payload = jsonEncode(<String, dynamic>{
      'theme': theme.name,
      'customColor': customColor.toARGB32(),
      'language': languageCode,
      'lastSeenEditId': lastSeenEditId,
    });
    return _writes = _writes.then((_) async {
      try {
        final file = File(_path);
        await file.parent.create(recursive: true);
        await file.writeAsString(payload, flush: true);
      } catch (_) {}
    });
  }

  void update({AppThemeChoice? theme, Color? customColor, String? languageCode}) {
    this.theme = theme ?? this.theme;
    this.customColor = customColor ?? this.customColor;
    this.languageCode = languageCode ?? this.languageCode;
    notifyListeners();
    _save();
  }

  void markEditSeen(String editId) {
    lastSeenEditId = editId;
    _save();
  }

  ThemeData get themeData {
    final dark = theme == AppThemeChoice.dark;
    final seed = switch (theme) {
      AppThemeChoice.blue => const Color(0xFF0D47A1),
      AppThemeChoice.custom => customColor,
      _ => _green,
    };
    var scheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: dark ? Brightness.dark : Brightness.light,
    );
    if (!dark) {
      final light = ThemeData.estimateBrightnessForColor(seed) == Brightness.light;
      scheme = scheme.copyWith(
        primary: seed,
        onPrimary: light ? Colors.black : Colors.white,
      );
    }
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark ? scheme.surface : const Color(0xFFF4F6F8),
    );
  }
}

final AppSettings appSettings = AppSettings();

String tr(String ar, String en) => appSettings.isEnglish ? en : ar;

class SettingsCard extends StatelessWidget {
  const SettingsCard({super.key});

  Widget _channel(String label, int value, ValueChanged<int> onChanged) {
    return Row(
      children: [
        SizedBox(width: 20, child: Text(label)),
        Expanded(
          child: Slider(
            max: 255,
            value: value.toDouble(),
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appSettings,
      builder: (context, _) {
        final argb = appSettings.customColor.toARGB32();
        final r = (argb >> 16) & 0xff;
        final g = (argb >> 8) & 0xff;
        final b = argb & 0xff;
        final names = <AppThemeChoice, String>{
          AppThemeChoice.green: tr('أخضر', 'Green'),
          AppThemeChoice.blue: tr('أزرق', 'Blue'),
          AppThemeChoice.dark: tr('داكن', 'Dark'),
          AppThemeChoice.custom: tr('مخصص', 'Custom'),
        };
        void setColor(int red, int green, int blue) {
          appSettings.update(
            customColor: Color.fromARGB(255, red, green, blue),
          );
        }

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('الإعدادات', 'Settings'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'ar', label: Text('العربية')),
                    ButtonSegment(value: 'en', label: Text('English')),
                  ],
                  selected: {appSettings.languageCode},
                  onSelectionChanged: (s) =>
                      appSettings.update(languageCode: s.first),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final choice in AppThemeChoice.values)
                      ChoiceChip(
                        label: Text(names[choice]!),
                        selected: appSettings.theme == choice,
                        onSelected: (_) => appSettings.update(theme: choice),
                      ),
                  ],
                ),
                if (appSettings.theme == AppThemeChoice.custom) ...[
                  _channel('R', r, (v) => setColor(v, g, b)),
                  _channel('G', g, (v) => setColor(r, v, b)),
                  _channel('B', b, (v) => setColor(r, g, v)),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
