import 'package:material_ui/material_ui.dart';

import '../../requests_inspector_plus.dart';
import '../helpers/inspector_helper.dart';
import '../live_viewer/captured_request.dart';

class RequestItemWidget extends StatelessWidget {
  const RequestItemWidget({
    super.key,
    required this._request,
    required this._isSelected,
    required this._isDarkMode,
    required this._onTap,
  });

  final RequestDetails _request;
  final bool _isSelected;
  final bool _isDarkMode;
  final void Function(BuildContext context, RequestDetails request) _onTap;

  @override
  Widget build(BuildContext context) {
    final labels = capturedExchanges[_request]?.labels ?? const [];
    Widget child = ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4.0)),
      tileColor: InspectorHelper.specifyStatusCodeColor(_request.statusCode),
      leading: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Text(
            _request.methodName,
            style: const TextStyle(fontSize: 18.0, fontWeight: FontWeight.bold),
          ),
          Text(
            _request.receivedTime != null
                ? InspectorHelper.calculateDuration(
                    _request.sentTime,
                    _request.receivedTime!,
                  )
                : InspectorHelper.extractTimeText(_request.sentTime),
            style: TextStyle(color: Colors.grey[800]),
          ),
        ],
      ),
      title: Text(_request.requestName),
      subtitle: labels.isEmpty
          ? Text(_request.url)
          : Text.rich(
              TextSpan(
                text: _request.url,
                children: [
                  TextSpan(
                    text: '\n${labels.join(', ')}',
                    style: const TextStyle(
                      color: Color(0xFF6A1B6A),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
      trailing: Text(
        _request.statusCode?.toString() ?? 'Err',
        style: const TextStyle(fontSize: 16.0, fontWeight: FontWeight.bold),
      ),
      onTap: () => _onTap(context, _request),
    );

    if (_isSelected) {
      child = DecoratedBox(
        decoration: BoxDecoration(
          border: _isDarkMode
              ? Border.all(color: Colors.white, width: 2.0)
              : Border.all(color: Colors.black, width: 2.0),
          borderRadius: BorderRadius.circular(4.0),
        ),
        child: child,
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: Theme(
        data:
            Theme.of(context).copyWith(colorScheme: const ColorScheme.light()),
        child: child,
      ),
    );
  }
}
