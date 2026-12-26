import 'package:material_ui/material_ui.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';

/// Reads all fields of [form]. If one can not be read, scrolls to it and returns
/// `false`.
bool readFields(GlobalKey<FormState> form) {
  final invalid = form.currentState!.validateGranularly();
  if (invalid.isEmpty) return true;
  // The error is below the text, and there only after the next layout.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!invalid.first.mounted) return;
    Scrollable.ensureVisible(invalid.first.context, alignment: 1);
  });
  return false;
}

/// Has to be in a [Form]; see [readFields].
class InspectorDialogTextField extends StatelessWidget {
  const InspectorDialogTextField({
    super.key,
    required this.text,
    required this.onRead,
    this.readOnly = false,
    this.note,
  });

  /// The text at the start.
  final String text;

  /// Gets the text of the field. The message of a [FormatException] is shown as
  /// its error.
  final ValueChanged<String> onRead;
  final bool readOnly;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final isDarkMode = InspectorController().isDarkMode;
    final fillColor = isDarkMode
        ? const Color.fromARGB(255, 19, 19, 19)
        : const Color.fromARGB(255, 235, 235, 235);
    return TextFormField(
      decoration: InputDecoration(
        filled: true,
        fillColor: fillColor,
        border: const OutlineInputBorder(borderSide: BorderSide.none),
        helperText: note,
        helperMaxLines: 10,
        errorMaxLines: 3,
      ),
      maxLines: null,
      minLines: 2,
      scrollPhysics: const NeverScrollableScrollPhysics(),
      initialValue: text,
      readOnly: readOnly,
      autovalidateMode: AutovalidateMode.onUserInteractionIfError,
      validator: (value) {
        try {
          onRead(value!);
          return null;
        } on FormatException catch (error) {
          return error.message;
        }
      },
    );
  }
}
