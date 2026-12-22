import 'dart:convert';

import 'package:dio/dio.dart';

import 'request_details.dart';
import 'helpers/copyable.dart';
import 'helpers/graphql_helper.dart';
import 'live_viewer/captured_request.dart';
import 'live_viewer/wire.dart';

class CurlCommandGenerator {
  final RequestDetails details;

  CurlCommandGenerator(this.details);

  String generate() {
    StringBuffer curlCommand = StringBuffer("curl ");

    // Adding Method Type
    _addMethodType(curlCommand);

    // Adding URL
    _addURL(curlCommand);

    // Adding Headers
    _addHeaders(curlCommand);

    // Adding Request Body
    _addRequestBody(curlCommand);

    // Additional Options
    _addAdditionalOptions(curlCommand);

    return curlCommand.toString();
  }

  void _addMethodType(StringBuffer curlCommand) {
    final method = details.methodName;
    if (method == 'WS') throw Exception("Invalid Request Method");
    if (method == 'HEAD' && details.requestBody == null) {
      // With -X HEAD, curl waits for a body that never comes.
      curlCommand.write('--head ');
    } else {
      final isPlain = RegExp(r'^[A-Z]+$').hasMatch(method);
      curlCommand.write('-X ${isPlain ? method : _quote(method)} ');
    }
  }

  void _addURL(StringBuffer curlCommand) {
    curlCommand.write(_quote('${details.url}${_queryParameters()}'));
    curlCommand.write(' ');
  }

  void _addHeaders(StringBuffer curlCommand) {
    if (details.headers != null) {
      details.headers.forEach((key, value) {
        if (key == 'content-length') return;
        // curl writes its own for a form, with the boundary it really uses.
        if (details.requestBody is FormData &&
            '$key'.toLowerCase() == 'content-type') {
          return;
        }
        final text = value is List ? value.join(', ') : value;
        curlCommand.write('-H ${_quote('$key: $text')} ');
      });
    }
  }

  /// Captured values come from outside, so a quote in them may not end the
  /// argument and start a command in the terminal.
  String _quote(String text) {
    if (!text.contains(controlCharacters)) {
      return "'${text.replaceAll("'", r"'\''")}'";
    }
    // As escapes, because a terminal acts on the characters themselves. As
    // bytes, because the bash of macOS does not know \u.
    final escaped = text
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        // An argument can not hold it.
        .replaceAll('\x00', '')
        .replaceAllMapped(
          controlCharacters,
          (match) => [
            for (final byte in utf8.encode(match[0]!))
              '\\${byte.toRadixString(8).padLeft(3, '0')}',
          ].join(),
        );
    return "\$'$escaped'";
  }

  String _queryParameters() {
    final query = encodeQuery(details.queryParameters);
    if (query.isEmpty) return '';
    return '${details.url.contains('?') ? '&' : '?'}$query';
  }

  void _addRequestBody(StringBuffer curlCommand) {
    if (details.requestBody != null) {
      final contentType =
          '${details.headers?['content-type'] ?? details.headers?['Content-Type'] ?? ''}';
      final body = details.requestBody;
      if (body is String) {
        curlCommand.write('--data-raw ${_quote(_textBody(body))} ');
      } else if (contentType.contains('application/x-www-form-urlencoded') &&
          body is Map) {
        StringBuffer bodyBuffer = StringBuffer();
        body.forEach((key, value) {
          bodyBuffer.write(
            "${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value.toString())}&",
          );
        });
        String bodyString = bodyBuffer.toString();
        bodyString = bodyString.substring(
          0,
          bodyString.isEmpty ? 0 : bodyString.length - 1,
        ); // Remove last &
        curlCommand.write('--data-raw ${_quote(bodyString)} ');
      } else if (body is FormData) {
        for (var mapEntry in body.fields) {
          // Not -F: it would read a file when the value starts with @ or <.
          curlCommand.write(
            '--form-string ${_quote('${mapEntry.key}=${mapEntry.value}')} ',
          );
        }

        for (var file in body.files) {
          // Only the name: the folder is one of the phone. Without this file in
          // the folder of the terminal curl stops, and sends nothing wrong.
          final name = (file.value.filename ?? '').split(RegExp(r'[/\\]')).last;
          // Quoted for curl too, which ends an unquoted name at ; or ,
          final fileName = name.isEmpty ? 'file' : name.replaceAll('"', r'\"');
          curlCommand.write('-F ${_quote('${file.key}=@"$fileName"')} ');
        }
      } else {
        curlCommand.write('--data-raw ${_quote(encodeWire(body))} ');
      }
    }
  }

  /// The GraphQL link shows only the document, but a server needs JSON.
  String _textBody(String body) {
    final graphql = GraphQLHelper.parse(body);
    if (graphql == null || body.trimLeft().startsWith('{')) return body;
    return encodeWire({
      'operationName': graphql.operationName,
      'variables': details.graphqlRequestVars ?? {},
      'query': graphql.query,
    });
  }

  void _addAdditionalOptions(StringBuffer curlCommand) {
    curlCommand
      ..write("-L ") // Follow Redirects
      ..write("-k "); // Insecure SSL
  }
}

// Usage:
// CurlCommandGenerator generator = CurlCommandGenerator(details);
// String curlCommand = generator.generate();
// print(curlCommand);
