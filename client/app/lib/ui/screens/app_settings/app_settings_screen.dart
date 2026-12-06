import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../platform/platform_interfaces.dart';
import '../../../ecosystem/buffer_account.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../namespace_settings/page_header.dart';
import '../account/account_screen.dart';
import 'desktop_settings.dart';
import 'mobile_settings.dart';

/// S12 — app settings (DESIGN.md §5 S12). Desktop (medium/expanded on a
/// desktop platform): sync, hotkeys, system, appearance, storage groups.
/// Phone (compact) / tablet: «Неймспейсы» + «Общие».
class AppSettingsScreen extends ConsumerWidget {
  const AppSettingsScreen({super.key, this.recording});

  /// Hotkey initially in the recording state (goldens / tests).
  final HotkeyAction? recording;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final c = context.colors;
    final wc = context.widthClass;
    final desktop =
        ref.watch(platformServicesProvider).isDesktop &&
        wc != WidthClass.compact;
    final ecosystem = ref.watch(bufferAccountProvider) != null;
    Widget withAccount(Widget groups) => ecosystem
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const AccountSettingsSection(),
              const SizedBox(height: 24),
              groups,
            ],
          )
        : groups;

    if (wc == WidthClass.compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CompactTitle(l.settingsTitle),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: withAccount(
                MobileSettings(showLegacyNamespaces: !ecosystem),
              ),
            ),
          ),
        ],
      );
    }
    return ColoredBox(
      color: c.bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: l.settingsTitle,
            subtitle: l.settingsSubtitle,
            monoSubtitle: false,
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(28, 22, 28, 28),
              child: withAccount(
                desktop
                    ? DesktopSettings(
                        twoColumns: wc == WidthClass.expanded,
                        recording: recording,
                      )
                    : Align(
                        alignment: Alignment.topLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: MobileSettings(
                            showLegacyNamespaces: !ecosystem,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
