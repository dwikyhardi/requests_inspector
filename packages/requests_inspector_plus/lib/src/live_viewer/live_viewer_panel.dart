import 'package:material_ui/material_ui.dart';

import '../inspector_controller.dart';
import 'live_viewer.dart';

/// The inspector tab that connects the app to a computer.
class LiveViewerPanel extends StatefulWidget {
  const LiveViewerPanel({super.key, required this.isDarkMode});

  final bool isDarkMode;

  @override
  State<LiveViewerPanel> createState() => _LiveViewerPanelState();
}

class _LiveViewerPanelState extends State<LiveViewerPanel> {
  final _address = TextEditingController();
  final _code = TextEditingController();
  final _name = TextEditingController();
  String? _error;

  LiveViewer get _viewer => InspectorController().liveViewer;

  @override
  void initState() {
    super.initState();
    InspectorController().addListener(_useLink);
    _useLink();
  }

  @override
  void dispose() {
    InspectorController().removeListener(_useLink);
    _address.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  void _useLink() {
    final link = InspectorController().liveViewerLink;
    if (link == null) return;
    InspectorController().liveViewerLink = null;
    _fillFrom(link);
  }

  void _fillFrom(String link) {
    try {
      final (:address, :code) = LiveViewer.parseLink(link);
      _address.text = address;
      _code.text = code;
    } on LiveViewerException catch (error) {
      _error = error.message;
    }
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    setState(() => _error = null);
    try {
      await _viewer.connect(
        address: _address.text,
        code: _code.text,
        phoneName: _name.text,
      );
      if (mounted) _code.clear();
    } on LiveViewerException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewer,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          if (_viewer.rulesNotice case final notice?) ...[
            _RulesNotice(notice: notice, onClose: _viewer.dismissRulesNotice),
            const SizedBox(height: 16.0),
          ],
          ...switch (_viewer.status) {
            LiveViewerStatus.off || LiveViewerStatus.connecting => _buildForm(),
            _ => _buildConnection(),
          },
        ],
      ),
    );
  }

  List<Widget> _buildForm() {
    final isConnecting = _viewer.status == LiveViewerStatus.connecting;
    final error = _error ?? _viewer.error;
    return [
      const Text(
        'See these requests live on a computer',
        style: TextStyle(fontSize: 18.0, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8.0),
      const Text(
        'Run requests_inspector_viewer on the computer, then type the address '
        'and the code it shows. The computer gets everything this inspector '
        'shows, including tokens, over an encrypted connection.',
      ),
      const SizedBox(height: 16.0),
      TextField(
        controller: _address,
        enabled: !isConnecting,
        autocorrect: false,
        keyboardType: TextInputType.url,
        decoration: const InputDecoration(
          labelText: 'Address, or the link from the viewer',
          hintText: '192.168.1.5:${LiveViewer.defaultPort}',
          border: OutlineInputBorder(),
        ),
        onChanged: (text) {
          if (text.trim().startsWith('${LiveViewer.linkScheme}:')) {
            setState(() => _fillFrom(text));
          }
        },
      ),
      const SizedBox(height: 12.0),
      TextField(
        controller: _code,
        enabled: !isConnecting,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        decoration: const InputDecoration(
          labelText: 'Code',
          hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => _connect(),
      ),
      const SizedBox(height: 12.0),
      TextField(
        controller: _name,
        enabled: !isConnecting,
        maxLength: 40,
        decoration: const InputDecoration(
          labelText: 'Name of this phone on the computer (optional)',
          border: OutlineInputBorder(),
        ),
      ),
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12.0),
          child: Text(
            error,
            style: TextStyle(
              color: widget.isDarkMode ? Colors.red[300] : Colors.red[800],
            ),
          ),
        ),
      ElevatedButton(
        style: _buttonStyle,
        onPressed: isConnecting ? null : _connect,
        child: Text(isConnecting ? 'Connecting…' : 'Connect'),
      ),
    ];
  }

  List<Widget> _buildConnection() {
    final isConnected = _viewer.isConnected;
    final dropped = _viewer.droppedCount;
    return [
      Row(
        children: [
          Icon(
            isConnected ? Icons.computer : Icons.sync_problem,
            color: isConnected ? Colors.green : Colors.orange,
          ),
          const SizedBox(width: 12.0),
          Expanded(
            child: Text(
              isConnected
                  ? 'Connected to ${_viewer.computerName}'
                  : 'Reconnecting to ${_viewer.computerName}…',
              style: const TextStyle(
                fontSize: 18.0,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8.0),
      Text(
        isConnected
            ? 'New requests are sent to this computer as they happen.'
            : '${_viewer.waitingCount} requests are waiting. They are sent when '
                  'the computer can be reached again.',
      ),
      if (dropped > 0)
        Text(
          '$dropped older requests were dropped, because only '
          '${_viewer.maxQueueLength} can wait.',
          style: const TextStyle(color: Colors.orange),
        ),
      const SizedBox(height: 8.0),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Control from computer'),
        subtitle: const Text(
          'Lets the computer pause, change, fake, redirect, slow down and '
          'repeat requests of this app.',
        ),
        activeThumbColor: Colors.green,
        value: _viewer.allowsControl,
        onChanged: (value) => _viewer.allowsControl = value,
      ),
      if (_viewer.pausedCount > 0)
        Text(
          '${_viewer.pausedCount} paused on the computer. They continue by '
          'themselves if nobody answers.',
        ),
      if (_viewer.activeRules case final rules when rules.isNotEmpty) ...[
        const SizedBox(height: 8.0),
        const Text(
          'The computer changes these requests',
          style: TextStyle(fontSize: 16.0, fontWeight: FontWeight.bold),
        ),
        for (final rule in rules)
          Padding(
            padding: const EdgeInsets.only(top: 4.0),
            child: Text('${rule.label}: ${rule.match}'),
          ),
        const SizedBox(height: 8.0),
        ElevatedButton(
          style: _buttonStyle,
          onPressed: _viewer.turnOffRules,
          child: const Text('Turn all of this off'),
        ),
      ],
      const SizedBox(height: 16.0),
      ElevatedButton(
        style: _buttonStyle,
        onPressed: _viewer.disconnect,
        child: const Text('Disconnect'),
      ),
    ];
  }

  ButtonStyle get _buttonStyle => ElevatedButton.styleFrom(
    backgroundColor: widget.isDarkMode ? Colors.white : Colors.black87,
    foregroundColor: widget.isDarkMode ? Colors.black : Colors.white,
  );
}

const _changedColor = Color(0xFFC77DBB);

/// Shows on top of the app that its requests go to a computer, or are changed
/// by it.
class LiveViewerChip extends StatelessWidget {
  const LiveViewerChip({super.key});

  @override
  Widget build(BuildContext context) {
    final viewer = InspectorController().liveViewer;
    return ListenableBuilder(
      listenable: viewer,
      builder: (context, _) {
        final isShown =
            viewer.isConnected ||
            viewer.status == LiveViewerStatus.reconnecting;
        final notice = viewer.rulesNotice;
        if (!isShown && notice == null) return const SizedBox.shrink();
        return SafeArea(
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: DefaultTextStyle(
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.0,
                  decoration: TextDecoration.none,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8.0,
                  children: [
                    if (notice != null)
                      _RulesNotice(
                        notice: notice,
                        onClose: viewer.dismissRulesNotice,
                      ),
                    if (isShown) _buildChip(viewer),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildChip(LiveViewer viewer) {
    final isConnected = viewer.isConnected;
    final hasRules = viewer.activeRules.isNotEmpty;
    final text = viewer.pausedCount > 0
        ? 'Paused on ${viewer.computerName}'
        : hasRules
        ? 'Changed by ${viewer.computerName}'
        : isConnected
        ? 'Live on ${viewer.computerName}'
        : 'Reconnecting to ${viewer.computerName}';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xE6202020),
        borderRadius: BorderRadius.circular(20.0),
        border: Border.all(
          color: hasRules
              ? _changedColor
              : isConnected
              ? Colors.green
              : Colors.orange,
          width: 1.5,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ChipButton(
            onTap: InspectorController().showLiveViewer,
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: hasRules ? 160.0 : 220.0),
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          if (hasRules)
            _ChipButton(
              onTap: viewer.turnOffRules,
              padding: const EdgeInsets.fromLTRB(6, 12, 14, 12),
              child: const Text(
                'Turn off',
                style: TextStyle(
                  color: Color(0xFFE0A9D7),
                  fontWeight: FontWeight.bold,
                ),
              ),
            )
          else
            _ChipButton(
              onTap: viewer.disconnect,
              label: 'Disconnect from the computer',
              padding: const EdgeInsets.fromLTRB(6, 10, 14, 10),
              child: const Icon(Icons.close, size: 20.0, color: Colors.white),
            ),
        ],
      ),
    );
  }
}

class _ChipButton extends StatelessWidget {
  const _ChipButton({
    required this.onTap,
    required this.padding,
    required this.child,
    this.label,
  });

  final VoidCallback onTap;
  final EdgeInsets padding;
  final Widget child;
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// Requests that were faked or redirected a moment ago are real again, so this
/// stays until somebody has read it.
class _RulesNotice extends StatelessWidget {
  const _RulesNotice({required this.notice, required this.onClose});

  final String notice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xF2202020),
      borderRadius: BorderRadius.circular(8.0),
      border: Border.all(color: _changedColor, width: 1.5),
    ),
    child: Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
            child: Text(notice, style: const TextStyle(color: Colors.white)),
          ),
        ),
        _ChipButton(
          onTap: onClose,
          padding: const EdgeInsets.fromLTRB(6, 12, 14, 12),
          child: const Text(
            'OK',
            style: TextStyle(
              color: Color(0xFFE0A9D7),
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    ),
  );
}
