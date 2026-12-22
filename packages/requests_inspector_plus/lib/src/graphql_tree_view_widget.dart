import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'helpers/graphql_document.dart';
import 'helpers/search_helper.dart';
import 'inspector_controller.dart';
import 'shared_widgets/highlighted_text.dart';

/// Renders a GraphQL query/mutation document as a collapsible tree, mirroring
/// the look and feel of [JsonTreeView].
///
/// A GraphQL document is not JSON, so it cannot be handled by [JsonTreeView].
/// This widget parses the document's `{ ... }` selection sets into a tree where
/// every block (operation, field with a selection set, fragment, inline
/// fragment) becomes an expandable/collapsible node and every scalar field
/// becomes a leaf.
class GraphqlTreeView extends StatelessWidget {
  final String data;
  final bool _isDarkMode;
  final String searchQuery;
  final int matchIndexOffset;
  final bool _expandChildren;

  const GraphqlTreeView(
    this.data, {
    super.key,
    required bool isDarkMode,
    this.searchQuery = '',
    this.matchIndexOffset = 0,
    bool expandChildren = true,
  })  : _isDarkMode = isDarkMode,
        _expandChildren = expandChildren;

  /// Produces the linearized text used to count search matches for this widget.
  ///
  /// It must stay in sync with how the tree assigns match offsets so that the
  /// total match count reserved by the parent equals the sum consumed by the
  /// rendered nodes.
  static String flatten(String query) => flattenGraphql(query);

  @override
  Widget build(BuildContext context) {
    final nodes = parseGraphql(data);

    var offset = matchIndexOffset;
    for (final node in nodes) {
      offset = _assignOffsets(node, offset);
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final node in nodes) _buildNode(node, isRoot: true),
        ],
      ),
    );
  }

  int _assignOffsets(GraphqlNode node, int offset) {
    if (!node.isBlock) {
      node.headerOffset = offset;
      node.headerMatches =
          SearchHelper.findMatches(text: node.header, query: searchQuery)
              .length;
      node.subtreeMatches = node.headerMatches;
      return offset + node.headerMatches;
    }

    final start = offset;
    node.headerOffset = offset;
    node.headerMatches =
        SearchHelper.findMatches(text: node.openLineText, query: searchQuery)
            .length;
    offset += node.headerMatches;

    for (final child in node.children!) {
      offset = _assignOffsets(child, offset);
    }

    node.closeOffset = offset;
    node.closeMatches =
        SearchHelper.findMatches(text: '}', query: searchQuery).length;
    offset += node.closeMatches;

    node.subtreeMatches = offset - start;
    return offset;
  }

  Widget _buildNode(GraphqlNode node, {bool isRoot = false}) {
    if (!node.isBlock) {
      return Padding(
        padding: const EdgeInsets.only(left: 12.0),
        child: HighlightedText(
          text: node.header,
          searchQuery: searchQuery,
          isDarkMode: _isDarkMode,
          matchIndexOffset: node.headerOffset,
        ),
      );
    }

    return _GqlExpansionTile(
      titleString: node.header,
      collapsedCount: node.children!.length,
      initiallyExpanded: isRoot || _expandChildren,
      isDarkMode: _isDarkMode,
      matchIndexOffset: node.headerOffset,
      totalMatches: node.subtreeMatches,
      closeOffset: node.closeOffset,
      searchQuery: searchQuery,
      children: [
        for (final child in node.children!) _buildNode(child),
      ],
    );
  }
}

class _GqlExpansionTile extends StatefulWidget {
  final String titleString;
  final List<Widget> children;
  final bool initiallyExpanded;
  final int collapsedCount;
  final bool isDarkMode;
  final String searchQuery;
  final int matchIndexOffset;
  final int totalMatches;
  final int closeOffset;

  const _GqlExpansionTile({
    required this.titleString,
    required this.children,
    required this.initiallyExpanded,
    required this.collapsedCount,
    required this.isDarkMode,
    required this.searchQuery,
    required this.matchIndexOffset,
    required this.totalMatches,
    required this.closeOffset,
  });

  @override
  State<_GqlExpansionTile> createState() => _GqlExpansionTileState();
}

class _GqlExpansionTileState extends State<_GqlExpansionTile> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  void didUpdateWidget(_GqlExpansionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initiallyExpanded != widget.initiallyExpanded) {
      setState(() => _expanded = widget.initiallyExpanded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textColor = widget.isDarkMode ? Colors.white : Colors.black87;
    final secondaryTextColor =
        widget.isDarkMode ? Colors.grey.shade400 : Colors.grey.shade600;

    final hasTitle = widget.titleString.isNotEmpty;

    return Selector<InspectorController, int>(
      selector: (_, controller) => controller.currentMatchIndex,
      builder: (context, currentMatchIndex, _) {
        final isActive = currentMatchIndex >= widget.matchIndexOffset &&
            currentMatchIndex < widget.matchIndexOffset + widget.totalMatches;

        if (isActive && !_expanded) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              setState(() => _expanded = true);
            }
          });
        }

        return Padding(
          padding: const EdgeInsets.only(left: 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => setState(() => _expanded = !_expanded),
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedRotation(
                        turns: _expanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.arrow_right,
                          size: 16,
                          color: secondaryTextColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        fit: FlexFit.loose,
                        child: Text.rich(
                          TextSpan(
                            children: [
                              if (hasTitle)
                                TextSpan(
                                  text: '${widget.titleString} ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w500,
                                    fontSize: 14,
                                    color: textColor,
                                  ),
                                ),
                              if (_expanded)
                                TextSpan(
                                  text: '{',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w500,
                                    fontSize: 14,
                                    color: textColor,
                                  ),
                                )
                              else
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '{',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: textColor,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    TextSpan(
                                      text: widget.collapsedCount.toString(),
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: secondaryTextColor,
                                      ),
                                    ),
                                    TextSpan(
                                      text: '}',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: textColor,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_expanded)
                Padding(
                  padding: const EdgeInsets.only(left: 12.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: widget.children,
                  ),
                ),
              if (_expanded)
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: HighlightedText(
                    text: '}',
                    searchQuery: widget.searchQuery,
                    isDarkMode: widget.isDarkMode,
                    matchIndexOffset: widget.closeOffset,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: textColor,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
