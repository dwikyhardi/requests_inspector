import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'model.dart';
import 'style.dart';

/// Rebuilds every second, for a countdown.
class EverySecond extends StatefulWidget {
  const EverySecond({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  State<EverySecond> createState() => _EverySecondState();
}

class _EverySecondState extends State<EverySecond> {
  late final _timer = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// "4:05" until [time].
String timeUntil(DateTime time) {
  final left = time.difference(DateTime.now());
  if (left.isNegative) return '0:00';
  return '${left.inMinutes}:${'${left.inSeconds % 60}'.padLeft(2, '0')}';
}

/// The address, code and QR code a phone needs.
class PairingPanel extends StatelessWidget {
  const PairingPanel(this.model, {super.key});

  final ViewerModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final pairing = model.pairing;
      if (pairing == null) return const SizedBox();
      return EverySecond(
        builder: (context) {
          final isOpen =
              pairing.isOpen && pairing.expiresAt.isAfter(DateTime.now());
          return Wrap(
            spacing: 32,
            runSpacing: 24,
            children: [
              SizedBox(
                width: 380,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'In the app on the phone, open the inspector, choose '
                      '"Show on a computer" and type the address and the code. '
                      'The phone must be in the same network as this computer.',
                    ),
                    const SizedBox(height: 16),
                    const _Label('Address'),
                    for (final address in pairing.addresses)
                      SelectableText(
                        address,
                        style: monospace.copyWith(fontSize: 18),
                      ),
                    if (pairing.addresses.isEmpty)
                      const Text('This computer is not in a network.'),
                    const SizedBox(height: 16),
                    const _Label('Code'),
                    if (isOpen) ...[
                      SelectableText(
                        pairing.code,
                        style: monospace.copyWith(fontSize: 18),
                      ),
                      Text('Works for ${timeUntil(pairing.expiresAt)}'),
                    ] else
                      Text(
                        pairing.isLocked
                            ? 'Too many wrong codes were tried.'
                            : 'The code has expired.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: model.newCode,
                      child: const Text('New code'),
                    ),
                    if (pairing.knownPhones.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const _Label('Phones that need no code'),
                      for (final phone in pairing.knownPhones)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                phone.isConnected
                                    ? '${phone.name} (connected)'
                                    : phone.name,
                              ),
                            ),
                            TextButton(
                              onPressed: () => model.forgetPhone(phone.id),
                              child: Text(
                                'Forget',
                                semanticsLabel: 'Forget ${phone.name}',
                              ),
                            ),
                          ],
                        ),
                      const Text(
                        'On the phone, "Reconnect" is enough. The address and '
                        'the name can be changed there too.',
                        style: smallText,
                      ),
                    ],
                  ],
                ),
              ),
              if (isOpen && pairing.qrRows.isNotEmpty)
                SizedBox(
                  width: 220,
                  child: Column(
                    children: [
                      Semantics(
                        label: 'QR code with the address and the code',
                        image: true,
                        child: CustomPaint(
                          size: const Size.square(220),
                          painter: _QrPainter(pairing.qrRows),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Opens the app and fills this in, when the developer '
                        'set up the link.',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      );
    },
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: Theme.of(context).textTheme.labelLarge);
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.rows);

  final List<String> rows;

  @override
  void paint(Canvas canvas, Size size) {
    // Dark on white with a border of four, also in the dark theme: scanners
    // need it.
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final unit = size.width / (rows.length + 8);
    final dark = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (final (y, row) in rows.indexed) {
      for (var x = 0; x < row.length; x++) {
        if (row[x] == '1') {
          canvas.drawRect(
            Rect.fromLTWH((x + 4) * unit, (y + 4) * unit, unit, unit),
            dark,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter oldPainter) => oldPainter.rows != rows;
}

Future<void> showPairing(BuildContext context, ViewerModel model) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connect a phone'),
        content: SingleChildScrollView(child: PairingPanel(model)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );

Future<bool> _ask(
  BuildContext context, {
  required String title,
  required Widget content,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(child: content),
        ),
        actions: [
          TextButton(
            // Enter must never confirm by accident.
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Sending again can repeat a real action, so it always asks first.
Future<bool> confirmSendAgain(
  BuildContext context, {
  required String method,
  required String address,
  required String phone,
}) => _ask(
  context,
  title: 'Send this request again?',
  action: 'Send again',
  content: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      SelectableText('$method $address', style: monospace),
      const SizedBox(height: 16),
      Text(
        '$phone sends it to the real server. That can repeat a real action, '
        'such as a payment or a message.',
      ),
    ],
  ),
);

Future<bool> confirmSave(BuildContext context, {required String what}) => _ask(
  context,
  title: 'This file may contain secrets',
  action: 'Save file',
  content: Text(
    'It will hold $what as readable text, with everything the app sent and '
    'received: passwords, tokens and personal data that the app did not mask. '
    'Keep the file private and delete it when you no longer need it.',
  ),
);

/// Chooses what one phone pauses, like the Stopper on the phone itself.
Future<void> showStopper(
  BuildContext context,
  ViewerModel model,
  Source source,
) => showDialog<void>(
  context: context,
  builder: (context) => _StopperDialog(model, source),
);

class _StopperDialog extends StatefulWidget {
  const _StopperDialog(this.model, this.source);

  final ViewerModel model;
  final Source source;

  @override
  State<_StopperDialog> createState() => _StopperDialogState();
}

class _StopperDialogState extends State<_StopperDialog> {
  late bool _requests = widget.source.pause['requests'] == true;
  late bool _responses = widget.source.pause['responses'] == true;
  late String? _method = widget.source.pause['method'] as String?;
  late final _url = TextEditingController(
    text: widget.source.pause['url'] as String? ?? '',
  );
  late final _status = TextEditingController(
    text: '${widget.source.pause['status'] ?? ''}',
  );

  @override
  void dispose() {
    _url.dispose();
    _status.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Pause and edit on ${widget.source.name}'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'A paused request waits for you. After one minute without an '
              'answer it continues unchanged.',
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause requests before they are sent'),
              value: _requests,
              onChanged: (value) => setState(() => _requests = value),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause responses before the app gets them'),
              value: _responses,
              onChanged: (value) => setState(() => _responses = value),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _url,
              decoration: const InputDecoration(
                labelText: 'Only when the address contains (optional)',
              ),
            ),
            const SizedBox(height: 16),
            Row(
              spacing: 16,
              children: [
                Expanded(
                  child: DropdownButtonFormField<String?>(
                    initialValue: _method,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Method of requests',
                    ),
                    items: [
                      const DropdownMenuItem(child: Text('All')),
                      for (final method in editableMethods)
                        DropdownMenuItem(value: method, child: Text(method)),
                    ],
                    onChanged: (value) => _method = value,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _status,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Status of responses',
                      hintText: 'All',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          widget.model.setPause(widget.source, {
            'requests': _requests,
            'responses': _responses,
            'method': _method,
            'url': _url.text.trim(),
            'status': int.tryParse(_status.text),
          });
          Navigator.pop(context);
        },
        child: const Text('Apply'),
      ),
    ],
  );
}

Future<void> showShortcuts(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Keyboard shortcuts'),
    content: Table(
      defaultColumnWidth: const IntrinsicColumnWidth(),
      children: [
        for (final (keys, action) in const [
          ('↑  ↓', 'Move through the list, or to another row of the timeline'),
          ('←  →', 'Move in time on the timeline'),
          ('Page up, Page down', 'Move by ten'),
          ('Home, End', 'Go to the first or the last'),
          ('/  or  Ctrl/⌘ F', 'Search'),
          ('T', 'Change between list and timeline'),
          ('C', 'Copy as cURL'),
          ('P', 'Pause or continue'),
          ('Ctrl/⌘ K', 'Clear'),
          ('Esc', 'Leave the search, close the details'),
          ('?', 'Show these shortcuts'),
        ])
          TableRow(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, 32, 4),
                child: Text(
                  keys,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(action),
              ),
            ],
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => showLicensePage(context: context),
        child: const Text('Licenses'),
      ),
      TextButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);

const editableMethods = ['GET', 'POST', 'PUT', 'PATCH', 'DELETE'];
