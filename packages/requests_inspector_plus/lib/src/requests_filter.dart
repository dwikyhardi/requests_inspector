import 'dart:convert';

import 'package:requests_inspector_plus/src/helpers/editable_text.dart';
import 'package:requests_inspector_plus/src/helpers/graphql_helper.dart';
import 'package:requests_inspector_plus/src/request_details.dart';

/// Matches a request against a free-text [query] across the fields a user can
/// reasonably search for in the requests list.
///
/// Searching only the URL is misleading for GraphQL APIs, where every
/// operation is usually sent to the same endpoint (e.g. `/graphql`). This
/// filter therefore also matches the request name (the GraphQL operation name
/// when available) and the GraphQL query/mutation document itself, so typing a
/// query or mutation name finds the matching request.
class RequestSearchFilter {
  const RequestSearchFilter(this.query);

  final String query;

  bool Function(RequestDetails requestDetails) get requestFilter =>
      (requestDetails) {
        final normalizedQuery = query.trim().toLowerCase();

        bool matches(String? value) =>
            value != null && value.toLowerCase().contains(normalizedQuery);

        final body = requestDetails.responseBody;
        return matches(requestDetails.url) ||
            matches(requestDetails.requestName) ||
            matches(GraphQLHelper.extractQuery(requestDetails.requestBody)) ||
            matches(body == null || body is String
                ? body
                : jsonEncode(plainJson(body)));
      };
}
