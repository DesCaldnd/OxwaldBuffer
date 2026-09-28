import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/clip_text.dart';
import '../../util/format.dart';
import '../../widgets/app_badge.dart';
import '../../widgets/app_banner.dart';
import '../../widgets/app_button.dart';
import '../../widgets/app_dialog.dart';
import '../../widgets/app_spinner.dart';
import '../../widgets/checkerboard_frame.dart';
import '../../widgets/clip_marks.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/icon_btn.dart';
import '../../widgets/rich_clip_text.dart';
import '../../widgets/text_action_chips.dart';
import '../history/history_item_actions.dart';

/// S09 — clip view: full page on compact, 720 px dialog otherwise. Text is
/// selectable and scrollable; images zoom (pinch / wheel) on a checkerboard.
/// Actions: Скопировать, Сохранить (images), Удалить у всех (confirm).
/// Text clips: action chips (links, phones, codes) under the text; HTML /
/// Markdown clips render by default with «Оформление | Исходник» on top
/// (Markdown-looking plain text: same switch, source first).
///
/// Contract v1.2: secret clips are blurred until tapped (no save, no
/// chips) and the view closes when they expire; «Закрепить / Открепить»;
/// signature badge and an invalid-signature warning banner.
class ClipViewScreen extends ConsumerStatefulWidget {
  const ClipViewScreen({super.key, required this.clipId});

  /// History item id from the route.
  final String clipId;

  @override
  ConsumerState<ClipViewScreen> createState() => _ClipViewScreenState();
}

class _ClipViewScreenState extends ConsumerState<ClipViewScreen> {
  final _zoom = TransformationController();

  /// «Оформление | Исходник» choice (null = the format's default).
  RichTextMode? _mode;

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  void _toggleZoom() {
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.01;
    _zoom.value = zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()..scaleByDouble(2, 2, 1, 1));
  }

  Future<void> _delete(HistoryItem item) async {
    if (await deleteHistoryItem(context, ref, item) && mounted) _close();
  }

  Future<void> _more(HistoryItem item) async {
    final l = context.l10n;
    final pin = pinEntryOf(l, item, ref.read(featuresProvider));
    final a = await showAppSheet<int>(context,
        builder: (ctx) => AppSheet(children: [
              if (pin != null)
                SheetAction(
                    icon: pin.$1,
                    label: pin.$2,
                    onTap: () => Navigator.of(ctx).pop(2)),
              SheetAction(
                  icon: LucideIcons.upload,
                  label: l.historyMakeCurrent,
                  onTap: () => Navigator.of(ctx).pop(0)),
              SheetAction(
                  icon: LucideIcons.trash2,
                  label: l.historyDeleteAll,
                  danger: true,
                  onTap: () => Navigator.of(ctx).pop(1)),
            ]));
    if (!mounted) return;
    switch (a) {
      case 0:
        await makeHistoryItemCurrent(context, ref, item);
      case 1:
        await _delete(item);
      case 2:
        await toggleHistoryItemPin(context, ref, item);
    }
  }

  /// A secret clip was shown and is gone (expired): close the view.
  var _wasSecret = false;

  @override
  Widget build(BuildContext context) {
    final item = ref
        .watch(historyProvider)
        .where((h) => h.id == widget.clipId)
        .firstOrNull;
    final compact = context.isCompact;
    if (item == null) {
      if (_wasSecret) {
        _wasSecret = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _close();
        });
      }
      return _missing(compact);
    }
    _wasSecret = item.isSensitive;
    return compact ? _page(item) : _dialog(item);
  }

  // ---------------------------------------------------------------- parts

  bool _ready(HistoryItem item) =>
      item.payload != null && item.status != ClipItemStatus.decryptFailed;

  Widget _missing(bool compact) {
    final l = context.l10n;
    final body = EmptyState(icon: LucideIcons.fileX, title: l.s09NotFound);
    if (compact) {
      return Scaffold(
        appBar: AppBar(
            leading: BackButton(onPressed: _close),
            backgroundColor: context.colors.bg),
        body: Center(child: body),
      );
    }
    return Dialog(
      backgroundColor: context.colors.surface,
      child: SizedBox(
        width: 440,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            body,
            const SizedBox(height: 16),
            AppButton(
                label: l.close,
                variant: AppButtonVariant.outline,
                onPressed: _close),
          ]),
        ),
      ),
    );
  }

  Widget _image(HistoryItem item, {Color? error}) {
    final c = context.colors;
    return InteractiveViewer(
      transformationController: _zoom,
      minScale: 1,
      maxScale: 8,
      child: SizedBox.expand(
        child: Image.memory(item.payload!.bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            semanticLabel: clipPreview(context.l10n, item),
            errorBuilder: (_, _, _) => Icon(LucideIcons.imageOff,
                size: 32, color: error ?? c.text3)),
      ),
    );
  }

  TextPresentation _presentation(HistoryItem item) => isImageItem(item)
      ? TextPresentation.plain
      : presentationOf(clipMime(item), item.payload?.text ?? '');

  RichTextMode _modeOf(HistoryItem item) =>
      _mode ?? initialRichMode(_presentation(item));

  Widget _text(HistoryItem item, {required double fontSize}) {
    final text = item.payload?.text ?? '';
    final p = _presentation(item);
    if (p.canRender && _modeOf(item) == RichTextMode.rendered) {
      return SelectionArea(
          child: RenderedClipText(
              text: text, format: p.format, fontSize: fontSize));
    }
    final code = looksLikeCode(text);
    final t = context.texts;
    return SelectableText(text,
        style: code
            ? t.mono.copyWith(fontSize: fontSize - 2, height: 1.55)
            : t.body.copyWith(fontSize: fontSize, height: 23 / 15));
  }

  /// Segmented «Оформление | Исходник» (rich / Markdown-looking clips).
  Widget? _modeToggle(HistoryItem item) {
    if (!_ready(item) || !_presentation(item).canRender || item.isSensitive) {
      return null;
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: RichModeToggle(
          mode: _modeOf(item),
          onChanged: (m) => setState(() => _mode = m)),
    );
  }

  /// Link / phone / code chips of a ready text clip (none for secrets).
  Widget? _chips(HistoryItem item) {
    if (!_ready(item) || isImageItem(item) || item.isSensitive) return null;
    final text = clipPlainText(item);
    if (text == null || cachedTextActions(text).isEmpty) return null;
    return TextActionChips(text: text);
  }

  Widget _unavailable(HistoryItem item) {
    final c = context.colors;
    if (item.status == ClipItemStatus.decryptFailed) {
      return Row(spacing: 10, children: [
        Icon(LucideIcons.triangleAlert, size: 20, color: c.danger),
        Expanded(
            child: Text(context.l10n.errorDecrypt,
                style: context.texts.body.copyWith(color: c.danger))),
      ]);
    }
    return const Center(child: AppSpinner(size: 24));
  }

  /// Blurs [content] of a secret clip until tapped.
  Widget _secret(HistoryItem item, Widget content) => item.isSensitive
      ? SecretReveal(key: ValueKey('secret-${item.id}'), child: content)
      : content;

  /// Pin / secret / signature marks next to the title.
  List<Widget> _marks(HistoryItem item, DateTime now) {
    final v12 = ref.watch(featuresProvider.select((f) => f.v12));
    final sig = v12 ? item.signature : null;
    return [
      if (item.pinned) const PinnedMark(size: 16),
      if (item.isSensitive)
        SecretBadge(left: item.expiresAt?.difference(now), small: false),
      ?(sig == null ? null : SignatureBadge(sig)),
    ];
  }

  /// Warning banner of a clip whose signature is invalid.
  Widget? _sigBanner(HistoryItem item) {
    if (item.signature != SignatureStatus.invalid ||
        !ref.watch(featuresProvider.select((f) => f.v12))) {
      return null;
    }
    final l = context.l10n;
    return AppBanner(
        tone: BannerTone.danger,
        icon: LucideIcons.shieldAlert,
        title: l.bannerSigInvalid,
        text: l.bannerSigInvalidHint);
  }

  Widget _meta(List<(String, String)> rows) {
    final c = context.colors;
    final t = context.texts.body.copyWith(fontSize: 13, height: 18 / 13);
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
      children: [
        for (final r in rows)
          TableRow(children: [
            Padding(
              padding: const EdgeInsets.only(right: 16, bottom: 8),
              child: Text(r.$1, style: t.copyWith(color: c.text3)),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(r.$2, style: t.copyWith(color: c.text)),
            ),
          ]),
      ],
    );
  }

  // --------------------------------------------------------------- dialog

  Widget _dialog(HistoryItem item) {
    final c = context.colors;
    final l = context.l10n;
    final now = ref.watch(clockProvider)();
    final image = isImageItem(item);
    final ready = _ready(item);
    final toggle = _modeToggle(item);
    final chips = _chips(item);
    final banner = _sigBanner(item);
    final pin = pinEntryOf(l, item, ref.watch(featuresProvider));

    final Widget content;
    if (!ready) {
      content = SizedBox(height: 120, child: Center(child: _unavailable(item)));
    } else if (image) {
      content = _secret(
          item, CheckerboardFrame(height: 360, child: _image(item)));
    } else {
      content = _secret(item, Container(
        constraints: const BoxConstraints(maxHeight: 360),
        decoration: BoxDecoration(
            color: c.surface2, borderRadius: BorderRadius.circular(10)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
              width: double.infinity, child: _text(item, fontSize: 15)),
        ),
      ));
    }

    return Dialog(
      backgroundColor: c.surface,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              Row(spacing: 10, children: [
                AppBadge(clipKindLabel(l, item),
                    icon: image ? LucideIcons.image : LucideIcons.type),
                Expanded(
                  child: Text(
                      '${item.senderName} · ${clipWhen(l, item.time, now).toLowerCase()}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.texts.titleSm.copyWith(fontSize: 17)),
                ),
                ..._marks(item, now),
                if (image && ready)
                  IconBtn(
                      icon: LucideIcons.zoomIn,
                      tooltip: l.s09Zoom,
                      size: 36,
                      iconSize: 20,
                      onPressed: _toggleZoom),
                IconBtn(
                    icon: LucideIcons.x,
                    tooltip: l.close,
                    size: 36,
                    iconSize: 20,
                    onPressed: _close),
              ]),
              ?banner,
              ?toggle,
              content,
              ?chips,
              _meta([
                (l.metaSize, clipSizeLine(l, item)),
                (l.metaEncryption, l.metaEncryptionValue(item.epoch)),
              ]),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 10,
                runSpacing: 10,
                children: [
                  AppButton(
                      label: l.historyDeleteAll,
                      icon: LucideIcons.trash2,
                      variant: AppButtonVariant.dangerOutline,
                      onPressed: () => _delete(item)),
                  if (pin != null)
                    AppButton(
                        label: pin.$2,
                        icon: pin.$1,
                        variant: AppButtonVariant.outline,
                        onPressed: () =>
                            toggleHistoryItemPin(context, ref, item)),
                  if (image && ready && !item.isSensitive)
                    AppButton(
                        label: l.save,
                        icon: LucideIcons.save,
                        variant: AppButtonVariant.outline,
                        onPressed: () => saveHistoryImage(context, ref, item)),
                  AppButton(
                      label: l.actionPull,
                      icon: LucideIcons.download,
                      onPressed: ready
                          ? () => copyHistoryItem(context, ref, item)
                          : null),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- page

  Widget _page(HistoryItem item) {
    final ready = _ready(item);
    if (isImageItem(item) && ready) return _imagePage(item);
    final c = context.colors;
    final l = context.l10n;
    final now = ref.watch(clockProvider)();
    final toggle = _modeToggle(item);
    final chips = _chips(item);
    final banner = _sigBanner(item);
    final marks = _marks(item, now);
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _TopBar(
            title: isImageItem(item) ? l.clipImage : l.clipText,
            color: c.text,
            onBack: _close,
            onMore: () => _more(item),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  _meta([
                    (l.metaFrom, item.senderName),
                    (l.metaWhen, clipWhen(l, item.time, now)),
                    (l.metaSize, clipSizeLine(l, item)),
                    (l.metaEncryption, l.metaEncryptionValue(item.epoch)),
                  ]),
                  if (marks.isNotEmpty)
                    Wrap(spacing: 8, runSpacing: 6, children: marks),
                  ?banner,
                  ?toggle,
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(color: c.border),
                        boxShadow: c.e1,
                      ),
                      child: ready
                          ? SingleChildScrollView(
                              padding: const EdgeInsets.all(16),
                              child: SizedBox(
                                  width: double.infinity,
                                  child: _secret(
                                      item, _text(item, fontSize: 15))),
                            )
                          : Padding(
                              padding: const EdgeInsets.all(16),
                              child: _unavailable(item)),
                    ),
                  ),
                  ?chips,
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Row(spacing: 10, children: [
              SizedBox(
                width: 56,
                height: 50,
                child: Tooltip(
                  message: l.historyDeleteAll,
                  child: OutlinedButton(
                    onPressed: () => _delete(item),
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.zero,
                      foregroundColor: c.text2,
                      side: BorderSide(color: c.border),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Radii.md)),
                    ),
                    child: Icon(LucideIcons.trash2,
                        size: 18,
                        semanticLabel: l.historyDeleteAll),
                  ),
                ),
              ),
              Expanded(
                child: AppButton(
                    label: l.actionPull,
                    icon: LucideIcons.download,
                    size: AppButtonSize.full,
                    onPressed: ready
                        ? () => copyHistoryItem(context, ref, item)
                        : null),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _imagePage(HistoryItem item) {
    final l = context.l10n;
    final now = ref.watch(clockProvider)();
    const fg = Colors.white;
    final caption = [
      item.senderName,
      clockTime(item.time),
      clipSizeLine(l, item),
    ];
    if (dayGroupOf(item.time, now) != DayGroup.today) {
      caption[1] = clipWhen(l, item.time, now);
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _TopBar(
            title: l.clipImage,
            color: fg,
            onBack: _close,
            onMore: () => _more(item),
          ),
          Expanded(
              child: item.isSensitive
                  ? _secret(item, SizedBox.expand(child: _image(item, error: fg)))
                  : _image(item, error: fg)),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(caption.join(' · '),
                textAlign: TextAlign.center,
                style: context.texts.bodySm
                    .copyWith(fontSize: 12, color: const Color(0xFFAAAAAA))),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Row(spacing: 10, children: [
              if (!item.isSensitive)
              SizedBox(
                width: 56,
                height: 50,
                child: Tooltip(
                  message: l.historySaveImage,
                  child: FilledButton(
                    onPressed: () => saveHistoryImage(context, ref, item),
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      backgroundColor: const Color(0xFF222222),
                      foregroundColor: fg,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Radii.md)),
                    ),
                    child: Icon(LucideIcons.save,
                        size: 18, semanticLabel: l.historySaveImage),
                  ),
                ),
              ),
              Expanded(
                child: AppButton(
                    label: l.actionPull,
                    icon: LucideIcons.download,
                    size: AppButtonSize.full,
                    onPressed: () => copyHistoryItem(context, ref, item)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// `.mback`: back arrow, title, «…».
class _TopBar extends StatelessWidget {
  const _TopBar(
      {required this.title,
      required this.color,
      required this.onBack,
      required this.onMore});

  final String title;
  final Color color;
  final VoidCallback onBack, onMore;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(spacing: 2, children: [
          IconButton(
              onPressed: onBack,
              tooltip: MaterialLocalizations.of(context).backButtonTooltip,
              icon: Icon(LucideIcons.arrowLeft, size: 24, color: color)),
          Expanded(
            child: Text(title,
                style: context.texts.titleSm
                    .copyWith(fontSize: 17, color: color)),
          ),
          IconButton(
              onPressed: onMore,
              tooltip: l.more,
              icon: Icon(LucideIcons.ellipsisVertical, size: 22, color: color)),
        ]),
      ),
    );
  }
}
