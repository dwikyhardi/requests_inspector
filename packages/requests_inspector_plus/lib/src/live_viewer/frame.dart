import 'dart:io' show ZLibEncoder;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import '../request_details.dart';
import 'wire.dart';

/// Builds the frame for [details]. [header] is merged into the first line.
/// See [prepareFrame] for [onPhone].
///
/// With [zlib], a frame that is encoded in the background is also packed there,
/// marked by a first byte [zlibMark]. Apart from `wire.dart`, which the computer
/// also uses, without Flutter.
Future<Uint8List> encodeFrame(
  Map<String, dynamic> header,
  RequestDetails details, {
  bool onPhone = false,
  bool zlib = false,
}) async {
  final (frame, length) = prepareFrame(header, details, onPhone: onPhone);
  if (length <= smallFrame) return encodePrepared(frame);
  try {
    return await compute(zlib ? _packed : encodePrepared, frame);
  } catch (_) {
    // An object that can not be copied to another isolate.
    return encodePrepared(frame);
  }
}

/// Never the first byte of JSON.
const zlibMark = 0;

Uint8List _packed(PreparedFrame frame) {
  final packed = ZLibEncoder(level: 1).convert(encodePrepared(frame));
  return (BytesBuilder(copy: false)
        ..addByte(zlibMark)
        ..add(packed))
      .takeBytes();
}
