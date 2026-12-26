import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:requests_inspector_plus/src/shake.dart';
import 'package:requests_inspector_plus/src/stopper_filter.dart';
import 'package:share_plus/share_plus.dart';

import '../requests_inspector_plus.dart';
import 'curl_command_generator.dart';
import 'har_generator.dart';
import 'json_pretty_converter.dart';
import 'live_viewer/captured_request.dart';
import 'live_viewer/rules.dart';
import 'helpers/copyable.dart';
import 'helpers/request_search_scanner.dart';
import 'enums/share_type_enum.dart';
import 'requests_filter.dart';

typedef StoppingRequestCallback = Future<RequestDetails?> Function(
  RequestDetails requestDetails,
);

typedef StoppingResponseCallback = Future<ResponseDetails?> Function(
  ResponseDetails responseDetails,
);

///Singleton
class InspectorController extends ChangeNotifier {
  factory InspectorController({
    bool enabled = false,
    ShowInspectorOn showInspectorOn = ShowInspectorOn.Shaking,
    StoppingRequestCallback? onStoppingRequest,
    StoppingResponseCallback? onStoppingResponse,
    bool defaultTreeViewEnabled = true,
    bool defaultExpandChildren = true,
    bool defaultIsDarkMode = true,
    bool liveViewer = !kReleaseMode,
  }) {
    final isNew = _singleton == null;
    final controller = _singleton ??= InspectorController._();
    // The interceptor of a request before `runApp` asks for the controller too,
    // and must not decide that it stays off.
    if (isNew || enabled && !controller._enabled) {
      controller._setUp(
        enabled: enabled,
        showInspectorOn: showInspectorOn,
        onStoppingRequest: onStoppingRequest,
        onStoppingResponse: onStoppingResponse,
        defaultTreeViewEnabled: defaultTreeViewEnabled,
        defaultExpandChildren: defaultExpandChildren,
        defaultIsDarkMode: defaultIsDarkMode,
        liveViewer: liveViewer,
      );
    }
    return controller;
  }

  InspectorController._();

  void _setUp({
    required bool enabled,
    required ShowInspectorOn showInspectorOn,
    required StoppingRequestCallback? onStoppingRequest,
    required StoppingResponseCallback? onStoppingResponse,
    required bool defaultTreeViewEnabled,
    required bool defaultExpandChildren,
    required bool defaultIsDarkMode,
    required bool liveViewer,
  }) {
    _enabled = enabled;
    _onStoppingRequest = onStoppingRequest;
    _onStoppingResponse = onStoppingResponse;
    _isTreeView = defaultTreeViewEnabled;
    _expandChildren = defaultExpandChildren;
    _isDarkMode = defaultIsDarkMode;
    _isLiveViewerAllowed = enabled && liveViewer;
    // One that was made while the inspector was off can never connect.
    _liveViewer = null;
    if (_enabled &&
        (showInspectorOn == ShowInspectorOn.Shaking ||
            showInspectorOn == ShowInspectorOn.Both)) {
      _shakeDetector = ShakeDetector.autoStart(
        onPhoneShake: showInspector,
        minimumShakeCount: 3,
      );
    }
  }

  static InspectorController? _singleton;

  bool _enabled = false;
  bool _isLiveViewerAllowed = false;
  ShakeDetector? _shakeDetector;
  StoppingRequestCallback? _onStoppingRequest;
  StoppingResponseCallback? _onStoppingResponse;

  late final _dio = Dio(BaseOptions(validateStatus: (_) => true))
    ..interceptors.add(SendAgainRules(() => liveViewer.activeRules));

  /// Shows this traffic on a computer that runs `requests_inspector_viewer`.
  /// Off until the person connects.
  LiveViewer get liveViewer => _liveViewer ??= LiveViewer(
    isAllowed: _isLiveViewerAllowed,
    onSentAgain: addNewRequest,
    pairingFile: _pairingFile(),
  );
  LiveViewer? _liveViewer;

  /// In the folder for caches of this app: it stays when the app stops and is
  /// not part of a backup. Only a phone gives each app its own.
  static File? _pairingFile() {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return null;
    final temporary = Directory.systemTemp;
    // iOS empties the temporary folder, which is next to the one for caches.
    final folder = Platform.isIOS
        ? '${temporary.parent.path}/Library/Caches'
        : temporary.path;
    return File('$folder/requests_inspector_viewer.json');
  }

  _SystemObserver? _systemObserver;

  /// Opens [showLiveViewer] when the system gives the app a link of the viewer,
  /// and lets the back button close the inspector. Called before the app is
  /// built, so that its navigation does not get them.
  @internal
  void listenForLinks() {
    if (!_enabled || _systemObserver != null) return;
    final binding = WidgetsBinding.instance;
    binding.addObserver(_systemObserver = _SystemObserver());
    currentPage.addListener(_receiveBack);
    if (!_isLiveViewerAllowed) return;
    final initial = Uri.tryParse(binding.platformDispatcher.defaultRouteName);
    if (initial?.scheme == LiveViewer.linkScheme) {
      showLiveViewer(link: '$initial');
    }
  }

  /// The link given to [showLiveViewer], until the screen has used it.
  String? liveViewerLink;

  /// Drives which page is shown by the host's [IndexedStack]:
  /// 0 = the wrapped app, 1 = the inspector.
  ///
  /// Previously this was a [PageController] feeding a [PageView]. The PageView
  /// is a scrollable viewport that sizes each page from floating-point scroll
  /// geometry, so the width handed to the app could be off by a sub-pixel
  /// fraction and trigger spurious "RenderFlex overflowed by 0.00004 pixels"
  /// errors in descendant Rows. Since the pager was never swipeable
  /// (NeverScrollableScrollPhysics) and switched pages instantly
  /// (jumpToPage), a plain index notifier driving an IndexedStack is
  /// behaviorally identical and lays children out with real tight constraints.
  final currentPage = ValueNotifier<int>(0);

  int _selectedTab = 0;
  bool _requestStopperEnabled = false;
  bool _responseStopperEnabled = false;
  late bool _isDarkMode;
  late bool _isTreeView;
  late bool _expandChildren;

  final _requestsList = <RequestDetails>[];
  RequestDetails? _selectedRequest;

  bool _isSearchVisible = false;
  String _searchQuery = '';
  int _totalMatches = 0;
  int _currentMatchIndex = -1;

  /// Whether the page still has to unfold and scroll to the current match.
  /// Without this, each rebuild would undo what the person scrolled or folded.
  @internal
  bool isMatchPending = false;

  String _searchUrlQuery = '';
  RequestMethod? _filterRequestMethod;
  int? _filterStatusCode;

  /// TODO: Would be better if we used the [RequestStopperFilter] and [ResponseStopperFilter] classes instead of these separate fields.
  RequestMethod? _requestStopperFilterMethod;
  String? _requestStopperFilterUrl;
  int? _responseStopperFilterStatusCode;
  String? _responseStopperFilterUrl;

  RequestMethod? get requestStopperFilterMethod => _requestStopperFilterMethod;

  String? get requestStopperFilterUrl => _requestStopperFilterUrl;

  int? get responseStopperFilterStatusCode => _responseStopperFilterStatusCode;

  String? get responseStopperFilterUrl => _responseStopperFilterUrl;

  bool get hasRequestStopperFilters =>
      _requestStopperFilterMethod != null ||
      (_requestStopperFilterUrl != null &&
          _requestStopperFilterUrl!.trim().isNotEmpty);

  bool get hasResponseStopperFilters =>
      _responseStopperFilterStatusCode != null ||
      (_responseStopperFilterUrl != null &&
          _responseStopperFilterUrl!.trim().isNotEmpty);

  int get selectedTab => _selectedTab;

  bool get requestStopperEnabled => _requestStopperEnabled;

  bool get responseStopperEnabled => _responseStopperEnabled;

  bool get isDarkMode => _isDarkMode;

  bool get isTreeView => _isTreeView;

  bool get expandChildren => _expandChildren;

  List<RequestDetails> get requestsList => _requestsList;

  RequestDetails? get selectedRequest => _selectedRequest;

  bool get isSearchVisible => _isSearchVisible;

  String get searchQuery => _searchQuery;

  int get totalMatches => _totalMatches;

  int get currentMatchIndex => _currentMatchIndex;

  String get searchUrlQuery => _searchUrlQuery;

  RequestMethod? get filterRequestMethod => _filterRequestMethod;

  int? get filterStatusCode => _filterStatusCode;

  bool get areAnyFiltersApplied =>
      searchUrlQuery.trim().isNotEmpty ||
      filterRequestMethod != null ||
      filterStatusCode != null;

  List<RequestDetails> get filteredRequestsList {
    Iterable<RequestDetails> list = _requestsList;

    if (_filterRequestMethod != null) {
      list = list.where((r) => r.methodName == _filterRequestMethod!.name);
    }

    if (_filterStatusCode != null) {
      list = list.where((r) => r.statusCode == _filterStatusCode);
    }

    if (_searchUrlQuery.trim().isNotEmpty) {
      list = list.where(RequestSearchFilter(_searchUrlQuery).requestFilter);
    }

    return list.toList(growable: false);
  }

  set selectedTab(int value) {
    if (_selectedTab == value) return;
    _selectedTab = value;
    isMatchPending = true;
    notifyListeners();
  }

  set requestStopperEnabled(bool value) {
    if (_requestStopperEnabled == value) return;
    _requestStopperEnabled = value;
    notifyListeners();
  }

  set responseStopperEnabled(bool value) {
    if (_responseStopperEnabled == value) return;
    _responseStopperEnabled = value;
    notifyListeners();
  }

  set selectedRequest(RequestDetails? value) {
    if (_selectedRequest == value && _selectedTab == 1) return;
    _selectedRequest = value;
    _selectedTab = 1;
    _updateTotalMatches();
    notifyListeners();
  }

  void searchForRequests(String value) {
    if (_searchUrlQuery == value) return;
    _searchUrlQuery = value;
    notifyListeners();
  }

  void setRequestMethodFilter(RequestMethod? method) {
    if (_filterRequestMethod == method) return;
    _filterRequestMethod = method;
    notifyListeners();
  }

  void setStatusCodeFilter(int? statusCode) {
    if (_filterStatusCode == statusCode) return;
    _filterStatusCode = statusCode;
    notifyListeners();
  }

  void clearFilters() {
    _filterRequestMethod = null;
    _filterStatusCode = null;
    notifyListeners();
  }

  void clearSearch() => searchForRequests('');

  void setRequestStopperFilterMethod(RequestMethod? method) {
    if (_requestStopperFilterMethod == method) return;
    _requestStopperFilterMethod = method;
    notifyListeners();
  }

  void setRequestStopperFilterUrl(String? url) {
    url = url?.trim();
    if (url != null && url.isEmpty) {
      url = null;
    }
    if (_requestStopperFilterUrl == url) return;
    _requestStopperFilterUrl = url;
    notifyListeners();
  }

  void setResponseStopperFilterStatusCode(int? statusCode) {
    if (_responseStopperFilterStatusCode == statusCode) return;
    _responseStopperFilterStatusCode = statusCode;
    notifyListeners();
  }

  void setResponseStopperFilterUrl(String? url) {
    url = url?.trim();
    if (url != null && url.isEmpty) {
      url = null;
    }
    if (_responseStopperFilterUrl == url) return;
    _responseStopperFilterUrl = url;
    notifyListeners();
  }

  void clearRequestStopperFilters() {
    _requestStopperFilterMethod = null;
    _requestStopperFilterUrl = null;
    notifyListeners();
  }

  void clearResponseStopperFilters() {
    _responseStopperFilterStatusCode = null;
    _responseStopperFilterUrl = null;
    notifyListeners();
  }

  bool shouldStopRequest(RequestDetails requestDetails) {
    final filter = RequestStopperFilter(
      requestMethod: _requestStopperFilterMethod,
      urlPattern: _requestStopperFilterUrl,
    );
    return filter.shouldStop(requestDetails);
  }

  bool shouldStopResponse(ResponseDetails responseDetails) {
    final filter = ResponseStopperFilter(
      statusCode: _responseStopperFilterStatusCode,
      urlPattern: _responseStopperFilterUrl,
    );
    return filter.shouldStop(responseDetails);
  }

  void showInspector() => currentPage.value = 1;

  void hideInspector() => currentPage.value = 0;

  @internal
  final inspectorNavigatorKey = GlobalKey<NavigatorState>();

  /// Closes the dialog or menu on top of the inspector, or else the inspector.
  /// Returns whether it was open.
  @internal
  Future<bool> goBack() async {
    if (currentPage.value == 0) return false;
    final navigator = inspectorNavigatorKey.currentState;
    if (navigator == null || !await navigator.maybePop()) hideInspector();
    return true;
  }

  /// Android leaves the app without asking when the app has nothing to pop.
  void _receiveBack() {
    if (currentPage.value == 1) SystemNavigator.setFrameworkHandlesBack(true);
  }

  /// Opens the screen that connects to a computer.
  ///
  /// Pass the [link] of the viewer's QR code to fill in the address and the
  /// code. The person still has to confirm, so this is safe for a deep link.
  void showLiveViewer({String? link}) {
    if (!_isLiveViewerAllowed) return;
    liveViewerLink = link;
    _selectedTab = liveViewerTab;
    notifyListeners();
    showInspector();
  }

  /// The value of [selectedTab] for the live viewer.
  static const liveViewerTab = 2;

  /// Shows [request] in the inspector.
  ///
  /// With a [masker], the inspector and the computer get a masked copy. **Run**
  /// still sends the real values.
  void addNewRequest(RequestDetails request, {SensitiveDataMasker? masker}) {
    if (!_enabled) return;
    request = maskAdded(request, masker);
    _requestsList.insert(0, request);
    liveViewer.capture(request);
    notifyListeners();
  }

  void clearAllRequests() {
    if (_requestsList.isEmpty && _selectedRequest == null) return;
    _requestsList.clear();
    _selectedRequest = null;
    notifyListeners();
  }

  Future<void> runAgain() async {
    if (_selectedRequest == null) return;

    final currentRequest = _selectedRequest!;
    final result = await sendAgain(_dio, currentRequest);
    if (currentRequest != _selectedRequest) return;

    _selectedRequest = result;
    _updateTotalMatches();
    notifyListeners();
  }

  void shareSelectedRequest({
    Rect? sharePositionOrigin,
    ShareType shareType = ShareType.NormalLog,
  }) {
    late final curlContent = CurlCommandGenerator(_selectedRequest!).generate();
    String? requestShareContent;
    if (shareType == ShareType.CurlCommand) {
      requestShareContent = curlContent;
    } else if (shareType == ShareType.NormalLog) {
      requestShareContent = _normalLog(_selectedRequest!);
    } else if (shareType == ShareType.Har || shareType == ShareType.HarFile) {
      final harGenerator = HarGenerator();
      requestShareContent = harGenerator.generate(
        request: _selectedRequest!,
        curlCommand: curlContent,
      );

      if (shareType == ShareType.HarFile) {
        final file = XFile.fromData(
          utf8.encode(requestShareContent),
          name: 'request.har',
          mimeType: 'application/json',
        );

        SharePlus.instance.share(
          ShareParams(files: [file], sharePositionOrigin: sharePositionOrigin),
        );
        return;
      }
    } else {
      final normalLogContent = _normalLog(_selectedRequest!);

      requestShareContent =
          '================[cURL Command]=================\n$curlContent\n\n==================[Normal Log]===================\n$normalLogContent';
    }

    SharePlus.instance.share(
      ShareParams(
        text: requestShareContent,
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
  }

  @override
  void dispose() {
    _shakeDetector?.stopListening();
    if (_systemObserver case final observer?) {
      WidgetsBinding.instance.removeObserver(observer);
    }
    liveViewer.dispose();
    _singleton = null;
    currentPage.dispose();
    super.dispose();
  }

  String _normalLog(RequestDetails request) {
    final requestMap = {
      ...request.toMap(),
      'requestMethod': request.methodName,
    };
    final converter = JsonPrettyConverter();
    final listOfContent = [
      for (final entry in requestMap.entries) ...[
        '=[ ${entry.key} ]===================\n',
        converter.convert(entry.value),
        '\n\n',
      ],
    ];

    return copyable(listOfContent.join());
  }

  Future<RequestDetails?> editRequest(RequestDetails requestDetails) {
    if (!_enabled || _onStoppingRequest == null) return Future.value(null);
    return _onStoppingRequest!(requestDetails);
  }

  Future<ResponseDetails?> editResponse(ResponseDetails responseDetails) {
    if (!_enabled || _onStoppingResponse == null) return Future.value(null);

    final body = responseDetails.responseBody;
    if (body is! Map && body is! List && body is! String || body is Uint8List) {
      return Future.value(null);
    }

    return _onStoppingResponse!(responseDetails);
  }

  void toggleInspectorTheme() {
    _isDarkMode = !_isDarkMode;
    notifyListeners();
  }

  void toggleInspectorJsonView() {
    _isTreeView = !_isTreeView;
    // The GraphQL query is linearized differently in tree vs. text mode, so the
    // total match count must be recomputed to stay aligned with the page.
    if (_searchQuery.isNotEmpty) _updateTotalMatches();
    notifyListeners();
  }

  void toggleSearchVisibility() {
    _isSearchVisible = !_isSearchVisible;
    if (!_isSearchVisible) {
      _searchQuery = '';
      _totalMatches = 0;
    }
    notifyListeners();
  }

  void updateMatchCount(int count) {
    if (_totalMatches == count) return;
    _totalMatches = count;
    notifyListeners();
  }

  void updateSearchQuery(String query) {
    if (_searchQuery == query) return;
    _searchQuery = query;
    _updateTotalMatches();
    notifyListeners();
  }

  void nextMatch() {
    if (_totalMatches == 0) return;
    _currentMatchIndex = (_currentMatchIndex + 1) % _totalMatches;
    isMatchPending = true;
    notifyListeners();
  }

  void previousMatch() {
    if (_totalMatches == 0) return;
    _currentMatchIndex =
        (_currentMatchIndex - 1 + _totalMatches) % _totalMatches;
    isMatchPending = true;
    notifyListeners();
  }

  void _updateTotalMatches() {
    if (_searchQuery.isEmpty || _selectedRequest == null) {
      _totalMatches = 0;
      _currentMatchIndex = -1;
      return;
    }

    // Count exactly the matches the page renders (and in the same per-section
    // order it reserves offsets for) so [totalMatches] and the active-match
    // navigation can never land on a match index that has no highlight.
    final scanner = RequestSearchScanner(
      request: _selectedRequest!,
      query: _searchQuery,
      isTreeView: _isTreeView,
    );
    _totalMatches = scanner.total;
    _currentMatchIndex = scanner.total > 0 ? 0 : -1;
    isMatchPending = true;
  }

  void toggleExpandChildren() {
    _expandChildren = !_expandChildren;
    notifyListeners();
  }
}

class _SystemObserver with WidgetsBindingObserver {
  @override
  Future<bool> didPopRoute() => InspectorController().goBack();

  @override
  Future<bool> didPushRouteInformation(RouteInformation information) async {
    final controller = InspectorController();
    if (!controller._isLiveViewerAllowed ||
        information.uri.scheme != LiveViewer.linkScheme) return false;
    controller.showLiveViewer(link: '${information.uri}');
    return true;
  }
}
