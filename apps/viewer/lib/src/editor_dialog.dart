import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'dialogs.dart';
import 'export.dart';
import 'lines.dart';
import 'model.dart';
import 'style.dart';

/// Edits a paused request or response, or a request to send again. Only the
/// parts that changed go to the phone, which keeps every masked value that was
/// left alone.
Future<void> showEditor(
  BuildContext context,
  ViewerModel model,
  Entry entry,
  List<String> parts,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => EditorDialog(model, entry, parts),
);

class EditorDialog extends StatefulWidget {
  const EditorDialog(this.model, this.entry, this.parts, {super.key});

  final ViewerModel model;
  final Entry entry;
  final List<String> parts;

  @override
  State<EditorDialog> createState() => _EditorDialogState();
}

/// One editable part, as text.
class _Part {
  _Part(this.name, this.label, String json)
    : isText = json.startsWith('"'),
      isForm = isFormData(json),
      isTooLarge = json.length > _maxLength,
      controller = TextEditingController(
        text: json == 'null' || json.length > _maxLength
            ? ''
            : json.startsWith('"')
            ? jsonDecode(json) as String
            : Lines.json(json).format(),
      ) {
    _before = controller.text;
  }

  /// A text field gets slow with more.
  static const _maxLength = 200000;

  final String name;
  final String label;

  /// The part is text instead of JSON.
  final bool isText;
  final bool isForm;
  final bool isTooLarge;
  final TextEditingController controller;
  late final String _before;
  String? error;

  bool get isChanged => controller.text != _before;

  /// The new value as JSON text. Sets [error] when it is not valid.
  String? get json {
    error = null;
    final text = controller.text;
    if (isText) return jsonEncode(text);
    if (text.trim().isEmpty) return 'null';
    try {
      jsonDecode(text);
      return text;
    } on FormatException catch (exception) {
      // There was no body, so any text is a new one.
      if (_before.isEmpty && name == 'requestBody') return jsonEncode(text);
      error = 'This is not valid JSON: ${exception.message}';
      return null;
    }
  }
}

class _EditorDialogState extends State<EditorDialog> {
  late final _paused = switch (widget.entry) {
    final PausedEntry entry => entry,
    _ => null,
  };
  late final _isResponse = _paused?.isResponse ?? false;
  late final List<_Part> _parts = _isResponse
      ? [
          _Part('responseHeaders', 'Headers', widget.parts[4]),
          _Part('responseBody', 'Response body', widget.parts[5]),
        ]
      : [
          _Part('headers', 'Headers', widget.parts[0]),
          _Part('queryParameters', 'Query parameters', widget.parts[1]),
          if (widget.entry.operation != null && !isFormData(widget.parts[2]))
            _Part('graphqlRequestVars', 'Variables', widget.parts[3]),
          _Part('requestBody', 'Request body', widget.parts[2]),
        ];
  late String _method = widget.entry.method;
  late final _url = TextEditingController(text: widget.entry.url);
  late final _status = TextEditingController(
    text: '${widget.entry.status ?? ''}',
  );
  String? _error;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    if (_paused case final paused?) widget.model.hold(paused);
  }

  @override
  void dispose() {
    _url.dispose();
    _status.dispose();
    for (final part in _parts) {
      part.controller.dispose();
    }
    super.dispose();
  }

  Map<String, String>? _edits() {
    final edits = <String, String>{};
    var isValid = true;
    for (final part in _parts.where((part) => part.isChanged)) {
      final json = part.json;
      if (json == null) {
        isValid = false;
      } else {
        edits[part.name] = json;
      }
    }
    if (_isResponse) {
      final status = int.tryParse(_status.text.trim());
      if (status == null || status < 100 || status > 599) {
        _error = 'The status must be a number from 100 to 599.';
        isValid = false;
      } else if (status != widget.entry.status) {
        edits['statusCode'] = '$status';
      }
    } else {
      final url = _url.text.trim();
      if (_method != widget.entry.method) {
        edits['requestMethod'] = jsonEncode(_method);
      }
      if (url != widget.entry.url) edits['url'] = jsonEncode(url);
    }
    return isValid ? edits : null;
  }

  Future<void> _send() async {
    setState(() => _error = null);
    final edits = _edits();
    if (edits == null) return setState(() {});

    final Future<String?> answer;
    if (_paused case final paused?) {
      answer = widget.model.resume(paused, edits);
    } else {
      final isConfirmed = await confirmSendAgain(
        context,
        method: _method,
        address: fullAddress(
          _url.text.trim(),
          edits['queryParameters'] ?? widget.parts[1],
        ),
        phone: widget.model.sourceOf(widget.entry)?.name ?? 'The phone',
      );
      if (!isConfirmed || !mounted) return;
      answer = widget.model.sendAgain(widget.entry, edits);
    }
    setState(() => _isSending = true);
    final error = await answer;
    if (!mounted) return;
    if (error == null) return Navigator.pop(context);
    setState(() {
      _isSending = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.model,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final current = widget.model.paused
          .where((paused) => paused.key == _paused?.key)
          .firstOrNull;
      final isGone = _paused != null && current == null && !_isSending;
      return AlertDialog(
        title: Text(
          _paused == null
              ? 'Edit and send again'
              : _isResponse
              ? 'Edit the response'
              : 'Edit the request',
        ),
        content: SizedBox(
          width: 760,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 16,
              children: [
                if (current != null)
                  EverySecond(
                    builder: (_) => Text(
                      'Continues unchanged in ${timeUntil(current.expiresAt)}',
                    ),
                  ),
                if (isGone)
                  Text(
                    'This one already continued, so it can not be changed any '
                    'more.',
                    style: TextStyle(color: colors.error),
                  ),
                const Text(
                  'A masked value such as *** that you leave alone keeps its '
                  'real value on the phone.',
                ),
                if (_isResponse)
                  TextField(
                    controller: _status,
                    decoration: const InputDecoration(labelText: 'Status'),
                  )
                else
                  Row(
                    spacing: 8,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 130,
                        child: DropdownButtonFormField<String>(
                          initialValue: _method,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Method',
                          ),
                          items: [
                            for (final method in {...editableMethods, _method})
                              DropdownMenuItem(
                                value: method,
                                child: Text(method),
                              ),
                          ],
                          onChanged: (value) => _method = value ?? _method,
                        ),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _url,
                          style: monospace,
                          maxLines: null,
                          inputFormatters: [
                            FilteringTextInputFormatter.singleLineFormatter,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Address without query parameters',
                          ),
                        ),
                      ),
                    ],
                  ),
                for (final part in _parts) _field(part),
                if (_error case final error?)
                  Text(error, style: TextStyle(color: colors.error)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_paused == null || isGone ? 'Close' : 'Back'),
          ),
          FilledButton(
            onPressed: isGone || _isSending ? null : _send,
            child: Text(
              _paused == null ? 'Send again…' : 'Continue with changes',
            ),
          ),
        ],
      );
    },
  );

  Widget _field(_Part part) {
    final isCut = widget.entry.cut.contains(part.name);
    if (part.isForm || part.isTooLarge || isCut) {
      return Text(
        part.isForm
            ? '${part.label}: form data can not be edited here. It is sent '
                  'unchanged.'
            : '${part.label}: too large to edit here. It is sent unchanged.',
      );
    }
    return TextField(
      controller: part.controller,
      style: monospace,
      minLines: 2,
      maxLines: 14,
      decoration: InputDecoration(
        labelText: '${part.label} (${part.isText ? 'text' : 'JSON'})',
        alignLabelWithHint: true,
        errorText: part.error,
        errorMaxLines: 3,
      ),
    );
  }
}
