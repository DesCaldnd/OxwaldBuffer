import 'package:buffer_app/state/providers.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../support/fakes.dart';

/// Add-namespace controller starting from a fixed state (goldens).
class PresetAddController extends AddNamespaceController {
  PresetAddController(this.initial);
  final AddNamespaceState initial;
  @override
  AddNamespaceState build() => initial;
}

/// Relogin notifier starting from a fixed state (goldens).
class PresetRelogin extends ReloginNotifier {
  PresetRelogin(this.initial);
  final LoginFormState initial;
  @override
  LoginFormState build() => initial;
}

final sampleCheck = ServerCheck(
    address: const ServerAddress('clip.home.lan', 7443),
    namespace: 'family',
    certSha256Hex: sampleCertHex,
    needsTrust: true,
    pinnedFromLink: false);

final sampleLink = 'buffer://clip.home.lan:7443/family#fp=${sampleCertHex.toUpperCase()}';

/// S02 filled like the mockup.
const s02Filled = AddNamespaceState(
    serverInput: 'clip.home.lan:7443',
    namespace: 'family',
    label: 'Семья',
    color: NamespaceColor.indigo,
    deviceName: 'MacBook Pro Ивана');

/// S04 (after TOFU).
final s04State = AddNamespaceState(
    step: AddStep.password,
    serverInput: 'clip.home.lan:7443',
    namespace: 'family',
    label: 'Семья',
    color: NamespaceColor.indigo,
    deviceName: 'MacBook Pro Ивана',
    check: sampleCheck);

List<Override> addOverrides(AddNamespaceState s, {FakeBufferClient? client}) => [
      ...fakeOverrides(client: client),
      addNamespaceProvider.overrideWith(() => PresetAddController(s)),
    ];

List<Override> reloginOverrides(LoginFormState s, {ClientState? state}) => [
      ...fakeOverrides(state: state ?? Samples.sessionExpired()),
      reloginProvider.overrideWith(() => PresetRelogin(s)),
    ];

/// Shows [child] and calls [open] once after the first frame (dialogs,
/// sheets, popovers opened by `show(context)`).
class OpenOnStart extends StatefulWidget {
  const OpenOnStart({super.key, required this.open, this.child});
  final Future<void> Function(BuildContext context) open;
  final Widget? child;

  @override
  State<OpenOnStart> createState() => _OpenOnStartState();
}

class _OpenOnStartState extends State<OpenOnStart> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.open(context);
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.child ?? const SizedBox.expand();
}
