import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'src/home_page.dart';
import 'src/model.dart';
import 'src/web_backend.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Roboto',
      'Roboto Mono',
    ], await rootBundle.loadString('fonts/Roboto_LICENSE.txt'));
  });
  runApp(ViewerApp(ViewerModel(WebBackend())));
}
