import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';

import 'helpers/editable_text.dart';
import 'shared_widgets/inspector_dialog_text_field.dart';

class ResponseStopperEditorDialog extends StatefulWidget {
  const ResponseStopperEditorDialog({
    super.key,
    required this.responseDetails,
  });

  final ResponseDetails responseDetails;

  @override
  State<ResponseStopperEditorDialog> createState() =>
      _ResponseStopperEditorDialogState();
}

class _ResponseStopperEditorDialogState
    extends State<ResponseStopperEditorDialog> {
  final _form = GlobalKey<FormState>();
  late int _statusCode;
  dynamic _headers;
  dynamic _responseBody;

  bool get _isDarkMode => InspectorController().isDarkMode;

  Color get _dialogBackgroundColor =>
      _isDarkMode ? const Color.fromARGB(255, 34, 32, 32) : Colors.white;

  Color get _fieldColor => _isDarkMode
      ? const Color.fromARGB(255, 19, 19, 19)
      : const Color.fromARGB(255, 235, 235, 235);

  Color get _foregroundColor => _isDarkMode ? Colors.white : Colors.black;

  void _receive() {
    if (!readFields(_form)) return;
    Navigator.of(context).pop(
      ResponseDetails(
        url: widget.responseDetails.url,
        statusCode: _statusCode,
        headers: _headers,
        responseBody: _responseBody,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _isDarkMode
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
          backgroundColor: _dialogBackgroundColor,
          content: SizedBox(
            width: MediaQuery.sizeOf(context).width,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildBody(context)),
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                        foregroundColor: _foregroundColor),
                    child: const Text('Receive'),
                    onPressed: _receive,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    return Scrollbar(
      trackVisibility: true,
      thumbVisibility: true,
      // Not a [ListView]: the form reads only the fields that are built.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildStatusCodeField(),
              const SizedBox(height: 16.0),
              _buildResponseBodyField(),
              const SizedBox(height: 16.0),
              _buildHeadersField(),
              const SizedBox(height: 8.0),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusCodeField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Status Code: '),
        const SizedBox(height: 4.0),
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4.0),
            color: _fieldColor,
            border: Border.all(color: Colors.grey[600]!),
          ),
          child: TextFormField(
            initialValue: '${widget.responseDetails.statusCode}',
            style: TextStyle(color: _foregroundColor),
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
            ),
            autovalidateMode: AutovalidateMode.onUserInteractionIfError,
            validator: (value) {
              final statusCode = int.tryParse(value!);
              if (statusCode == null) return 'Enter a status, such as 200.';
              _statusCode = statusCode;
              return null;
            },
          ),
        ),
      ],
    );
  }

  Widget _buildHeadersField() {
    final headers = widget.responseDetails.headers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Response Headers: '),
        const SizedBox(height: 4.0),
        InspectorDialogTextField(
          text: textToEdit(headers),
          onRead: (text) => _headers = readEditedObject(headers, text),
        ),
      ],
    );
  }

  Widget _buildResponseBodyField() {
    final body = widget.responseDetails.responseBody;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Response Body: '),
        const SizedBox(height: 4.0),
        InspectorDialogTextField(
          text: textToEdit(body),
          readOnly: !isEditable(body),
          onRead: (text) => _responseBody = readEdited(body, text),
        ),
      ],
    );
  }
}
