import 'package:dio/dio.dart' show FormData;
import 'package:material_ui/material_ui.dart';

import '../requests_inspector_plus.dart';
import 'helpers/editable_text.dart';
import 'live_viewer/captured_request.dart';
import 'shared_widgets/inspector_dialog_text_field.dart';
import 'shared_widgets/stopper_dialog_frame.dart';

class RequestStopperEditorDialog extends StatefulWidget {
  const RequestStopperEditorDialog({super.key, RequestDetails? requestDetails})
      : _requestDetails = requestDetails;

  final RequestDetails? _requestDetails;

  @override
  State<RequestStopperEditorDialog> createState() =>
      _RequestStopperEditorDialogState();
}

class _RequestStopperEditorDialogState
    extends State<RequestStopperEditorDialog> {
  late RequestMethod? _requestMethod = widget._requestDetails?.requestMethod;
  String? _url;
  dynamic _headers;
  dynamic _queryParameters;
  dynamic _requestBody;

  void _send() {
    Navigator.of(context).pop(
      widget._requestDetails?.copyWith(
        requestMethod: _requestMethod,
        url: _url,
        headers: _headers,
        queryParameters: _queryParameters,
        requestBody: _requestBody,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StopperDialogFrame(
      action: 'Send',
      onPressed: _send,
      children: _buildBody(),
    );
  }

  /// What the text field does not show or can not change.
  String? _noteFor(dynamic body) {
    if (!isEditable(body)) return 'This body can not be edited here.';
    if (body is! FormData || body.files.isEmpty) return null;
    final files = body.files.map((e) => '${e.key} (${e.value.filename})');
    return 'Files, sent unchanged: ${files.join(', ')}';
  }

  List<Widget> _buildBody() {
    final original = widget._requestDetails;
    final body = original?.requestBody;
    return [
      Row(
        children: [
          const Text('Request Method: '),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4.0),
              color: StopperDialogFrame.fieldColor,
            ),
            child: DropdownButton<RequestMethod>(
              dropdownColor: StopperDialogFrame.fieldColor,
              value: _requestMethod,
              underline: const SizedBox(),
              padding: const EdgeInsets.symmetric(horizontal: 8.0),
              onChanged: (value) => setState(() => _requestMethod = value),
              items: RequestMethod.values
                  .map(
                    (e) => DropdownMenuItem(
                      value: e,
                      child: Text(
                        e == widget._requestDetails?.requestMethod
                            ? widget._requestDetails!.methodName
                            : e.name,
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
      const Text('URL: '),
      const SizedBox(height: 4.0),
      InspectorDialogTextField(
        text: original?.url ?? '',
        onRead: (text) => _url = text,
      ),
      const SizedBox(height: 16.0),
      const Text('Headers: '),
      const SizedBox(height: 4.0),
      InspectorDialogTextField(
        text: textToEdit(original?.headers),
        onRead: (text) => _headers = readEditedObject(original?.headers, text),
      ),
      const SizedBox(height: 16.0),
      const Text('Query Parameters: '),
      const SizedBox(height: 4.0),
      InspectorDialogTextField(
        text: textToEdit(original?.queryParameters),
        onRead: (text) => _queryParameters =
            readEditedObject(original?.queryParameters, text),
      ),
      const SizedBox(height: 16.0),
      const Text('Request Body: '),
      const SizedBox(height: 4.0),
      InspectorDialogTextField(
        text: textToEdit(body),
        readOnly: !isEditable(body),
        note: _noteFor(body),
        onRead: (text) => _requestBody = readEditedBody(body, text),
      ),
      const SizedBox(height: 8.0),
    ];
  }
}
