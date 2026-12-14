import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../util/haptics.dart';
import '../../util/nav.dart';

/// How a notice looks: how serious it is.
enum NoticeTone { error, warning, info, setup, progress, neutral }

/// One thing the home screen has to tell the user (a pump error, a fill cut
/// short, a setup step). Shown as a two-line [NoticeCard]; a tap opens all
/// of it in a sheet.
class HomeNotice {
  const HomeNotice({
    required this.id,
    required this.priority,
    required this.tone,
    required this.icon,
    required this.title,
    this.detail,
    this.code,
    this.extra,
    this.actions,
    this.onDismiss,
    this.dismissTooltip = 'Dismiss',
  });

  /// Stable while the notice stays up: an open sheet follows it, and closes
  /// when it goes away.
  final String id;

  /// Lower comes first.
  final int priority;
  final NoticeTone tone;
  final IconData icon;
  final String title;
  final String? detail;

  /// A light code, shown as a chip next to the title.
  final int? code;

  /// Shown under the text on the card and in the sheet (a progress bar).
  final Widget? extra;

  /// Buttons shown in the sheet, drawn in [fg].
  final List<Widget> Function(BuildContext context, Color fg)? actions;
  final VoidCallback? onDismiss;
  final String dismissTooltip;
}

/// Notice priorities: problems first, then what the pump is doing, then setup
/// steps and news.
abstract final class NoticePriority {
  static const mismatch = 0;
  static const pumpError = 10;
  static const tankFault = 20;
  static const connect = 30;
  static const updating = 40;
  static const interrupted = 50;
  static const clock = 60;
  static const starter = 70;
  static const news = 80;
}

/// Builds the notices to show from [context]; called again whenever what it
/// watches changes, on the home screen and in an open sheet.
typedef NoticeSource = List<HomeNotice> Function(BuildContext context);

class _ToneColors {
  const _ToneColors(this.background, this.foreground, this.icon);

  final Color background;
  final Color foreground;
  final Color icon;

  static _ToneColors of(NoticeTone tone, ColorScheme scheme) => switch (tone) {
    NoticeTone.error => _ToneColors(
      scheme.errorContainer.withValues(alpha: 0.85),
      scheme.onErrorContainer,
      scheme.onErrorContainer,
    ),
    NoticeTone.warning => _ToneColors(
      scheme.tertiaryContainer.withValues(alpha: 0.85),
      scheme.onTertiaryContainer,
      scheme.onTertiaryContainer,
    ),
    NoticeTone.info => _ToneColors(
      scheme.tertiary.withValues(alpha: 0.14),
      scheme.onSurface,
      scheme.tertiary,
    ),
    NoticeTone.setup => _ToneColors(
      scheme.secondaryContainer.withValues(alpha: 0.8),
      scheme.onSecondaryContainer,
      scheme.onSecondaryContainer,
    ),
    NoticeTone.progress => _ToneColors(
      scheme.primary.withValues(alpha: 0.12),
      scheme.onSurface,
      scheme.primary,
    ),
    NoticeTone.neutral => _ToneColors(
      scheme.surfaceContainerHigh,
      scheme.onSurface,
      scheme.onSurfaceVariant,
    ),
  };
}

/// A notice drawn as a card. [onOpen] set: the two-line card on the home
/// screen (title, then the start of the detail), which opens on a tap.
/// Otherwise all of it with its buttons, as in the sheet.
class NoticeCard extends StatelessWidget {
  const NoticeCard({super.key, required this.notice, this.onOpen});

  final HomeNotice notice;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final c = _ToneColors.of(notice.tone, scheme);
    final fg = c.foreground;
    final short = onOpen != null;
    final detail = notice.detail;
    final actions = short ? null : notice.actions?.call(context, fg);
    // Title, code and X share one row of this height so they line up.
    final rowHeight = short ? 32.0 : 36.0;
    final chevron = Icon(
      Icons.chevron_right_rounded,
      size: 20,
      color: fg.withValues(alpha: 0.8),
    );

    final indent = const EdgeInsets.only(left: 32);
    return Material(
      color: c.background,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: short
            ? () {
                Haptics.play(Haptic.tick);
                onOpen!();
              }
            : null,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            14,
            short ? 2 : 4,
            notice.onDismiss != null ? 4 : 12,
            actions != null && actions.isNotEmpty ? 2 : (short ? 8 : 10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: rowHeight),
                child: Row(
                  children: [
                    Icon(notice.icon, color: c.icon, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: short ? 4 : 6),
                        child: Text(
                          notice.title,
                          maxLines: short ? 1 : null,
                          overflow: short ? TextOverflow.ellipsis : null,
                          style: text.titleSmall?.copyWith(
                            color: fg,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ),
                    if (notice.code != null) ...[
                      const SizedBox(width: 8),
                      _CodeChip(code: notice.code!, color: fg),
                    ],
                    if (short && detail == null) ...[
                      const SizedBox(width: 4),
                      chevron,
                    ],
                    if (notice.onDismiss != null)
                      IconButton(
                        tooltip: notice.dismissTooltip,
                        onPressed: notice.onDismiss,
                        padding: EdgeInsets.zero,
                        // The card around it is a target too: keep the row
                        // as tall as the text, not 48.
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        constraints: BoxConstraints.tightFor(
                          width: 40,
                          height: rowHeight,
                        ),
                        iconSize: 20,
                        icon: Icon(Icons.close_rounded, color: fg),
                      ),
                  ],
                ),
              ),
              if (detail != null)
                Padding(
                  padding: indent.copyWith(
                    right: notice.onDismiss != null ? 8 : 0,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text(
                          detail,
                          maxLines: short ? 1 : null,
                          overflow: short ? TextOverflow.ellipsis : null,
                          style: (short ? text.bodySmall : text.bodyMedium)
                              ?.copyWith(
                                color: fg.withValues(alpha: 0.9),
                                height: 1.35,
                              ),
                        ),
                      ),
                      if (short) ...[const SizedBox(width: 4), chevron],
                    ],
                  ),
                ),
              if (notice.extra != null)
                Padding(
                  padding: indent.copyWith(
                    top: 10,
                    right: notice.onDismiss != null ? 8 : 0,
                    bottom: 2,
                  ),
                  child: notice.extra!,
                ),
              if (actions != null && actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(spacing: 4, children: actions),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CodeChip extends StatelessWidget {
  const _CodeChip({required this.code, required this.color});

  final int code;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'Code $code',
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: color, fontWeight: FontWeight.w700),
      ),
    );
  }
}

List<HomeNotice> _sorted(List<HomeNotice> notices) =>
    [...notices]..sort((a, b) => a.priority.compareTo(b.priority));

/// The home screen's notices, most important first, as two-line cards. A tap
/// opens one in a sheet. Up to [shown] cards, and only as many as fit the
/// height given: the rest fold into one row that opens them all, so the tank
/// card keeps its room.
class HomeNoticeList extends StatelessWidget {
  const HomeNoticeList({super.key, required this.source, this.shown = 2});

  final NoticeSource source;
  final int shown;

  @override
  Widget build(BuildContext context) {
    final notices = _sorted(source(context));
    final cards = notices.take(shown).toList();
    void openAll() => showNoticeSheet(context, source);
    return ClipRect(
      child: _FitNotices(
        cards: cards.length,
        gap: 8,
        children: [
          for (final n in cards)
            NoticeCard(
              key: ValueKey(n.id),
              notice: n,
              onOpen: () => showNoticeSheet(context, source, only: n.id),
            ),
          // The row to show under the first k cards.
          for (var k = 0; k <= cards.length; k++)
            k == notices.length
                ? SizedBox.shrink(key: ValueKey('more-$k'))
                : _MoreRow(
                    key: ValueKey('more-$k'),
                    notices: notices.skip(k).toList(),
                    first: k == 0,
                    onTap: openAll,
                  ),
        ],
      ),
    );
  }
}

/// Children: [cards] cards, then the row to go under the first k of them for
/// each k from 0 to [cards]. Shows as many cards as fit the height it's
/// given, then the row for that many; the rest are laid out but not drawn.
class _FitNotices extends MultiChildRenderObjectWidget {
  const _FitNotices({
    required this.cards,
    required this.gap,
    required super.children,
  });

  final int cards;

  /// Space under each child that's drawn.
  final double gap;

  @override
  MultiChildRenderObjectElement createElement() => _FitNoticesElement(this);

  @override
  _RenderFitNotices createRenderObject(BuildContext context) =>
      _RenderFitNotices(cards, gap);

  @override
  void updateRenderObject(BuildContext context, _RenderFitNotices r) => r
    ..cards = cards
    ..gap = gap;
}

class _FitNoticesElement extends MultiChildRenderObjectElement {
  _FitNoticesElement(super.widget);

  /// Finders skip the children that aren't drawn, as they skip [Offstage].
  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    final drawn = (renderObject as _RenderFitNotices)._drawn;
    for (final child in children) {
      if (drawn.contains(child.renderObject)) visitor(child);
    }
  }
}

class _FitParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFitNotices extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FitParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FitParentData> {
  _RenderFitNotices(this._cards, this._gap);

  int _cards;
  set cards(int value) {
    if (value == _cards) return;
    _cards = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  final _drawn = <RenderBox>[];

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitParentData) {
      child.parentData = _FitParentData();
    }
  }

  @override
  void performLayout() {
    final kids = getChildrenAsList();
    assert(kids.length == 2 * _cards + 1);
    final inner = BoxConstraints.tightFor(width: constraints.maxWidth);
    for (final kid in kids) {
      kid.layout(inner, parentUsesSize: true);
    }
    double extent(RenderBox b) => b.size.height == 0 ? 0 : b.size.height + _gap;
    double height(int shown) =>
        kids.take(shown).fold(0.0, (sum, b) => sum + extent(b)) +
        extent(kids[_cards + shown]);
    var shown = _cards;
    while (shown > 0 && height(shown) > constraints.maxHeight) {
      shown--;
    }
    _drawn
      ..clear()
      ..addAll(kids.take(shown))
      ..add(kids[_cards + shown]);
    var y = 0.0;
    for (final b in _drawn) {
      (b.parentData! as _FitParentData).offset = Offset(0, y);
      y += extent(b);
    }
    size = constraints.constrain(Size(constraints.maxWidth, y));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final b in _drawn) {
      context.paintChild(b, (b.parentData! as _FitParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final b in _drawn.reversed) {
      final hit = result.addWithPaintOffset(
        offset: (b.parentData! as _FitParentData).offset,
        position: position,
        hitTest: (result, at) => b.hitTest(result, position: at),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) =>
      _drawn.forEach(visitor);
}

/// A sheet with the notice [only], or with every notice. It follows them as
/// they change, and closes when none of them is left.
Future<void> showNoticeSheet(
  BuildContext context,
  NoticeSource source, {
  String? only,
}) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheet) => _NoticeSheet(source: source, only: only),
);

class _NoticeSheet extends StatelessWidget {
  const _NoticeSheet({required this.source, this.only});

  final NoticeSource source;
  final String? only;

  @override
  Widget build(BuildContext context) {
    final notices = _sorted(source(context))
        .where((n) => only == null || n.id == only)
        .toList();
    if (notices.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => popSelf(context));
    }
    final height = MediaQuery.sizeOf(context).height;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (only == null) ...[
                Text(
                  notices.length == 1
                      ? '1 notice'
                      : '${notices.length} notices',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
              ],
              for (var i = 0; i < notices.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                NoticeCard(key: ValueKey(notices[i].id), notice: notices[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The notices that didn't get a card, in one row. With no card above it
/// ([first]) it takes the look of the most important one.
class _MoreRow extends StatelessWidget {
  const _MoreRow({
    super.key,
    required this.notices,
    required this.first,
    required this.onTap,
  });

  final List<HomeNotice> notices;
  final bool first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final top = notices.first;
    final c = _ToneColors.of(first ? top.tone : NoticeTone.neutral, scheme);
    final titles = notices.map((n) => n.title).join(', ');
    final label = !first
        ? '${notices.length} more · $titles'
        : notices.length == 1
        ? top.title
        : '${notices.length} notices · $titles';
    return Material(
      color: c.background,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          Haptics.play(Haptic.tick);
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
          child: Row(
            children: [
              Icon(
                first ? top.icon : Icons.notifications_none_rounded,
                size: first ? 22 : 20,
                color: c.icon,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(
                    color: c.foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: c.foreground),
            ],
          ),
        ),
      ),
    );
  }
}
