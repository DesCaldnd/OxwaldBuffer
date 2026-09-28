import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// S11 «Шифрование и возможности» (contract v1.2), read-only: namespace
/// options and server limits set by the administrator — hidden metadata,
/// key rotation period, current key epoch and its age, pinning limit,
/// upload resume, signing and rich content. Rebuilds live on
/// `NamespaceSettingsChanged` (the core republishes [SessionFeatures]).
///
/// Only for the active namespace of a v1.2 server (other namespaces have
/// no session to ask).
class NamespaceInfoGroup extends ConsumerWidget {
  const NamespaceInfoGroup({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final f = ref.watch(featuresProvider);
    final epochInfo = ref.watch(epochProvider);
    final keys = ref.watch(keyStateProvider);
    final now = ref.watch(clockProvider)();
    final epoch = epochInfo?.epoch ?? keys.currentEpoch;
    final created = epochInfo != null && epochInfo.hasCreatedAt()
        ? epochInfo.createdAt.toDateTime()
        : null;

    Widget row(IconData icon, String title, String value,
            {String? subtitle, Tone tone = Tone.muted}) =>
        SettingsRow(
          icon: icon,
          title: title,
          subtitle: subtitle,
          trailing: Pill(tone: tone, label: value),
        );
    String onOff(bool v) => v ? l.nsInfoOn : l.nsInfoOff;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsGroup(title: l.nsInfoTitle, children: [
          row(LucideIcons.eyeOff, l.nsInfoHideMetadata, onOff(f.hideMetadata),
              subtitle: l.nsInfoHideMetadataHint,
              tone: f.hideMetadata ? Tone.success : Tone.muted),
          row(
              LucideIcons.refreshCw,
              l.nsInfoRotation,
              f.keyRotationDays > 0
                  ? l.nsInfoRotationEvery(f.keyRotationDays)
                  : l.nsInfoOff,
              tone: f.keyRotationDays > 0 ? Tone.success : Tone.muted),
          row(
              LucideIcons.keyRound,
              l.nsInfoEpoch,
              created == null
                  ? '$epoch'
                  : l.nsInfoEpochValue(
                      epoch, relativeTime(l, created.toLocal(), now))),
          row(LucideIcons.pin, l.nsInfoPinned,
              f.pinning ? l.nsInfoPinnedValue(f.maxPinned) : l.nsInfoOff),
          row(
              LucideIcons.upload,
              l.nsInfoResume,
              f.uploadResume ? l.nsInfoSupported : l.nsInfoUnsupported,
              tone: f.uploadResume ? Tone.success : Tone.muted),
          row(LucideIcons.shieldCheck, l.nsInfoSigning, onOff(f.signing),
              tone: f.signing ? Tone.success : Tone.muted),
          row(LucideIcons.type, l.nsInfoRich,
              f.richContent ? l.nsInfoOn : l.nsInfoRichOld,
              tone: f.richContent ? Tone.success : Tone.warning),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(l.nsInfoHint,
              style: context.texts.bodySm
                  .copyWith(fontSize: 12, color: context.colors.text3)),
        ),
      ],
    );
  }
}
