import 'package:material_ui/material_ui.dart';

import 'words.dart';

abstract final class Palette {
  static const page = Color(0xff191a1c);
  static const bar = Color(0xff232529);
  static const raised = Color(0xff2d3035);
  static const line = Color(0xff34363b);
  static const edge = Color(0xff45484f);
  static const text = Color(0xffced0d6);
  static const quiet = Color(0xff9da0a8);
  static const link = Color(0xff83acfc);
  static const selected = Color(0xff25324d);
  static const hover = Color(0xff1f2123);

  static const worked = Color(0xff73bd79);
  static const slow = Color(0xffcf8e6d);
  static const problem = Color(0xfff75464);
  static const changed = Color(0xffc77dbb);

  /// The same on [selected] and [raised], where those two are hard to read.
  static const problemOnSelected = Color(0xfff86f7d);
  static const changedOnSelected = Color(0xffcc88c1);

  /// Behind the chosen item on the left, and behind what waits for an answer.
  static const chosen = Color(0x1a56a8f5);

  static const changedBanner = Color(0x26c77dbb);
  static const changedBannerText = Color(0xffe6bfdf);

  /// Behind the text that was searched.
  static const match = Color(0x66cf8e6d);

  static Color of(Kind kind, {bool isSelected = false}) => switch (kind) {
    Kind.worked => worked,
    Kind.slow => slow,
    Kind.problem => isSelected ? problemOnSelected : problem,
    Kind.changed => isSelected ? changedOnSelected : changed,
    Kind.waiting => link,
  };
}

const bodyText = TextStyle(
  fontFamily: 'Roboto',
  fontSize: 14.5,
  height: 1.45,
  // Material adds some, which would make the measured widths wrong.
  letterSpacing: 0,
  color: Palette.text,
);

const smallText = TextStyle(
  fontSize: 13,
  height: 1.45,
  letterSpacing: 0,
  color: Palette.quiet,
);

const monospace = TextStyle(
  fontFamily: 'RobotoMono',
  fontSize: 12.5,
  height: 1.6,
  letterSpacing: 0,
);

final viewerTheme = () {
  const colors = ColorScheme.dark(
    primary: Palette.link,
    onPrimary: Palette.page,
    secondary: Palette.link,
    onSecondary: Palette.page,
    secondaryContainer: Palette.selected,
    onSecondaryContainer: Palette.text,
    surface: Palette.page,
    onSurface: Palette.text,
    onSurfaceVariant: Palette.quiet,
    surfaceContainerHighest: Palette.raised,
    outline: Palette.edge,
    outlineVariant: Palette.line,
    error: Palette.problem,
    onError: Palette.page,
  );
  RoundedRectangleBorder shape(double radius, [Color? border]) =>
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: border == null ? BorderSide.none : BorderSide(color: border),
      );
  const label = TextStyle(
    fontFamily: 'Roboto',
    fontSize: 14.5,
    letterSpacing: 0,
    fontWeight: FontWeight.w500,
  );
  final button = ButtonStyle(
    textStyle: const WidgetStatePropertyAll(label),
    elevation: const WidgetStatePropertyAll(0),
    minimumSize: const WidgetStatePropertyAll(Size(0, 34)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
    shape: WidgetStatePropertyAll(shape(6)),
    // A line around it, as the color alone is hard to see.
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: Palette.link, width: 2)
          : null,
    ),
  );
  return ThemeData(
    colorScheme: colors,
    fontFamily: 'Roboto',
    scaffoldBackgroundColor: Palette.page,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    splashFactory: NoSplash.splashFactory,
    hoverColor: Palette.hover,
    focusColor: Palette.selected,
    dividerTheme: const DividerThemeData(
      color: Palette.line,
      space: 1,
      thickness: 1,
    ),
    textTheme: TextTheme(
      bodyLarge: bodyText,
      bodyMedium: bodyText,
      bodySmall: smallText,
      // Of a field with a menu, to be the same as a field for text.
      titleMedium: bodyText.copyWith(fontWeight: FontWeight.w400),
      titleSmall: label,
      labelLarge: label,
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button.copyWith(
        backgroundColor: const WidgetStatePropertyAll(Palette.raised),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? Palette.quiet
              : Palette.text,
        ),
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? const BorderSide(color: Palette.link, width: 2)
              : const BorderSide(color: Palette.edge),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? Palette.quiet
              : Palette.link,
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 28)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 6),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: button.copyWith(
        foregroundColor: const WidgetStatePropertyAll(Palette.quiet),
        iconSize: const WidgetStatePropertyAll(18),
        minimumSize: const WidgetStatePropertyAll(Size.square(28)),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: const WidgetStatePropertyAll(Palette.raised),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(5)),
        shape: WidgetStatePropertyAll(shape(7, Palette.edge)),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        textStyle: const WidgetStatePropertyAll(bodyText),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? Palette.quiet
              : Palette.text,
        ),
        overlayColor: const WidgetStatePropertyAll(Palette.selected),
        minimumSize: const WidgetStatePropertyAll(Size(160, 35)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10),
        ),
        shape: WidgetStatePropertyAll(shape(5)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Palette.bar,
      surfaceTintColor: Colors.transparent,
      // Leaves room for the buttons in a narrow window.
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      elevation: 0,
      shape: shape(7, Palette.edge),
      titleTextStyle: bodyText.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
      contentTextStyle: bodyText,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      isDense: true,
      filled: true,
      fillColor: Palette.page,
      hoverColor: Palette.page,
      hintStyle: const TextStyle(color: Palette.quiet),
      labelStyle: const TextStyle(color: Palette.quiet),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: const BorderSide(color: Palette.edge),
      ),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Palette.raised,
      contentTextStyle: bodyText,
      elevation: 0,
      behavior: SnackBarBehavior.floating,
      width: 420,
      shape: shape(7, Palette.edge),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 400),
      textStyle: bodyText.copyWith(fontSize: 13),
      decoration: BoxDecoration(
        color: Palette.raised,
        border: Border.all(color: Palette.edge),
        borderRadius: BorderRadius.circular(5),
      ),
    ),
    scrollbarTheme: const ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(Palette.edge),
      thickness: WidgetStatePropertyAll(8),
      radius: Radius.circular(4),
    ),
  );
}();

/// The color of a [Result]. There is always a word next to it.
class Dot extends StatelessWidget {
  const Dot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 8,
    child: DecoratedBox(
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}

/// A button that opens a menu.
class MenuButton extends StatelessWidget {
  const MenuButton({
    super.key,
    this.label,
    this.icon,
    required this.tooltip,
    required this.children,
    this.isEnabled = true,
  });

  /// Without a label only [icon] is shown.
  final String? label;
  final IconData? icon;
  final String tooltip;
  final List<Widget> children;
  final bool isEnabled;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    alignmentOffset: const Offset(0, 6),
    menuChildren: children,
    builder: (context, menu, _) {
      final onPressed = isEnabled
          ? () => menu.isOpen ? menu.close() : menu.open()
          : null;
      return label == null
          ? IconButton(tooltip: tooltip, icon: Icon(icon), onPressed: onPressed)
          : OutlinedButton(
              onPressed: onPressed,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  Text(label!),
                  const Icon(Icons.arrow_drop_down, size: 18),
                ],
              ),
            );
    },
  );
}

String formatBytes(int bytes) => switch (bytes) {
  < 1024 => '$bytes B',
  < 1024 * 1024 => '${(bytes / 1024).toStringAsFixed(1)} KB',
  _ => '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB',
};

/// "0.6 s", or with [digits] more exact.
String formatTook(int? milliseconds, {int digits = 1}) =>
    switch (milliseconds) {
      null => '',
      < 50 when digits == 1 => '<0.1 s',
      final time => '${(time / 1000).toStringAsFixed(digits)} s',
    };

String formatTime(DateTime time) {
  String two(int value) => '$value'.padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

void showMessage(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
