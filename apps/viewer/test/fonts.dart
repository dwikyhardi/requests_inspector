import 'dart:io';

import 'package:flutter/services.dart';

/// Loads the real fonts, because the test font is much wider and would hide or
/// invent layout errors.
Future<void> loadFonts() async {
  for (final (family, files) in const [
    ('Roboto', ['Roboto-Regular', 'Roboto-Medium', 'Roboto-Bold']),
    ('RobotoMono', ['RobotoMono-Regular']),
  ]) {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(
        File('fonts/$file.ttf').readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  }
}
