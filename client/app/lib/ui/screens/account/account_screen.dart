import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:oxwald_design/oxwald_design.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../ecosystem/buffer_account.dart';
import '../../../ecosystem/vault_preferences.dart';
import '../../../l10n/gen/app_localizations.dart';
import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/tokens.dart';
import '../../util/format.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_toast.dart';
import '../../widgets/app_logo.dart';
import '../namespace_settings/edit_text_dialog.dart';

String _error(AppLocalizations l, String code) => switch (code) {
  'pass_unavailable' => l.accountPassUnavailable,
  'passkey_unavailable' => l.accountPasskeyUnavailable,
  'totp_required' => l.accountTotp,
  'invalid_credentials' || 'invalid_totp' => l.accountInvalidCredentials,
  'access_denied' => l.accountDenied,
  'expired_token' => l.accountExpired,
  'device_revoked' => l.accountDeviceRevoked,
  _ => l.accountUnavailable,
};

class AccountLoginScreen extends ConsumerStatefulWidget {
  const AccountLoginScreen({super.key});

  @override
  ConsumerState<AccountLoginScreen> createState() => _AccountLoginScreenState();
}

class _AccountLoginScreenState extends ConsumerState<AccountLoginScreen> {
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _totp = TextEditingController();
  bool _withPassword = false;

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    _totp.dispose();
    super.dispose();
  }

  Future<void> _signIn(BufferAccount account) async {
    await account.signInPassword(_login.text, _password.text, _totp.text);
    if (!mounted) return;
    _totp.clear();
    if (!account.needsTotp) _password.clear();
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(bufferAccountProvider);
    final l = context.l10n;
    if (account == null) return const SizedBox.shrink();
    final qr = account.qr;
    final enabled = !account.busy && !account.restoring;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  const AppLogo(showName: true),
                  Text(
                    l.accountSignIn,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  if (account.error case final code?) ...[
                    Text(
                      _error(l, code),
                      style: TextStyle(color: context.oxColors.danger),
                    ),
                  ],
                  if (qr != null) ...[
                    Text(l.accountQrHelp),
                    Center(
                      child: QrImageView(
                        data: qr.url.toString(),
                        size: 210,
                        backgroundColor: Colors.white,
                      ),
                    ),
                    Center(
                      child: SelectableText(
                        qr.userCode,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    OxwaldButton(
                      label: l.cancel,
                      onPressed: account.cancelQr,
                      variant: OxwaldButtonVariant.outline,
                    ),
                  ] else ...[
                    if (account.busy || account.restoring)
                      const LinearProgressIndicator(),
                    if (account.awaitingBrowser)
                      OxwaldButton(
                        label: l.cancel,
                        onPressed: account.cancelQr,
                        variant: OxwaldButtonVariant.outline,
                      ),
                    OxwaldButton(
                      label: l.accountUsePass,
                      icon: Icons.login,
                      onPressed: enabled ? account.signInInstalled : null,
                    ),
                    if (_withPassword) ...[
                      OxwaldTextField(
                        label: l.accountIdentifier,
                        controller: _login,
                        enabled: enabled,
                        keyboardType: TextInputType.emailAddress,
                      ),
                      OxwaldTextField(
                        label: l.accountPassword,
                        controller: _password,
                        enabled: enabled,
                        obscureText: true,
                        onSubmitted: enabled ? (_) => _signIn(account) : null,
                      ),
                      if (account.needsTotp)
                        OxwaldTextField(
                          label: l.accountTotp,
                          controller: _totp,
                          enabled: enabled,
                          keyboardType: TextInputType.number,
                          onSubmitted: enabled ? (_) => _signIn(account) : null,
                        ),
                    ],
                    OxwaldButton(
                      label: l.accountUsePassword,
                      variant: OxwaldButtonVariant.outline,
                      icon: Icons.password,
                      onPressed: !enabled
                          ? null
                          : () {
                              if (_withPassword) {
                                _signIn(account);
                              } else {
                                setState(() => _withPassword = true);
                              }
                            },
                    ),
                    OxwaldButton(
                      label: l.accountUsePasskey,
                      variant: OxwaldButtonVariant.outline,
                      icon: Icons.key,
                      onPressed: enabled ? () => _passkey(account) : null,
                    ),
                    OxwaldButton(
                      label: l.accountUseQr,
                      variant: OxwaldButtonVariant.outline,
                      icon: Icons.qr_code,
                      onPressed: enabled ? account.signInQr : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _passkey(BufferAccount account) async {
    if (account.platform.browserPasskey) {
      await account.signInPasskey('');
      return;
    }
    final l = context.l10n;
    final identifier = await showEditTextDialog(
      context,
      title: l.accountUsePasskey,
      initial: _login.text,
      label: l.accountIdentifier,
      allowUnchanged: true,
    );
    if (!mounted || identifier == null || identifier.trim().isEmpty) return;
    await account.signInPasskey(identifier);
  }
}

class AccountSettingsSection extends ConsumerWidget {
  const AccountSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final account = ref.watch(bufferAccountProvider);
    final principal = account?.principal;
    if (account == null || principal == null) return const SizedBox.shrink();
    final settings = ref.watch(settingsProvider);
    final actions = ref.read(settingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l.accountTab, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        if (principal.displayName.isNotEmpty)
          Text(
            principal.displayName,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        if (principal.email.isNotEmpty) SelectableText(principal.email),
        const SizedBox(height: 16),
        const AccountSpaces(showCreation: false),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.add),
            label: Text(l.addNamespace),
            onPressed: () => context.push(Routes.add),
          ),
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l.accountNotifyClips),
          value: settings.notifyClips,
          onChanged: actions.setNotifyClips,
        ),
        if (principal.hasScope('vault:read') &&
            principal.hasScope('vault:write'))
          Align(
            alignment: Alignment.centerLeft,
            child: OxwaldButton(
              label: l.accountVault,
              variant: OxwaldButtonVariant.outline,
              onPressed: account.busy
                  ? null
                  : () => _vault(context, ref, account),
            ),
          ),
        const SizedBox(height: 16),
        if (account.error case final code?)
          Text(
            _error(l, code),
            style: TextStyle(color: context.oxColors.danger),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: OxwaldButton(
            label: l.accountSignOut,
            variant: OxwaldButtonVariant.dangerOutline,
            onPressed: account.busy ? null : account.signOut,
          ),
        ),
      ],
    );
  }

  Future<void> _vault(
    BuildContext context,
    WidgetRef ref,
    BufferAccount account,
  ) async {
    final userId = account.principal?.userId;
    if (userId == null) return;
    final l = context.l10n;
    final generated = await VaultPreferences.newRecoveryKey();
    if (!context.mounted) return;
    final key = await showEditTextDialog(
      context,
      title: l.accountVault,
      initial: generated,
      label: l.accountVaultKey,
      helper: l.accountVaultHelp,
      allowUnchanged: true,
    );
    if (!context.mounted ||
        key == null ||
        account.principal?.userId != userId) {
      return;
    }
    final settings = ref.read(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    try {
      final result = await account.vault.connect(
        userId,
        key,
        files: settings.notifyFiles,
        clips: settings.notifyClips,
      );
      if (context.mounted && account.principal?.userId == userId) {
        await notifier.update(
          (current) => current.copyWith(
            notifyFiles: result.files,
            notifyClips: result.clips,
          ),
        );
      }
    } on Exception {
      if (context.mounted) {
        showAppToast(context, l.accountVaultFailed, kind: ToastKind.error);
      }
    }
  }
}

class AccountSpaces extends ConsumerWidget {
  const AccountSpaces({super.key, this.showCreation = true});

  final bool showCreation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(bufferAccountProvider);
    final principal = account?.principal;
    if (account == null || principal == null) return const SizedBox.shrink();
    final l = context.l10n;
    final scopes = account.spaces;
    final active = ref.watch(activeNamespaceProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l.accountGroups, style: Theme.of(context).textTheme.titleMedium),
        for (final scope in scopes)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              scope.name.startsWith('personal-')
                  ? l.accountPersonal
                  : scope.label,
            ),
            subtitle: account.isHidden(scope.name)
                ? Text(l.accountHiddenSpace)
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (scope.id == active?.id) const Icon(Icons.check),
                if (!scope.name.startsWith('personal-'))
                  IconButton(
                    tooltip: account.isHidden(scope.name)
                        ? l.accountShowSpace
                        : l.accountHideSpace,
                    onPressed: account.busy
                        ? null
                        : () => account.setSpaceHidden(
                            scope,
                            !account.isHidden(scope.name),
                          ),
                    icon: Icon(
                      account.isHidden(scope.name)
                          ? Icons.visibility
                          : Icons.visibility_off,
                    ),
                  ),
              ],
            ),
            onTap: scope.id == active?.id || account.isHidden(scope.name)
                ? null
                : () async {
                    await ref.read(namespaceActionsProvider).switchTo(scope.id);
                    if (context.mounted) context.go(Routes.home);
                  },
          ),
        if (showCreation && principal.hasScope('groups:write'))
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!scopes.any((scope) => scope.name.startsWith('family-')))
                OxwaldButton(
                  label: l.accountCreateFamily,
                  variant: OxwaldButtonVariant.outline,
                  onPressed: account.busy
                      ? null
                      : () => _create(context, account, true),
                ),
              OxwaldButton(
                label: l.accountCreateTeam,
                variant: OxwaldButtonVariant.outline,
                onPressed: account.busy
                    ? null
                    : () => _create(context, account, false),
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _create(
    BuildContext context,
    BufferAccount account,
    bool family,
  ) async {
    final l = context.l10n;
    final title = family ? l.accountCreateFamily : l.accountCreateTeam;
    final name = await showEditTextDialog(
      context,
      title: title,
      initial: '',
      label: title,
    );
    if (context.mounted && name != null) {
      await account.createGroup(name, family: family);
    }
  }
}

class AddAccountSpaceScreen extends StatelessWidget {
  const AddAccountSpaceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final title = context.l10n.addNamespace;
    if (widthClassOf(MediaQuery.sizeOf(context).width) == WidthClass.compact) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: const SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(24),
            child: AccountSpaces(),
          ),
        ),
      );
    }
    return AppDialog(
      title: title,
      onClose: () => context.pop(),
      content: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .6),
          child: const SingleChildScrollView(child: AccountSpaces()),
        ),
      ],
    );
  }
}
