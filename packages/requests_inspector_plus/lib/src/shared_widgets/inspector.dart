import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:requests_inspector_plus/src/filters_dialog.dart';
import 'package:requests_inspector_plus/src/shared_widgets/inspector_option_switch.dart';
import 'package:requests_inspector_plus/src/shared_widgets/request_details_page.dart';
import 'package:requests_inspector_plus/src/shared_widgets/request_item.dart';
import 'package:requests_inspector_plus/src/shared_widgets/run_again_widget.dart';
import 'package:requests_inspector_plus/src/stopper_filters_dialog.dart';

import '../../requests_inspector_plus.dart';
import '../enums/share_type_enum.dart';
import '../live_viewer/live_viewer_panel.dart';

class Inspector extends StatelessWidget {
  const Inspector({super.key, GlobalKey<NavigatorState>? navigatorKey})
      : _navigatorKey = navigatorKey;

  final GlobalKey<NavigatorState>? _navigatorKey;

  bool showStopperDialogsAllowed() => _navigatorKey?.currentContext != null;

  @override
  Widget build(BuildContext context) {
    return Selector<InspectorController, bool>(
      selector: (_, controller) => controller.isDarkMode,
      builder: (context, isDarkMode, child) {
        return MaterialApp(
          theme: isDarkMode
              ? ThemeData.dark().copyWith(
                  colorScheme: ColorScheme.dark(primary: Colors.grey[800]!),
                )
              : ThemeData.light(),
          home: Scaffold(
            appBar: _buildAppBar(isDarkMode),
            body: _buildBody(isDarkMode: isDarkMode),
            floatingActionButton: _buildShareFloatingButton(),
          ),
        );
      },
    );
  }

  AppBar _buildAppBar(bool isDarkMode) {
    return AppBar(
      // Set background color based on dark mode status
      backgroundColor: isDarkMode ? Colors.black : Colors.white,

      // Set default icon color for all icons inside AppBar (instead of per icon)
      iconTheme: IconThemeData(
        color: isDarkMode ? Colors.white : Colors.black87,
      ),

      title: const Text('Inspector 🕵️'),

      leading: IconButton(
        // Use method from controller (doesn't require listening)
        onPressed: () {
          _closeKeyboard();
          InspectorController().hideInspector();
        },
        icon: const Icon(Icons.close), // Icon color handled by iconTheme
      ),

      // Build action buttons, separating logic for better readability
      actions: _buildActions(isDarkMode),
    );
  }

  void _closeKeyboard() {
    SystemChannels.textInput.invokeMethod('TextInput.hide');
  }

  List<Widget> _buildActions(bool isDarkMode) {
    return [
      Selector<InspectorController, int>(
        selector: (_, c) => c.selectedTab,
        builder: (context, selectedTab, _) {
          return Row(
            children: [
              if (selectedTab == 1)
                IconButton(
                  onPressed: InspectorController().toggleSearchVisibility,
                  icon: const Icon(Icons.search),
                  tooltip: 'Search',
                ),
              if (selectedTab == 0)
                TextButton(
                  onPressed: () => _showAreYouSureDialog(
                    context,
                    onYes: InspectorController().clearAllRequests,
                  ),
                  child: Text(
                    'Clear All',
                    style: TextStyle(
                      color: isDarkMode ? Colors.white : Colors.black87,
                    ),
                  ),
                ),
              if (selectedTab == 1)
                RunAgainButton(
                  key: ValueKey(InspectorController().selectedRequest.hashCode),
                  onTap: InspectorController().runAgain,
                  isDarkMode: isDarkMode,
                ),
            ],
          );
        },
      ),
      _buildPopUpMenu(isDarkMode),
    ];
  }

  Widget _buildPopUpMenu(bool isDarkMode) {
    return PopupMenuButton(
      icon: Icon(
        Icons.more_vert,
        color: isDarkMode ? Colors.white : Colors.black87,
      ),
      itemBuilder: (context) => [
        if (InspectorController().liveViewer.isAllowed && !kIsWeb)
          PopupMenuItem(
            onTap: InspectorController().showLiveViewer,
            child: const Text('Show on a computer'),
          ),
        // Dark Mode Toggle
        PopupMenuItem(
          padding: EdgeInsets.zero,
          child: InkWell(
            onTap: InspectorController().toggleInspectorTheme,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 8.0,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Dark Mode'),
                  InspectorOptionSwitch(
                    value: isDarkMode,
                    onChanged: (value) =>
                        InspectorController().toggleInspectorTheme(),
                  ),
                ],
              ),
            ),
          ),
        ),
        // JSON Tree View Toggle
        PopupMenuItem(
          padding: EdgeInsets.zero,
          child: InkWell(
            onTap: InspectorController().toggleInspectorJsonView,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 8.0,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('JSON Tree View'),
                  Selector<InspectorController, bool>(
                    selector: (_, controller) => controller.isTreeView,
                    builder: (context, isTreeView, __) {
                      return InspectorOptionSwitch(
                        value: isTreeView,
                        onChanged: (value) =>
                            InspectorController().toggleInspectorJsonView(),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),

        // JSON Expanded Toggle
        PopupMenuItem(
          padding: EdgeInsets.zero,
          child: InkWell(
            onTap: InspectorController().toggleExpandChildren,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 8.0,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Expand Children'),
                  Selector<InspectorController, bool>(
                    selector: (_, controller) => controller.expandChildren,
                    builder: (context, expandChildren, __) {
                      return InspectorOptionSwitch(
                        value: expandChildren,
                        onChanged: (value) =>
                            InspectorController().toggleExpandChildren(),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        if (showStopperDialogsAllowed()) ...[
          PopupMenuItem(
            padding: EdgeInsets.zero,
            // Remove default padding for InkWell to fill
            child: InkWell(
              onTap: () {
                showDialog<void>(
                  context: context,
                  builder: (context) => StopperFiltersDialog(
                    isDarkMode: isDarkMode,
                    stopperType: StopperType.request,
                  ),
                );
              },
              child: Selector<InspectorController, bool>(
                selector: (_, inspectorController) =>
                    inspectorController.requestStopperEnabled,
                builder: (context, requestStopperEnabled, _) => Padding(
                  // Add padding back for content
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 8.0,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Requests Stopper'),
                      InspectorOptionSwitch(
                        value: requestStopperEnabled,
                        onChanged: (value) {
                          InspectorController().requestStopperEnabled = value;
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          PopupMenuItem(
            padding: EdgeInsets.zero,
            // Remove default padding for InkWell to fill
            child: InkWell(
              onTap: () {
                showDialog<void>(
                  context: context,
                  builder: (context) => StopperFiltersDialog(
                    isDarkMode: isDarkMode,
                    stopperType: StopperType.response,
                  ),
                );
              },
              child: Selector<InspectorController, bool>(
                selector: (_, inspectorController) =>
                    inspectorController.responseStopperEnabled,
                builder: (context, responseStopperEnabled, _) => Padding(
                  // Add padding back for content
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16.0,
                    vertical: 8.0,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Responses Stopper'),
                      InspectorOptionSwitch(
                        value: responseStopperEnabled,
                        onChanged: (value) {
                          InspectorController().responseStopperEnabled = value;
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBody({required bool isDarkMode}) {
    return Selector<InspectorController, int>(
      selector: (_, inspectorController) => inspectorController.selectedTab,
      builder: (context, selectedTab, _) => Column(
        children: [
          _buildTabBar(isDarkMode: isDarkMode, selectedTab: selectedTab),
          ..._buildSelectedTabBody(
            isDarkMode: isDarkMode,
            selectedTab: selectedTab,
          ),
        ],
      ),
    );
  }

  Widget _buildTabBar({required int selectedTab, required bool isDarkMode}) {
    final viewer = InspectorController().liveViewer;
    return ListenableBuilder(
      listenable: viewer,
      builder: (context, _) => _buildTabs(
        selectedTab: selectedTab,
        isDarkMode: isDarkMode,
        showLiveViewer: selectedTab == InspectorController.liveViewerTab ||
            viewer.status != LiveViewerStatus.off,
        liveViewerIcon: switch (viewer.status) {
          LiveViewerStatus.connected => const Icon(
              Icons.computer,
              size: 16.0,
              color: Colors.green,
              semanticLabel: 'Connected',
            ),
          LiveViewerStatus.reconnecting => const Icon(
              Icons.sync_problem,
              size: 16.0,
              color: Colors.orange,
              semanticLabel: 'Reconnecting',
            ),
          _ => null,
        },
      ),
    );
  }

  Widget _buildTabs({
    required int selectedTab,
    required bool isDarkMode,
    required bool showLiveViewer,
    required Widget? liveViewerIcon,
  }) {
    final tabs = Row(
      // The same height for all tabs, also when one title needs two lines.
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTabItem(
          title: 'All',
          isDarkMode: isDarkMode,
          isSelected: selectedTab == 0,
          isLeft: true,
          onTap: () => InspectorController().selectedTab = 0,
        ),
        _buildTabItem(
          title: 'Request Details',
          isDarkMode: isDarkMode,
          isSelected: selectedTab == 1,
          isLeft: false,
          onTap: () => InspectorController().selectedTab = 1,
        ),
        if (showLiveViewer)
          _buildTabItem(
            title: 'Computer',
            icon: liveViewerIcon,
            isDarkMode: isDarkMode,
            isSelected: selectedTab == InspectorController.liveViewerTab,
            isLeft: false,
            onTap: () => InspectorController().selectedTab =
                InspectorController.liveViewerTab,
          ),
      ],
    );
    return IntrinsicHeight(child: tabs);
  }

  Widget _buildTabItem({
    required String title,
    required bool isSelected,
    required bool isDarkMode,
    required bool isLeft,
    required VoidCallback onTap,
    Widget? icon,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 12.0),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isDarkMode
                ? (isSelected ? Colors.white : Colors.black87)
                : (isSelected ? Colors.black87 : Colors.white),
          ),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6.0,
            children: [
              if (icon != null) icon,
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: isDarkMode
                      ? (isSelected ? Colors.black87 : Colors.white)
                      : (isSelected ? Colors.white : Colors.black87),
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w300,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Iterable<Widget> _buildSelectedTabBody({
    required int selectedTab,
    required bool isDarkMode,
  }) {
    return switch (selectedTab) {
      0 => _buildAllRequests(isDarkMode: isDarkMode),
      InspectorController.liveViewerTab => [
          Expanded(child: LiveViewerPanel(isDarkMode: isDarkMode)),
        ],
      _ => [const RequestDetailsPage()],
    };
  }

  Iterable<Widget> _buildAllRequests({required bool isDarkMode}) {
    return [
      // Search field at top
      _buildSearchField(isDarkMode),
      _buildRequestsList(isDarkMode),
    ];
  }

  Future<void> _showAreYouSureDialog(
    BuildContext context, {
    required VoidCallback onYes,
  }) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Are you sure? 🤔'),
        content: const Text(
          'This will clear all requests added to the inspector',
        ),
        actions: [
          TextButton(
            child: const Text('Yes', style: TextStyle(color: Colors.red)),
            onPressed: () {
              Navigator.of(context).pop();
              onYes();
            },
          ),
          TextButton(
            onPressed: Navigator.of(context).pop,
            child: const Text('No', style: TextStyle(color: Colors.green)),
          ),
        ],
      ),
    );
  }

  Widget _buildShareFloatingButton() {
    return Selector<InspectorController, bool>(
      selector: (_, inspectorController) =>
          inspectorController.selectedTab == 1 &&
          inspectorController.selectedRequest != null,
      builder: (context, showShareButton, _) => showShareButton
          ? FloatingActionButton(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              child: const Icon(Icons.share),
              onPressed: () async {
                final box = context.findRenderObject() as RenderBox?;

                final selectedRequest = InspectorController().selectedRequest!;
                final isHttp = _isHttp(selectedRequest);

                var shareType =
                    isHttp ? await _showDialogShareType(context) : null;

                if (shareType == null) return;
                if (!context.mounted) return;

                if (shareType == ShareType.Har) {
                  shareType = await _showHarFormatDialog(context);
                  if (shareType == null) return;
                }

                InspectorController().shareSelectedRequest(
                  sharePositionOrigin: box == null
                      ? null
                      : box.localToGlobal(Offset.zero) & box.size,
                  shareType: shareType,
                );
              },
            )
          : const SizedBox(),
    );
  }

  bool _isHttp(RequestDetails selectedRequest) {
    return selectedRequest.requestMethod != RequestMethod.WS;
  }

  Future<ShareType?> _showDialogShareType(BuildContext context) {
    return showDialog<ShareType?>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share as Normal Log, cURL or HAR? 🤔'),
        content: const Text('Choose your preferred share format'),
        actions: [
          TextButton(
            child: const Text('cURL Command'),
            onPressed: () => Navigator.of(context).pop(ShareType.CurlCommand),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(ShareType.NormalLog),
            child: const Text('Normal Log'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(ShareType.Both),
            child: const Text('Both'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(ShareType.Har),
            child: const Text('HAR'),
          ),
        ],
      ),
    );
  }

  Future<ShareType?> _showHarFormatDialog(BuildContext context) {
    return showDialog<ShareType?>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('HAR format'),
        content: const Text('Do you want the HAR as text or as a .har file?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(ShareType.Har),
            child: const Text('HAR text copy'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(ShareType.HarFile),
            child: const Text('HAR file (.har)'),
          ),
        ],
      ),
    );
  }

  Widget _buildRequestsList(bool isDarkMode) {
    return Expanded(
      child: Selector<InspectorController, List<RequestDetails>>(
        selector: (_, controller) => controller.filteredRequestsList,
        shouldRebuild: (previous, next) => true,
        builder: (context, requests, _) => requests.isEmpty
            ? Center(
                child: Text(
                  InspectorController().areAnyFiltersApplied
                      ? 'No requests can be found with applied filters'
                      : 'No requests added yet',
                ),
              )
            : Selector<InspectorController, RequestDetails?>(
                selector: (_, controller) => controller.selectedRequest,
                builder: (context, selectedRequest, _) => ListView.separated(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6.0,
                    horizontal: 6.0,
                  ),
                  separatorBuilder: (_, __) => const SizedBox(height: 6.0),
                  itemCount: requests.length,
                  itemBuilder: (context, index) {
                    final request = requests[index];
                    return RequestItemWidget(
                      request: request,
                      isSelected: selectedRequest == request,
                      isDarkMode: isDarkMode,
                      onTap: (itemContext, tappedRequest) {
                        InspectorController().selectedRequest = tappedRequest;
                      },
                    );
                  },
                ),
              ),
      ),
    );
  }

  Widget _buildSearchField(bool isDarkMode) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 12.0),
      child: Selector<InspectorController, String>(
        selector: (_, c) => c.searchUrlQuery,
        builder: (context, searchQuery, _) {
          return _SearchField(
            searchQuery: searchQuery,
            onFiltersTap: () {
              _showFiltersDialog(context, isDarkMode);
            },
            isDarkMode: isDarkMode,
          );
        },
      ),
    );
  }

  void _showFiltersDialog(BuildContext context, bool isDarkMode) {
    showDialog<void>(
      context: context,
      builder: (context) => FiltersDialog(isDarkMode: isDarkMode),
    );
  }
}

class _SearchField extends StatefulWidget {
  const _SearchField({
    required this.searchQuery,
    required this.onFiltersTap,
    required this.isDarkMode,
  });

  final String searchQuery;
  final void Function() onFiltersTap;
  final bool isDarkMode;

  @override
  State<_SearchField> createState() => __SearchFieldState();
}

class __SearchFieldState extends State<_SearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.searchQuery,
  );

  @override
  void didUpdateWidget(covariant _SearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep the field in sync with the search query held by the controller so
    // that the text never desyncs from the actually applied filter (e.g. when
    // this widget's State is recreated after switching tabs while a query is
    // still active, or when the search is cleared programmatically).
    if (widget.searchQuery != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.searchQuery,
        selection: TextSelection.collapsed(offset: widget.searchQuery.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      decoration: InputDecoration(
        hintText: 'Search',
        fillColor: widget.isDarkMode ? Colors.black : Colors.white,
        filled: true,
        prefixIcon: const Icon(Icons.search),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.searchQuery.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () {
                  InspectorController().clearSearch();
                  _controller.clear();
                },
              ),
            Selector<InspectorController, bool>(
              selector: (_, c) => c.areAnyFiltersApplied,
              builder: (context, areAnyFiltersApplied, _) => IconButton(
                icon: Icon(
                  Icons.filter_list,
                  color: areAnyFiltersApplied ? Colors.orange : null,
                ),
                onPressed: widget.onFiltersTap,
              ),
            ),
          ],
        ),
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: InspectorController().searchForRequests,
    );
  }
}
