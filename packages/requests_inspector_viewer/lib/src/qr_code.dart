import 'package:qr/qr.dart';

/// The QR code of [text] as rows of `1` (dark) and `0`.
List<String> qrRows(String text) {
  final image = QrImage(QrCode(payload: QrPayload.fromString(text)));
  return [
    for (var row = 0; row < image.moduleCount; row++)
      [
        for (var column = 0; column < image.moduleCount; column++)
          image.isDark(row, column) ? '1' : '0',
      ].join(),
  ];
}

/// Draws [rows] with half blocks, light on dark text colors, with the quiet
/// border a scanner needs.
String qrText(List<String> rows) {
  final width = rows.length + 4;
  final padded = [
    '0' * width,
    '0' * width,
    for (final row in rows) '00${row}00',
    '0' * width,
    '0' * width,
  ];
  if (padded.length.isOdd) padded.add('0' * width);
  final text = StringBuffer();
  for (var row = 0; row < padded.length; row += 2) {
    // Black on white, whatever the colors of the terminal are.
    text.write('\x1b[30;47m');
    for (var column = 0; column < width; column++) {
      text.write(switch ((padded[row][column], padded[row + 1][column])) {
        ('1', '1') => '█',
        ('1', _) => '▀',
        (_, '1') => '▄',
        _ => ' ',
      });
    }
    text.write('\x1b[0m\n');
  }
  return text.toString();
}
