import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import '../files/file_ui.dart' show displayPath;
import 'settings_rows.dart';

/// S12 group «Файлы»: download folder (+ «Изменить» where a folder picker
/// returns a usable path, i.e. desktop), «Всегда спрашивать, куда
/// сохранять», «Уведомлять о новых файлах». Hidden for servers without
/// files.
class FilesSettingsGroup extends ConsumerWidget {
  const FilesSettingsGroup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(filesSupportedProvider)) return const SizedBox.shrink();
    final l = context.l10n;
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final fs = ref.watch(platformServicesProvider).fileSystem;
    final dir = ref.watch(downloadDirectoryProvider).valueOrNull;

    Future<void> change() async {
      final d = await fs.chooseDirectory(initial: dir);
      if (d != null) await n.setDownloadDirectory(d);
    }

    return SettingsGroup(title: l.settingsFiles, children: [
      SettingsRow(
        icon: LucideIcons.folder,
        title: l.settingsFilesFolder,
        subtitle: dir == null ? '—' : displayPath(dir),
        monoSubtitle: true,
        trailing: fs.canChooseDirectory
            ? AppButton(
                label: l.settingsFilesChange,
                variant: AppButtonVariant.outline,
                size: AppButtonSize.small,
                onPressed: change)
            : null,
      ),
      SwitchRow(
          icon: LucideIcons.folderInput,
          title: l.settingsFilesAsk,
          subtitle: l.settingsFilesAskHint,
          value: s.askWhereToSave,
          onChanged: n.setAskWhereToSave),
      SwitchRow(
          icon: LucideIcons.bellRing,
          title: l.settingsFilesNotify,
          subtitle: l.settingsFilesNotifyHint,
          value: s.notifyFiles,
          onChanged: n.setNotifyFiles),
    ]);
  }
}
