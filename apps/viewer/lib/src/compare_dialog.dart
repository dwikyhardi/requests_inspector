import 'package:material_ui/material_ui.dart';

import 'compare.dart';
import 'model.dart';
import 'style.dart';

Future<void> showComparison(
  BuildContext context,
  ViewerModel model,
  Entry first,
  Entry second,
) => showDialog<void>(
  context: context,
  builder: (context) => CompareDialog(model, first, second),
);

/// What is different between two requests.
class CompareDialog extends StatefulWidget {
  const CompareDialog(this.model, this.first, this.second, {super.key});

  final ViewerModel model;
  final Entry first;
  final Entry second;

  @override
  State<CompareDialog> createState() => _CompareDialogState();
}

class _CompareDialogState extends State<CompareDialog> {
  List<ComparedSection>? _sections;
  String? _error;

  @override
  void initState() {
    super.initState();
    _compare();
  }

  Future<void> _compare() async {
    final CompareDialog(:model, :first, :second) = widget;
    try {
      final [a, b] = await Future.wait([
        model.loadParts(first),
        model.loadParts(second),
      ]);
      final sections = await compareEntries(first, a, second, b);
      if (mounted) setState(() => _sections = sections);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = 'One of these requests is no longer in the viewer.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1100),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 640;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          'Differences',
                          style: DialogTheme.of(context).titleTextStyle,
                        ),
                      ),
                    ),
                    TextButton(
                      autofocus: true,
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
              _Row(
                isNarrow: isNarrow,
                name: const SizedBox(),
                first: _title('First', widget.first),
                second: _title('Second', widget.second),
              ),
              const SizedBox(height: 10),
              const Divider(),
              Expanded(child: _body(isNarrow: isNarrow)),
            ],
          );
        },
      ),
    ),
  );

  Widget _title(String place, Entry entry) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '$place: ${entry.title}\n',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        TextSpan(
          text: [
            formatTime(entry.sentAt),
            ?widget.model.sourceOf(entry)?.name,
            entry.result.details,
          ].join(', '),
          style: const TextStyle(fontSize: 13, color: Palette.quiet),
        ),
      ],
    ),
  );

  Widget _body({required bool isNarrow}) {
    final sections = _sections;
    if (sections == null) {
      return Center(child: Text(_error ?? 'Comparing…'));
    }
    final different = sections.where(
      (section) => section.differences.isNotEmpty,
    );
    final same = sections.where((section) => section.differences.isEmpty);
    final rows = <Widget Function()>[
      if (different.isEmpty)
        () => const Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Text('These two are the same.'),
        )
      else if (same.isNotEmpty)
        () => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Text(
            'The same in both: '
            '${same.map((section) => section.title.toLowerCase()).join(', ')}.',
            style: const TextStyle(color: Palette.quiet),
          ),
        ),
      for (final section in different) ...[
        () => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          child: Semantics(
            header: true,
            child: Text(
              section.title,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        for (final difference in section.differences)
          () => _Row(
            isNarrow: isNarrow,
            name: Text(
              difference.path.isEmpty ? section.title : difference.path,
              style: const TextStyle(color: Palette.quiet),
            ),
            first: _value(difference.first, isNarrow ? 'First' : null),
            second: _value(difference.second, isNarrow ? 'Second' : null),
          ),
        if (!section.isComplete)
          () => const Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: Text(
              'There are more differences. Only the first $maxDifferences are '
              'shown.',
              style: TextStyle(color: Palette.slow),
            ),
          ),
      ],
    ];
    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 20),
        itemCount: rows.length,
        itemBuilder: (context, index) => rows[index](),
      ),
    );
  }

  Widget _value(String? value, String? place) => Text.rich(
    TextSpan(
      children: [
        if (place != null) TextSpan(text: '$place: ', style: smallText),
        if (value == null)
          const TextSpan(
            text: 'Not there',
            style: TextStyle(color: Palette.slow),
          )
        else
          TextSpan(text: value.isEmpty ? '(empty)' : value, style: monospace),
      ],
    ),
  );
}

/// A name and two values next to each other, or below each other.
class _Row extends StatelessWidget {
  const _Row({
    required this.isNarrow,
    required this.name,
    required this.first,
    required this.second,
  });

  final bool isNarrow;
  final Widget name;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
    child: isNarrow
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [name, first, second],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 20,
            children: [
              Expanded(flex: 2, child: name),
              Expanded(flex: 3, child: first),
              Expanded(flex: 3, child: second),
            ],
          ),
  );
}
