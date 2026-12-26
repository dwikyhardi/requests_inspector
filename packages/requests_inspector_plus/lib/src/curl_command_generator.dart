import 'dart:convert';

import 'package:dio/dio.dart';

import 'request_details.dart';
import 'helpers/copyable.dart';
import 'live_viewer/captured_request.dart';

class CurlCommandGenerator {
  final RequestDetails details;
  final RequestDetails _sent;

  CurlCommandGenerator(this.details) : _sent = details.sent;

  String generate() {
    StringBuffer curlCommand = StringBuffer("curl ");

    _addMethodType(curlCommand);

    _addURL(curlCommand);

    _addHeaders(curlCommand);

    _addRequestBody(curlCommand);

    curlCommand.write('-L -k '); // Follow redirects, insecure SSL

    return curlCommand.toString();
  }

  void _addMethodType(StringBuffer curlCommand) {
    final method = details.methodName;
    if (method == 'WS') throw Exception("Invalid Request Method");
    if (method == 'HEAD' && _sent.requestBody == null) {
      // With -X HEAD, curl waits for a body that never comes.
      curlCommand.write('--head ');
    } else {
      final isPlain = RegExp(r'^[A-Z]+$').hasMatch(method);
      curlCommand.write('-X ${isPlain ? method : _quote(method)} ');
    }
  }

  void _addURL(StringBuffer curlCommand) {
    curlCommand.write(
      _quote(withQuery(_sent.url, encodeQuery(_sent.queryParameters))),
    );
    curlCommand.write(' ');
  }

  void _addHeaders(StringBuffer curlCommand) {
    _sent.headers?.forEach((key, value) {
      // Dio leaves it out.
      if (value == null) return;
      final name = '$key'.toLowerCase();
      if (name == 'content-length') return;
      // curl writes its own for a form, with the boundary it really uses.
      if (_sent.requestBody is FormData && name == 'content-type') return;
      final text = value is List ? value.join(', ') : '$value';
      // With `Name:` curl would leave the header out.
      final header = text.trim().isEmpty ? '$key;' : '$key: $text';
      curlCommand.write('-H ${_quote(header)} ');
    });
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

  void _addRequestBody(StringBuffer curlCommand) {
    final body = _sent.requestBody;
    if (body == null) return;
    if (body is FormData) {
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
    } else if (binaryNote(body) case final note?) {
      // Only a name for the file: these bytes are not in the command.
      final length = RegExp(r'\d+').stringMatch(note);
      final file = length == null ? 'body.bin' : '$length-bytes-body.bin';
      curlCommand.write('--data-binary ${_quote('@$file')} ');
    } else {
      curlCommand.write('--data-raw ${_quote(bodyText(_sent))} ');
    }
  }
}
