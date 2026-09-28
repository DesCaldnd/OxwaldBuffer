import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../routes.dart';
import '../../theme/theme.dart';
import '../../util/format.dart';
import '../../widgets/app_button.dart';
import '../../widgets/icon_btn.dart';
import '../../widgets/step_indicator.dart';
import '../tofu/tofu_dialog.dart';
import 'countdown.dart';
import 'password_step.dart';
import 'server_step.dart';

/// S02–S04 add-namespace flow: full page with a back button on compact,
/// 480 px dialog card on medium/expanded (the route is a `DialogPage`).
/// S03 is opened as [TofuDialog] when the controller reaches `tofu`.
class AddNamespaceScreen extends ConsumerStatefulWidget {
  const AddNamespaceScreen({super.key});

  @override
  ConsumerState<AddNamespaceScreen> createState() => _AddNamespaceScreenState();
}

class _AddNamespaceScreenState extends ConsumerState<AddNamespaceScreen> {
  late final AddForm _form = AddForm(ref.read(addNamespaceProvider));

  AddNamespaceController get _ctl => ref.read(addNamespaceProvider.notifier);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _takePendingLink());
  }

  /// Deep link opened while / before this screen is shown.
  void _takePendingLink() {
    if (!mounted) return;
    final raw = ref.read(pendingConnectLinkProvider);
    if (raw == null) return;
    ref.read(pendingConnectLinkProvider.notifier).state = null;
    if (_ctl.openLink(raw)) _form.server.text = raw;
  }

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  void _back() {
    final s = ref.read(addNamespaceProvider);
    if (s.step == AddStep.password && !s.loggingIn) {
      _ctl.back();
    } else {
      _close();
    }
  }

  Future<void> _openTofu() async {
    final trusted = await TofuDialog.show(context);
    if (!mounted) return;
    if (trusted != true && ref.read(addNamespaceProvider).step == AddStep.tofu) {
      _ctl.back();
    }
  }

  Future<void> _submitPassword() async {
    final ok = await _ctl.submitPassword(_form.password.text);
    if (ok && mounted) GoRouter.maybeOf(context)?.go(Routes.home);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(addNamespaceProvider.select((s) => s.step), (prev, next) {
      if (next == AddStep.tofu && prev != AddStep.tofu) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openTofu();
        });
      }
      if (next == AddStep.server) _form.password.clear();
    });
    ref.listen(pendingConnectLinkProvider, (_, raw) {
      if (raw != null) _takePendingLink();
    });
    ref.listen(addNamespaceProvider.select((s) => s.namespace), (_, n) {
      if (_form.namespace.text.trim() != n) _form.namespace.text = n;
    });
    final s = ref.watch(addNamespaceProvider);
    final l = context.l10n;
    final compact = context.isCompact;
    final passwordStep = s.step == AddStep.password || s.step == AddStep.done;
    final fields = passwordStep
        ? passwordFields(context, s, _form, _ctl, _submitPassword)
        : serverFields(context, s, _form, _ctl);
    final size = compact ? AppButtonSize.full : AppButtonSize.regular;

    final Widget primary = passwordStep
        ? Countdown(
            seconds: s.error == AddError.rateLimited ? s.retryAfter : null,
            builder: (_, left) => AppButton(
                  key: const ValueKey('add-submit'),
                  size: size,
                  loading: s.loggingIn,
                  label: s.loggingIn
                      ? l.phaseLoggingIn
                      : (left > 0
                          ? l.loginWithCountdown(formatCountdown(left))
                          : l.login),
                  onPressed: left > 0 ? null : _submitPassword,
                ))
        : AppButton(
            key: const ValueKey('add-submit'),
            size: size,
            loading: s.checking,
            label: s.checking
                ? l.checkingServer
                : (s.error == AddError.unavailable ? l.retry : l.next),
            onPressed: _ctl.submitServer,
          );

    final steps = StepIndicator(
        labels: [l.stepServer, l.stepPassword], current: s.stepNumber);
    return compact
        ? _CompactFrame(
            title: l.newNamespace,
            onBack: _back,
            primary: primary,
            children: [steps, ...fields])
        : _DialogFrame(
            title: l.newNamespace,
            onClose: _close,
            actions: [
              AppButton(
                  label: passwordStep ? l.back : l.cancel,
                  variant: AppButtonVariant.outline,
                  onPressed: s.loggingIn ? null : (passwordStep ? _ctl.back : _close)),
              primary,
            ],
            children: [steps, ...fields],
          );
  }
}

/// Compact: app bar with back, scrolling form, full-width button at the
/// bottom (thumb zone).
class _CompactFrame extends StatelessWidget {
  const _CompactFrame(
      {required this.title,
      required this.onBack,
      required this.primary,
      required this.children});

  final String title;
  final VoidCallback onBack;
  final Widget primary;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(children: [
          SizedBox(
            height: 56,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(spacing: 2, children: [
                IconButton(
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                    onPressed: onBack,
                    icon: Icon(LucideIcons.arrowLeft, size: 24, color: c.text)),
                Expanded(
                    child: Text(title,
                        style: context.texts.title
                            .copyWith(fontSize: 17, height: 22 / 17))),
              ]),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 18,
                  children: children),
            ),
          ),
          Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              child: primary),
        ]),
      ),
    );
  }
}

/// Medium/expanded: 480 px dialog card with title, `x` and buttons right.
class _DialogFrame extends StatelessWidget {
  const _DialogFrame(
      {required this.title,
      required this.onClose,
      required this.children,
      required this.actions});

  final String title;
  final VoidCallback onClose;
  final List<Widget> children, actions;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      backgroundColor: c.surface,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.lg),
          side: dark ? BorderSide(color: c.border) : BorderSide.none),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Row(children: [
                Expanded(child: Text(title, style: context.texts.title)),
                IconBtn(
                    icon: LucideIcons.x,
                    iconSize: 20,
                    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                    onPressed: onClose),
              ]),
              ...children,
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    spacing: 10,
                    children: actions),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
