import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_banner.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/color_dots.dart';

/// Text controllers of the add-namespace form (kept by the screen).
class AddForm {
  AddForm(AddNamespaceState s)
      : server = TextEditingController(text: s.serverInput),
        namespace = TextEditingController(text: s.namespace),
        label = TextEditingController(text: s.label),
        device = TextEditingController(text: s.deviceName),
        password = TextEditingController();

  final TextEditingController server, namespace, label, device, password;

  void dispose() {
    for (final c in [server, namespace, label, device, password]) {
      c.dispose();
    }
  }
}

/// Banner for errors that do not belong to a single field (S02 / S04).
Widget? addErrorBanner(AppLocalizations l, AddNamespaceState s) {
  final detail = s.errorDetail;
  return switch (s.error) {
    AddError.unavailable when s.step == AddStep.server => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.server,
        title: l.errorServerUnavailable,
        text: l.errorServerUnavailableHint),
    AddError.unavailable => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.server,
        title: l.errorServerUnavailable,
        text: detail),
    AddError.protocol => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.triangleAlert,
        title: l.errorProtocol),
    AddError.certChanged => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.shieldAlert,
        title: '${l.errorCertChanged}.',
        text: l.errorCertChangedHint),
    AddError.duplicate => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.triangleAlert,
        title: l.errorDuplicate),
    AddError.weakParams => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.shieldAlert,
        title: l.errorWeakParams,
        text: l.errorWeakParamsHint),
    AddError.tooManyDevices => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.monitorSmartphone,
        title: l.errorTooManyDevices),
    AddError.generic => AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.triangleAlert,
        title: l.errorGeneric,
        text: detail),
    _ => null,
  };
}

/// S02 — step 1 «Сервер»: server / link, namespace, label, color.
List<Widget> serverFields(BuildContext context, AddNamespaceState s,
    AddForm form, AddNamespaceController ctl) {
  final l = context.l10n;
  final c = context.colors;
  final banner = addErrorBanner(l, s);
  final pinned = s.linkPinned;
  return [
    ?banner,
    AppTextField(
      key: const ValueKey('add-server'),
      label: l.fieldServer,
      controller: form.server,
      hint: 'clip.example.com:7443',
      mono: true,
      enabled: !s.checking,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.next,
      error: switch (s.error) {
        AddError.invalidAddress => l.errorInvalidAddress,
        AddError.unavailable => s.errorDetail,
        _ => null,
      },
      helper: pinned ? l.linkPinned : l.fieldServerHint,
      helperIcon: pinned ? LucideIcons.shieldCheck : null,
      helperSuccess: pinned,
      suffix: pinned || s.link != null
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Icon(LucideIcons.fingerprint, size: 16, color: c.text3)),
      onChanged: ctl.setServerInput,
    ),
    AppTextField(
      key: const ValueKey('add-namespace'),
      label: l.fieldNamespace,
      controller: form.namespace,
      hint: 'family',
      mono: true,
      enabled: !s.checking,
      textInputAction: TextInputAction.next,
      error: s.error == AddError.invalidNamespace ? l.errorInvalidNamespace : null,
      helper: s.link != null ? null : l.fieldNamespaceHint,
      onChanged: ctl.setNamespace,
    ),
    AppTextField(
      key: const ValueKey('add-label'),
      label: l.fieldLabel,
      optionalLabel: l.optional,
      controller: form.label,
      hint: s.namespace,
      enabled: !s.checking,
      onChanged: ctl.setLabel,
      onSubmitted: (_) => ctl.submitServer(),
    ),
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(l.fieldColor,
            style: context.texts.bodySm.copyWith(fontWeight: FontWeight.w500)),
        Padding(
          padding: const EdgeInsets.all(4),
          child: ColorDots(
              value: s.effectiveColor,
              onChanged: s.checking ? null : ctl.setColor),
        ),
      ],
    ),
  ];
}
