import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;

import '../request_details.dart';
import 'wire.dart';

/// Builds the frame for [details]. [header] is merged into the first line.
///
/// Apart from `wire.dart`, which the computer also uses, without Flutter.
Future<Uint8List> encodeFrame(
  Map<String, dynamic> header,
  RequestDetails details,
) async {
  final (frame, length) = prepareFrame(header, details);
  if (length <= smallFrame) return encodePrepared(frame);
  try {
    return await compute(encodePrepared, frame);
  } catch (_) {
    // An object that can not be copied to another isolate.
    return encodePrepared(frame);
  }
}
