import 'package:material_ui/material_ui.dart';

import '../inspector_controller.dart';
import 'inspector_dialog_text_field.dart';

/// The frame of the dialogs that edit a stopped request or response.
class StopperDialogFrame extends StatefulWidget {
  const StopperDialogFrame({
    super.key,
    required this.action,
    required this.onPressed,
    required this.children,
  });

  final String action;

  /// Called when all fields in [children] could be read.
  final VoidCallback onPressed;
  final List<Widget> children;

  static bool get _isDarkMode => InspectorController().isDarkMode;

  static Color get fieldColor => _isDarkMode
      ? const Color.fromARGB(255, 19, 19, 19)
      : const Color.fromARGB(255, 235, 235, 235);

  static Color get foregroundColor => _isDarkMode ? Colors.white : Colors.black;

  @override
  State<StopperDialogFrame> createState() => _StopperDialogFrameState();
}

class _StopperDialogFrameState extends State<StopperDialogFrame> {
  final _form = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    final isDarkMode = StopperDialogFrame._isDarkMode;
    return Theme(
      data: isDarkMode
          ? ThemeData.dark().copyWith(
              colorScheme: ColorScheme.dark(primary: Colors.grey[800]!),
            )
          : ThemeData.light(),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: AlertDialog(
          title: const Text(
            '🕵',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 32.0),
          ),
          contentPadding: EdgeInsets.zero,
          insetPadding: const EdgeInsets.all(16.0),
          backgroundColor: isDarkMode
              ? const Color.fromARGB(255, 34, 32, 32)
              : Colors.white,
          content: SizedBox(
            width: MediaQuery.sizeOf(context).width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Scrollbar(
                    trackVisibility: true,
                    thumbVisibility: true,
                    // Not a [ListView]: the form reads only the fields that are
                    // built.
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16.0),
                      child: Form(
                        key: _form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: widget.children,
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      foregroundColor: StopperDialogFrame.foregroundColor,
                    ),
                    child: Text(widget.action),
                    onPressed: () {
                      if (readFields(_form)) widget.onPressed();
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
