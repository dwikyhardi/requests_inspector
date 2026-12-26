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

  /// The saved address and name that were filled in last.
  (String?, String?)? _filled;

  /// Shows the form although the phone remembers a computer.
  bool _isEditing = false;

  LiveViewer get _viewer => InspectorController().liveViewer;

  @override
  void initState() {
    super.initState();
    InspectorController().addListener(_useLink);
    _viewer.addListener(_fillFromSaved);
    _fillFromSaved();
    _useLink();
  }

  @override
  void dispose() {
    InspectorController().removeListener(_useLink);
    _viewer.removeListener(_fillFromSaved);
    _address.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  void _useLink() {
    final link = InspectorController().liveViewerLink;
    if (link == null) return;
    InspectorController().liveViewerLink = null;
    setState(() => _fillFrom(link));
  }

  /// So that nobody has to type the address and the name twice. While the
  /// person edits them, only when they were not known before.
  void _fillFromSaved() {
    final saved = (_viewer.savedAddress, _viewer.savedPhoneName);
    if (_isEditing && saved == _filled) return;
    _filled = saved;
    if (_address.text.isEmpty) _address.text = _viewer.savedAddress ?? '';
    if (_name.text.isEmpty) _name.text = _viewer.savedPhoneName ?? '';
  }

  void _fillFrom(String link) {
    try {
      final (:address, :code) = LiveViewer.parseLink(link);
      _address.text = address;
      _code.text = code;
      _isEditing = true;
      _error = null;
    } on LiveViewerException catch (error) {
      _error = error.message;
    }
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    await _run(
      () => _code.text.trim().isEmpty && _viewer.canReconnect
          ? _viewer.reconnect(address: _address.text, phoneName: _name.text)
          : _viewer.connect(
              address: _address.text,
              code: _code.text,
              phoneName: _name.text,
            ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
      if (!mounted) return;
      _code.clear();
      setState(() => _isEditing = false);
    } on LiveViewerException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  void _edit() {
    _address.text = _viewer.savedAddress ?? '';
    _name.text = _viewer.savedPhoneName ?? '';
    _code.clear();
    setState(() {
      _error = null;
      _isEditing = true;
    });
  }

  void _forget() {
    _address.clear();
    _name.clear();
    _run(_viewer.forget);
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
            _ when _isEditing => _buildForm(),
            LiveViewerStatus.off || LiveViewerStatus.connecting =>
              _viewer.canReconnect ? _buildSaved() : _buildForm(),
            _ => _buildConnection(),
          },
        ],
      ),
    );
  }

  bool get _isConnecting => _viewer.status == LiveViewerStatus.connecting;

  Widget _buildError() {
    final error = _error ?? _viewer.error;
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Text(
        error,
        style: TextStyle(
          color: widget.isDarkMode ? Colors.red[300] : Colors.red[800],
        ),
      ),
    );
  }

  Widget _buildTextButton(String text, VoidCallback onPressed) => TextButton(
    style: TextButton.styleFrom(
      foregroundColor: widget.isDarkMode ? Colors.white : Colors.black87,
    ),
    onPressed: _isConnecting ? null : onPressed,
    child: Text(text),
  );

  /// The computer this phone remembers.
  List<Widget> _buildSaved() {
    final name = _viewer.savedPhoneName ?? '';
    return [
      Text(
        'Not connected to ${_viewer.computerName}',
        style: const TextStyle(fontSize: 18.0, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8.0),
      Text('Address: ${_viewer.savedAddress}'),
      if (name.isNotEmpty) Text('Name of this phone: $name'),
      const SizedBox(height: 16.0),
      _buildError(),
      ElevatedButton(
        style: _buttonStyle,
        onPressed: _isConnecting ? null : () => _run(_viewer.reconnect),
        child: Text(_isConnecting ? 'Connecting…' : 'Reconnect'),
      ),
      _buildTextButton('Edit', _edit),
      _buildTextButton('Forget this computer', _forget),
    ];
  }

  List<Widget> _buildForm() {
    final canReconnect = _viewer.canReconnect;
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
        enabled: !_isConnecting,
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
        enabled: !_isConnecting,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        decoration: InputDecoration(
          labelText: canReconnect ? 'Code, only for another computer' : 'Code',
          hintText: 'XXXX-XXXX-XXXX-XXXX-XXXX',
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _connect(),
      ),
      const SizedBox(height: 12.0),
      TextField(
        controller: _name,
        enabled: !_isConnecting,
        maxLength: 40,
        decoration: const InputDecoration(
          labelText: 'Name of this phone on the computer (optional)',
          border: OutlineInputBorder(),
        ),
      ),
      _buildError(),
      ElevatedButton(
        style: _buttonStyle,
        onPressed: _isConnecting ? null : _connect,
        child: Text(_isConnecting ? 'Connecting…' : 'Connect'),
      ),
      if (_isEditing && canReconnect)
        _buildTextButton('Cancel', () => setState(() => _isEditing = false)),
    ];
  }

  List<Widget> _buildConnection() {
    final isConnected = _viewer.isConnected;
    final isWaiting = _viewer.isWaitingForViewer;
    final dropped = _viewer.droppedCount;
    final waiting = _viewer.waitingCount == 1
        ? '1 request is waiting. It is sent when'
        : '${_viewer.waitingCount} requests are waiting. They are sent when';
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
                  : isWaiting
                  ? 'Waiting for ${_viewer.computerName}'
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
        _viewer.isSending
            ? 'New requests are sent to this computer as they happen.'
            : isConnected
            ? '$waiting the viewer is open in a browser there.'
            : '$waiting the computer can be reached again.',
      ),
      if (isWaiting)
        const Text('Start requests_inspector_viewer there to connect.'),
      if (dropped > 0)
        Text(
          '${dropped == 1 ? '1 older request was' : '$dropped older requests were'} '
          'dropped, because only '
          '${_viewer.maxQueueLength} requests or '
          '${_viewer.maxQueueBytes ~/ (1024 * 1024)} MB can wait.',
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
          _viewer.pausedCount == 1
              ? '1 paused on the computer. It continues by itself if nobody '
                    'answers.'
              : '${_viewer.pausedCount} paused on the computer. They continue by '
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
      _buildError(),
      ElevatedButton(
        style: _buttonStyle,
        onPressed: () => _run(_viewer.disconnect),
        child: const Text('Disconnect'),
      ),
      _buildTextButton('Edit', _edit),
    ];
  }

  ButtonStyle get _buttonStyle => ElevatedButton.styleFrom(
    backgroundColor: widget.isDarkMode ? Colors.white : Colors.black87,
    foregroundColor: widget.isDarkMode ? Colors.black : Colors.white,
  );
}

const _changedColor = Color(0xFFC77DBB);

const _actionStyle = TextStyle(
  color: Color(0xFFE0A9D7),
  fontWeight: FontWeight.bold,
);

/// Shows on top of the app that its requests go to a computer, or are changed
/// by it. The person can move it, and hide it while nothing is changed.
class LiveViewerChip extends StatefulWidget {
  const LiveViewerChip({super.key});

  @override
  State<LiveViewerChip> createState() => _LiveViewerChipState();
}

class _LiveViewerChipState extends State<LiveViewerChip> {
  final _chip = GlobalKey();

  /// From -1 to 1, so it stays on the screen when the phone is turned.
  Alignment _position = Alignment.bottomLeft;
  bool _isHidden = false;

  void _move(Offset delta, Size space) {
    final free = space - _chip.currentContext!.size! as Offset;
    double moved(double from, double by, double free) =>
        free <= 0 ? from : (from + by * 2 / free).clamp(-1.0, 1.0);
    setState(() {
      _position = Alignment(
        moved(_position.x, delta.dx, free.dx),
        moved(_position.y, delta.dy, free.dy),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final viewer = InspectorController().liveViewer;
    return ListenableBuilder(
      listenable: viewer,
      builder: (context, _) {
        final isOff =
            !viewer.isConnected &&
            viewer.status != LiveViewerStatus.reconnecting;
        // A new connection shows it again.
        if (isOff) _isHidden = false;
        final isChanging =
            viewer.activeRules.isNotEmpty || viewer.pausedCount > 0;
        final isShown =
            !isOff && !viewer.isWaitingForViewer && (isChanging || !_isHidden);
        final notice = viewer.rulesNotice;
        if (!isShown && notice == null) return const SizedBox.shrink();
        return SafeArea(
          minimum: const EdgeInsets.all(8.0),
          child: DefaultTextStyle(
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.0,
              decoration: TextDecoration.none,
            ),
            child: Stack(
              children: [
                if (isShown)
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, space) => Align(
                        alignment: _position,
                        child: GestureDetector(
                          key: _chip,
                          onPanUpdate: (details) =>
                              _move(details.delta, space.biggest),
                          child: _buildChip(viewer, isChanging: isChanging),
                        ),
                      ),
                    ),
                  ),
                if (notice != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: _RulesNotice(
                      notice: notice,
                      onClose: viewer.dismissRulesNotice,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildChip(LiveViewer viewer, {required bool isChanging}) {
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
        // Lets the app shine through, unless what it shows may not be real.
        color: Color(isChanging ? 0xE6202020 : 0x80202020),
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
            padding: EdgeInsets.fromLTRB(
              14,
              12,
              isChanging && !hasRules ? 14 : 6,
              12,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: hasRules ? 160.0 : 220.0),
              child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          if (hasRules)
            _ChipButton(
              onTap: viewer.turnOffRules,
              padding: const EdgeInsets.fromLTRB(6, 12, 14, 12),
              child: const Text('Turn off', style: _actionStyle),
            )
          else if (!isChanging)
            _ChipButton(
              onTap: () => setState(() => _isHidden = true),
              label: 'Hide',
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
          child: const Text('OK', style: _actionStyle),
        ),
      ],
    ),
  );
}
