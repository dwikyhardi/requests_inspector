import 'package:material_ui/material_ui.dart';

import 'helpers/graphql_document.dart';
import 'helpers/search_helper.dart';
import 'json_tree_view_widget.dart';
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
      final headerMatches =
          SearchHelper.findMatches(text: node.header, query: searchQuery)
              .length;
      node.subtreeMatches = headerMatches;
      return offset + headerMatches;
    }

    final start = offset;
    node.headerOffset = offset;
    final headerMatches =
        SearchHelper.findMatches(text: node.openLineText, query: searchQuery)
            .length;
    offset += headerMatches;

    for (final child in node.children!) {
      offset = _assignOffsets(child, offset);
    }

    node.closeOffset = offset;
    final closeMatches =
        SearchHelper.findMatches(text: '}', query: searchQuery).length;
    offset += closeMatches;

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
          matchIndexOffset: node.headerOffset,
        ),
      );
    }

    return TreeExpansionTile(
      // With the brace, because the search counts it.
      titleString: node.openLineText,
      collapsedCount: node.children!.length,
      opening: '',
      closing: '}',
      initiallyExpanded: isRoot || _expandChildren,
      isDarkMode: _isDarkMode,
      matchIndexOffset: node.headerOffset,
      totalMatches: node.subtreeMatches,
      searchQuery: searchQuery,
      footer: Padding(
        padding: const EdgeInsets.only(left: 8.0),
        child: HighlightedText(
          text: '}',
          searchQuery: searchQuery,
          matchIndexOffset: node.closeOffset,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: _isDarkMode ? Colors.white : Colors.black87,
          ),
        ),
      ),
      children: [
        for (final child in node.children!) _buildNode(child),
      ],
    );
  }
}
