import 'package:buffer_app/state/providers.dart';
import 'package:buffer_app/ui/screens/add_namespace/add_namespace_screen.dart';
import 'package:buffer_app/ui/screens/tofu/tofu_dialog.dart';
import 'package:buffer_app/ui/theme/theme.dart';
import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/golden.dart';
import 'helpers.dart';

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 500));
}

void main() {
  goldenMatrix('s02_add_server', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(s02Filled));
  goldenMatrix('s02_add_server_checking', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(s02Filled.copyWith(checking: true)));
  goldenMatrix('s02_add_server_link', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(AddNamespaceState(
          serverInput: sampleLink,
          namespace: 'family',
          link: ConnectLink.tryParse(sampleLink),
          color: NamespaceColor.indigo)));
  goldenMatrix('s02_add_server_error', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(s02Filled.copyWith(
          error: AddError.unavailable, errorDetail: 'connection refused')));

  goldenMatrix(
      's03_tofu',
      () => OpenOnStart(
          open: TofuDialog.show,
          child: Builder(
              builder: (c) => c.isCompact
                  ? const AddNamespaceScreen()
                  : const SizedBox.expand())),
      overrides: () => addOverrides(
          s02Filled.copyWith(step: AddStep.tofu, check: sampleCheck)),
      setup: _settle);

  goldenMatrix('s04_add_password', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(s04State));
  goldenMatrix('s04a_add_deriving', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(
          s04State.copyWith(loggingIn: true, phase: LoginPhase.derivingKey)));
  goldenMatrix('s04b_add_error', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(s04State.copyWith(error: AddError.auth)));
  goldenMatrix('s04b_add_rate_limit', () => const AddNamespaceScreen(),
      overrides: () => addOverrides(
          s04State.copyWith(error: AddError.rateLimited, retryAfter: 42)));
}
