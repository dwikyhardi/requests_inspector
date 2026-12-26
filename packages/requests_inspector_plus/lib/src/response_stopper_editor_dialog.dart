import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:requests_inspector_plus/requests_inspector_plus.dart';

import 'helpers/editable_text.dart';
import 'shared_widgets/inspector_dialog_text_field.dart';
import 'shared_widgets/stopper_dialog_frame.dart';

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
  late int _statusCode;
  dynamic _headers;
  dynamic _responseBody;

  void _receive() {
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
    return StopperDialogFrame(
      action: 'Receive',
      onPressed: _receive,
      children: [
        _buildStatusCodeField(),
        const SizedBox(height: 16.0),
        _buildResponseBodyField(),
        const SizedBox(height: 16.0),
        _buildHeadersField(),
        const SizedBox(height: 8.0),
      ],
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
            color: StopperDialogFrame.fieldColor,
            border: Border.all(color: Colors.grey[600]!),
          ),
          child: TextFormField(
            initialValue: '${widget.responseDetails.statusCode}',
            style: TextStyle(color: StopperDialogFrame.foregroundColor),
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
