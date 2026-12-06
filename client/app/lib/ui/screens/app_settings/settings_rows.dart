import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// App version shown in «О приложении». main.dart overrides it with the
/// version from pubspec.yaml (package_info_plus); tests use the default.
final appVersionProvider = Provider<String>((ref) => '1.0.0');

/// Bytes of decrypted history kept on this device (payloads in cache).
final historyCacheBytesProvider = Provider<int>((ref) => ref
    .watch(historyProvider)
    .where((h) => h.payload != null)
    .fold(0, (sum, h) => sum + h.size));

/// Switch row (`.srow` + `.sw lg`).
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SettingsRow(
        icon: icon,
        title: title,
        subtitle: subtitle,
        onTap: () => onChanged(!value),
        trailing: AppSwitch(
            value: value, onChanged: onChanged, semanticLabel: title),
      );
}

/// A segmented setting can put its controls below the label on a phone.
class SettingsSegmentRow extends StatelessWidget {
  const SettingsSegmentRow({
    super.key,
    required this.icon,
    required this.title,
    required this.control,
    this.stackOnCompact = true,
  });

  final IconData icon;
  final String title;
  final Widget control;
  final bool stackOnCompact;

  @override
  Widget build(BuildContext context) {
    if (!stackOnCompact || !context.isCompact) {
      return SettingsRow(icon: icon, title: title, trailing: control);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsRow(icon: icon, title: title),
        Padding(
          padding: const EdgeInsets.fromLTRB(60, 0, 16, 12),
          child: Align(alignment: Alignment.centerLeft, child: control),
        ),
      ],
    );
  }
}

/// «Тема» [Системная | Светлая | Тёмная].
class ThemeRow extends ConsumerWidget {
  const ThemeRow({super.key, this.stackOnCompact = false});

  final bool stackOnCompact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return SettingsSegmentRow(
      icon: LucideIcons.moon,
      title: l.setTheme,
      stackOnCompact: stackOnCompact,
      control: Segmented<ThemeMode>(
        options: [
          (ThemeMode.system, l.themeSystem),
          (ThemeMode.light, l.themeLight),
          (ThemeMode.dark, l.themeDark),
        ],
        value: ref.watch(settingsProvider.select((s) => s.themeMode)),
        onChanged: ref.read(settingsProvider.notifier).setThemeMode,
      ),
    );
  }
}

/// «Язык» [Русский | English].
class LanguageRow extends ConsumerWidget {
  const LanguageRow({super.key, this.stackOnCompact = false});

  final bool stackOnCompact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return SettingsSegmentRow(
      icon: LucideIcons.globe,
      title: l.setLanguage,
      stackOnCompact: stackOnCompact,
      control: Segmented<AppLanguage>(
        options: [(AppLanguage.ru, l.langRu), (AppLanguage.en, l.langEn)],
        value: ref.watch(settingsProvider.select((s) => s.language)),
        onChanged: ref.read(settingsProvider.notifier).setLanguage,
      ),
    );
  }
}

/// «Кэш истории» with its size.
class CacheRow extends ConsumerWidget {
  const CacheRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final size = formatBytes(l, ref.watch(historyCacheBytesProvider));
    return SettingsRow(
      icon: LucideIcons.database,
      title: l.setCache,
      subtitle: l.setCacheHint(size),
    );
  }
}

/// «Buffer 1.0.0 · Протокол v1 · лицензии» → license page.
class AboutRow extends ConsumerWidget {
  const AboutRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final appVersion = ref.watch(appVersionProvider);
    return SettingsRow(
      icon: LucideIcons.info,
      title: l.aboutVersion(appVersion),
      subtitle: l.aboutProtocol(protocolVersion),
      trailing: Icon(Icons.chevron_right, size: 16, color: context.colors.text3),
      onTap: () => showLicensePage(
          context: context,
          applicationName: l.appTitle,
          applicationVersion: appVersion),
    );
  }
}
