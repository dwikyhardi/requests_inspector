import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:requests_inspector_plus/src/inspector_controller.dart';
import 'package:requests_inspector_plus/src/helpers/search_helper.dart';

class HighlightedText extends StatefulWidget {
  final String? text;
  final List<TextSpan>? spans;
  final String searchQuery;
  final TextStyle? style;
  final int matchIndexOffset;

  const HighlightedText({
    super.key,
    this.text,
    this.spans,
    required this.searchQuery,
    this.style,
    this.matchIndexOffset = 0,
  }) : assert(text != null || spans != null);

  @override
  State<HighlightedText> createState() => _HighlightedTextState();
}

class _HighlightedTextState extends State<HighlightedText> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final effectiveText =
        widget.text ?? widget.spans?.map((s) => s.toPlainText()).join() ?? '';

    final matches = SearchHelper.findMatches(
      text: effectiveText,
      query: widget.searchQuery,
    );

    if (matches.isEmpty) {
      if (widget.spans != null) {
        return SelectableText.rich(
          TextSpan(children: widget.spans),
          contextMenuBuilder: _buildContextMenu,
        );
      }
      return SelectableText(
        effectiveText,
        style: widget.style,
        contextMenuBuilder: _buildContextMenu,
      );
    }

    return Selector<InspectorController, int>(
      selector: (_, controller) => controller.currentMatchIndex,
      builder: (context, currentMatchIndex, _) {
        final finalSpans = <TextSpan>[];

        final spans = widget.spans ?? [TextSpan(text: effectiveText)];
        var charOffset = 0;
        var matchIdx = 0;

        for (final originalSpan in spans) {
          final spanText = originalSpan.toPlainText();
          final spanStart = charOffset;
          final spanEnd = charOffset + spanText.length;

          var lastInternalIdx = 0;

          // Find matches that overlap with this span
          while (matchIdx < matches.length) {
            final match = matches[matchIdx];
            final globalMatchIndex = widget.matchIndexOffset + matchIdx;
            final isActive = globalMatchIndex == currentMatchIndex;

            if (match.end <= spanStart) {
              matchIdx++;
              continue;
            }
            if (match.start >= spanEnd) {
              // This match (and all subsequent) starts after this span ends
              break;
            }

            // Overlap found
            final highlightStartInSpan =
                (match.start - spanStart).clamp(0, spanText.length);
            final highlightEndInSpan =
                (match.end - spanStart).clamp(0, spanText.length);

            if (highlightStartInSpan > lastInternalIdx) {
              finalSpans.add(TextSpan(
                text: spanText.substring(lastInternalIdx, highlightStartInSpan),
                style: originalSpan.style ?? widget.style,
              ));
            }

            finalSpans.add(TextSpan(
              text:
                  spanText.substring(highlightStartInSpan, highlightEndInSpan),
              style: (originalSpan.style ?? widget.style ?? const TextStyle())
                  .copyWith(
                backgroundColor: isActive ? Colors.orange : Colors.yellow,
                color: Colors.black,
                fontWeight: FontWeight.bold,
              ),
            ));

            lastInternalIdx = highlightEndInSpan;

            if (isActive) {
              _triggerScroll();
            }

            if (match.end <= spanEnd) {
              // Finished with this match for this span, but maybe more matches in this span?
              matchIdx++;
            } else {
              // Match extends beyond this span, don't increment matchIdx yet
              break;
            }
          }

          if (lastInternalIdx < spanText.length) {
            finalSpans.add(TextSpan(
              text: spanText.substring(lastInternalIdx),
              style: originalSpan.style ?? widget.style,
            ));
          }

          charOffset += spanText.length;
        }

        return SelectableText.rich(
          TextSpan(children: finalSpans),
          key: _key,
          contextMenuBuilder: _buildContextMenu,
        );
      },
    );
  }

  void _triggerScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = context.read<InspectorController>();
      if (controller.isMatchPending) {
        controller.isMatchPending = false;
        Scrollable.ensureVisible(
          _key.currentContext!,
          alignment: 0.5,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
      }
    });
  }

  Widget _buildContextMenu(
      BuildContext context, EditableTextState editableTextState) {
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: <ContextMenuButtonItem>[
        ContextMenuButtonItem(
          onPressed: () {
            editableTextState.copySelection(SelectionChangedCause.toolbar);
            editableTextState.hideToolbar();
          },
          type: ContextMenuButtonType.copy,
        ),
      ],
    );
  }
}
