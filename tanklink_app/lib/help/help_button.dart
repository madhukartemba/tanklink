import 'package:material_ui/material_ui.dart';

/// One "what is this?" explanation, opened from an ⓘ next to a setting.
/// Keep it to a few short paragraphs; anything about the pump must match the
/// firmware. The topics live in `help_topics.dart`.
class HelpTopic {
  const HelpTopic({required this.title, required this.lines});

  final String title;

  /// Short paragraphs, shown in order.
  final List<String> lines;
}

/// The small ⓘ that opens [topic] in a bottom sheet.
class HelpButton extends StatelessWidget {
  const HelpButton(this.topic, {super.key});

  final HelpTopic topic;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'About ${topic.title.toLowerCase()}',
      iconSize: 20,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      onPressed: () => showHelpSheet(context, topic),
      icon: const Icon(Icons.info_outline_rounded),
    );
  }
}

/// A title with an ⓘ right after it, for section headings.
class TitleWithHelp extends StatelessWidget {
  const TitleWithHelp({
    super.key,
    required this.title,
    required this.topic,
    this.style,
  });

  final String title;
  final HelpTopic topic;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(child: Text(title, style: style)),
        HelpButton(topic),
      ],
    );
  }
}

Future<void> showHelpSheet(BuildContext context, HelpTopic topic) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _HelpSheet(topic: topic),
  );
}

class _HelpSheet extends StatelessWidget {
  const _HelpSheet({required this.topic});

  final HelpTopic topic;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.info_outline_rounded, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    topic.title,
                    style: Theme.of(context).textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final line in topic.lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  line,
                  style: Theme.of(context).textTheme.bodyLarge
                      ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
                ),
              ),
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Got it'),
            ),
          ],
        ),
      ),
    );
  }
}
