import 'package:buffer_core/buffer_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../l10n/gen/app_localizations.dart';
import '../../../state/providers.dart';
import '../../theme/theme.dart';
import '../../util/action_text.dart';
import '../../util/clip_text.dart';
import '../../util/format.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/history_tile.dart';
import '../../widgets/icon_btn.dart';
import '../../widgets/text_action_chips.dart';
import 'history_item_actions.dart';

/// Where the history is shown.
enum HistoryLayout {
  /// Phone tab: big title, always-visible copy button, long-press sheet.
  compact,

  /// Separate page on medium / expanded (hover actions, «…» popup).
  page,

  /// 320 px right panel of the expanded home.
  panel,
}

/// Local search over decrypted text (and image labels); secret clips are
/// matched by their label only, never by content.
bool historyMatches(AppLocalizations l, HistoryItem item, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final text = item.isSensitive
      ? clipPreview(l, item)
      : (item.payload?.text ?? clipPreview(l, item));
  return text.toLowerCase().contains(q) ||
      item.senderName.toLowerCase().contains(q);
}

/// S08 body: title + counter, search field, «Закреплённые» section
/// (contract v1.2 pinned clips, newest pin first), then the list grouped by
/// «Сегодня / Вчера / Ранее», empty / no-match states.
class HistoryView extends ConsumerStatefulWidget {
  const HistoryView({super.key, required this.layout});

  final HistoryLayout layout;

  @override
  ConsumerState<HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends ConsumerState<HistoryView> {
  final _search = TextEditingController();
  var _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final layout = widget.layout;
    final compact = layout == HistoryLayout.compact;
    final panel = layout == HistoryLayout.panel;
    final all = ref.watch(historyProvider);
    final current = ref.watch(currentClipProvider);
    final now = ref.watch(clockProvider)();
    final ns = ref.watch(activeNamespaceProvider)?.label ?? '';
    final items = [
      for (final h in all)
        if (historyMatches(l, h, _query)) h
    ];

    final header = Padding(
      padding: panel
          ? const EdgeInsets.fromLTRB(18, 18, 18, 10)
          : EdgeInsets.fromLTRB(compact ? 20 : 28, compact ? 12 : 22,
              compact ? 20 : 28, 12),
      child: Row(children: [
        Expanded(
          child: Text(l.historyTitle,
              style: panel
                  ? t.titleSm.copyWith(fontSize: 16)
                  : t.title.copyWith(
                      fontSize: compact ? 22 : 20,
                      fontWeight: compact ? FontWeight.w700 : null)),
        ),
        if (all.isNotEmpty)
          Text(l.historyCount(all.length),
              style: t.bodySm.copyWith(
                  fontSize: panel ? 12 : 13,
                  fontWeight: panel ? null : FontWeight.w500,
                  color: c.text3)),
      ]),
    );

    final search = Padding(
      padding: panel
          ? const EdgeInsets.fromLTRB(14, 0, 14, 8)
          : EdgeInsets.fromLTRB(compact ? 16 : 22, 0, compact ? 16 : 22, 4),
      child: _SearchField(
        controller: _search,
        hint: panel || !compact ? l.historySearch : l.historySearchShort,
        height: panel ? 36 : 40,
        onChanged: (v) => setState(() => _query = v),
      ),
    );

    final Widget body;
    if (all.isEmpty) {
      body = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: EmptyState(
              icon: LucideIcons.history,
              title: l.historyEmpty,
              body: l.historyEmptyHint(ns)),
        ),
      );
    } else if (items.isEmpty) {
      body = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: EmptyState(
              icon: LucideIcons.searchX, title: l.historyNoMatches),
        ),
      );
    } else {
      final rows = <Widget>[];
      final pinned = [
        for (final h in items)
          if (h.pinned) h
      ]..sort((a, b) => (b.pinnedAt ?? b.time).compareTo(a.pinnedAt ?? a.time));
      if (pinned.isNotEmpty) {
        rows.add(_GroupCaption(l.historyPinned,
            left: compact ? 20 : 18, icon: LucideIcons.pin));
        for (final item in pinned) {
          rows.add(_Tile(
              item: item, current: item.id == current?.id, compact: compact));
        }
      }
      DayGroup? group;
      for (final item in items) {
        if (item.pinned) continue;
        final g = dayGroupOf(item.time, now);
        if (g != group) {
          group = g;
          rows.add(_GroupCaption(
            switch (g) {
              DayGroup.today => l.historyToday,
              DayGroup.yesterday => l.historyYesterday,
              DayGroup.earlier => l.historyEarlier,
            },
            left: compact ? 20 : 18,
          ));
        }
        rows.add(_Tile(
            item: item, current: item.id == current?.id, compact: compact));
      }
      body = ListView(
          padding: const EdgeInsets.only(bottom: 16), children: rows);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      header,
      if (all.isNotEmpty) search,
      Expanded(child: body),
    ]);
  }
}

class _GroupCaption extends StatelessWidget {
  const _GroupCaption(this.text, {required this.left, this.icon});
  final String text;
  final double left;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final label = Text(text.toUpperCase(),
        style: context.texts.caption.copyWith(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: .66,
            color: context.colors.text3));
    return Semantics(
      header: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(left, 12, 18, 4),
        child: icon == null
            ? label
            : Row(spacing: 5, children: [
                Icon(icon, size: 12, color: context.colors.text3),
                label,
              ]),
      ),
    );
  }
}

class _Tile extends ConsumerWidget {
  const _Tile(
      {required this.item, required this.current, required this.compact});

  final HistoryItem item;
  final bool current, compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usable = item.status != ClipItemStatus.decryptFailed &&
        item.status != ClipItemStatus.encrypted;
    final p = ref.watch(platformServicesProvider);
    final showSig =
        ref.watch(featuresProvider.select((f) => f.showSignatures));
    final text = compact || item.isSensitive
        ? const <TextActionChipSpec>[]
        : historyTextActions(context.l10n, item,
            canCall: !p.isDesktop || p.isMac);
    final tile = Builder(
      builder: (anchor) => HistoryTile(
        item: item,
        current: current,
        alwaysShowActions: compact,
        showSignature: showSig,
        hoverActions: [
          if (text.isNotEmpty)
            IconBtn(
                icon: text.first.icon,
                tooltip: text.first.label,
                onPressed: () => runTextActionChip(context, ref, text.first)),
        ],
        onTap: () => openHistoryItem(context, item),
        onCopy: usable ? () => copyHistoryItem(context, ref, item) : null,
        onMore: () => showHistoryItemMenu(context, ref, item, anchor),
        onRetry: () async {
          final r = await ref
              .read(clipActionsProvider.notifier)
              .retryUpload(item.id);
          if (context.mounted) showResultToast(context, r);
        },
      ),
    );
    return GestureDetector(
      onLongPress: () => compact
          ? showHistoryItemSheet(context, ref, item)
          : showHistoryItemMenu(context, ref, item, context),
      onSecondaryTap:
          compact ? null : () => showHistoryItemMenu(context, ref, item, context),
      child: tile,
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField(
      {required this.controller,
      required this.hint,
      required this.height,
      required this.onChanged});

  final TextEditingController controller;
  final String hint;
  final double height;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final style = t.body.copyWith(fontSize: 13, height: 18 / 13);
    final border = OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.sm),
        borderSide: BorderSide.none);
    return SizedBox(
      height: height,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        style: style,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: c.surface2,
          hintText: hint,
          hintStyle: style.copyWith(color: c.text3),
          prefixIcon: Icon(LucideIcons.search, size: 16, color: c.text3),
          prefixIconConstraints:
              const BoxConstraints(minWidth: 34, minHeight: 16),
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(
              borderSide: BorderSide(color: c.primary, width: 2)),
          suffixIcon: ValueListenableBuilder(
            valueListenable: controller,
            builder: (context, v, _) => v.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .deleteButtonTooltip,
                    iconSize: 14,
                    icon: Icon(LucideIcons.x, color: c.text3),
                    onPressed: () {
                      controller.clear();
                      onChanged('');
                    }),
          ),
        ),
      ),
    );
  }
}
