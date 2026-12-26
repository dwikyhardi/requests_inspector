class SearchHelper {
  static List<SearchMatch> findMatches({
    required String text,
    required String query,
  }) {
    if (query.isEmpty || text.isEmpty) {
      return [];
    }

    // Not on a text in lower case: that can be longer than the original.
    return [
      for (final match
          in RegExp(RegExp.escape(query), caseSensitive: false).allMatches(text))
        SearchMatch(start: match.start, end: match.end),
    ];
  }
}

class SearchMatch {
  final int start;
  final int end;

  SearchMatch({required this.start, required this.end});
}
