import 'package:requests_inspector_plus/src/enums/requests_methods.dart';
import 'package:requests_inspector_plus/src/live_viewer/captured_request.dart';
import 'package:requests_inspector_plus/src/request_details.dart';
import 'package:requests_inspector_plus/src/response_details.dart';

class RequestStopperFilter {
  const RequestStopperFilter({
    this.requestMethod,
    this.urlPattern,
  });

  final RequestMethod? requestMethod;
  final String? urlPattern;

  bool shouldStop(RequestDetails details) {
    if (requestMethod != null && details.methodName != requestMethod!.name) {
      return false;
    }

    return _urlContains(details.url, urlPattern);
  }
}

bool _urlContains(String url, String? pattern) =>
    pattern == null || url.toLowerCase().contains(pattern.trim().toLowerCase());

class ResponseStopperFilter {
  const ResponseStopperFilter({
    this.statusCode,
    this.urlPattern,
  });

  final int? statusCode;
  final String? urlPattern;

  bool shouldStop(ResponseDetails details) {
    if (statusCode != null && details.statusCode != statusCode) {
      return false;
    }

    return _urlContains(details.url, urlPattern);
  }
}
