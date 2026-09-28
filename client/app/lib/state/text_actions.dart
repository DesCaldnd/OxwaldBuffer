import 'package:buffer_core/buffer_core.dart' show ClipPayload;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/url_opener.dart';
import '../text/html_text.dart';
import '../text/text_actions.dart';
import 'action_result.dart';
import 'core_providers.dart';

export '../platform/url_opener.dart';
export '../text/text_actions.dart';

/// Link / `tel:` opener (override in tests with [RecordingUrlOpener]).
final urlOpenerProvider =
    Provider<UrlOpener>((ref) => const LauncherUrlOpener());

/// Runs text action chips (links, phones, codes) and link taps in rendered
/// rich text. Never throws; returns an [ActionResult] for the toast
/// (a successful open is [ActionMessage.opened], shown without a toast).
class TextActionRunner {
  TextActionRunner(this._ref);
  final Ref _ref;

  /// Opens [uri] if its scheme is http(s) / mailto / tel.
  Future<ActionResult> open(Uri uri) async {
    if (!isSafeLink(uri.toString())) {
      return const ActionResult.fail(ActionMessage.openFailed);
    }
    final ok = await _ref.read(urlOpenerProvider).open(uri);
    return ok
        ? const ActionResult(ActionMessage.opened)
        : const ActionResult.fail(ActionMessage.openFailed);
  }

  /// Opens a link from rendered HTML / Markdown ([href] as written).
  Future<ActionResult> openHref(String href) async {
    final uri = Uri.tryParse(href.trim());
    if (uri == null) return const ActionResult.fail(ActionMessage.openFailed);
    return open(uri);
  }

  /// «Открыть ссылку» / «Позвонить» / «Скопировать код».
  Future<ActionResult> primary(TextAction a) => switch (a.kind) {
        TextActionKind.url => open(Uri.parse(a.value)),
        TextActionKind.phone => open(a.telUri!),
        TextActionKind.code => copy(a),
      };

  /// «Скопировать код» / «Скопировать номер»: puts only the value into the
  /// system clipboard. The value is remembered as own content so desktop
  /// auto-send does not share it as a new clip.
  Future<ActionResult> copy(TextAction a) async {
    final ok = a.kind == TextActionKind.code
        ? ActionMessage.codeCopied
        : ActionMessage.numberCopied;
    try {
      final p = ClipPayload.text(a.value);
      await _ref.read(bufferClientProvider).rememberContent(p.bytes);
      await _ref.read(platformServicesProvider).clipboard.write(p);
      return ActionResult(ok);
    } on Object catch (e) {
      return failureOf(e);
    }
  }
}

final textActionRunnerProvider =
    Provider<TextActionRunner>((ref) => TextActionRunner(ref));
