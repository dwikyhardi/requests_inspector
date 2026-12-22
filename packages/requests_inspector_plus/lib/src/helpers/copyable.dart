/// All control characters but the tab and the line break.
final controlCharacters = RegExp(r'[\x00-\x08\x0b-\x1f\x7f-\x9f]');

/// [text] without what a terminal or chat would act on when it is pasted.
/// Each kind of line break becomes `\n`.
String copyable(String text) =>
    text.replaceAll(RegExp(r'\r\n?'), '\n').replaceAll(controlCharacters, '');
