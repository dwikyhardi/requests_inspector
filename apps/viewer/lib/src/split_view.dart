import 'package:material_ui/material_ui.dart';

/// Two panes with a line between them that can be dragged.
class SplitView extends StatefulWidget {
  const SplitView({
    super.key,
    required this.axis,
    required this.first,
    required this.second,
    required this.initialSize,
    this.minimum = 120,
  });

  final Axis axis;
  final Widget first;
  final Widget second;

  /// The size of [first] before the line is dragged.
  final double initialSize;

  /// The smallest size of a pane, when there is room for both.
  final double minimum;

  @override
  State<SplitView> createState() => _SplitViewState();
}

class _SplitViewState extends State<SplitView> {
  /// The line is thin, but easy to catch.
  static const _handleSize = 9.0;

  late double _size = widget.initialSize;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final isRow = widget.axis == Axis.horizontal;
      final room = isRow ? constraints.maxWidth : constraints.maxHeight;
      final minimum = room < widget.minimum * 2 ? room / 2 : widget.minimum;
      final size = _size.clamp(minimum, room - minimum);

      void drag(DragUpdateDetails details) =>
          setState(() => _size = size + details.primaryDelta!);

      return Stack(
        fit: StackFit.expand,
        children: [
          Flex(
            direction: widget.axis,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: isRow ? size : null,
                height: isRow ? null : size,
                child: widget.first,
              ),
              isRow ? const VerticalDivider() : const Divider(),
              Expanded(child: widget.second),
            ],
          ),
          Positioned(
            left: isRow ? size - _handleSize / 2 : 0,
            top: isRow ? 0 : size - _handleSize / 2,
            right: isRow ? null : 0,
            bottom: isRow ? 0 : null,
            width: isRow ? _handleSize : null,
            height: isRow ? null : _handleSize,
            child: MouseRegion(
              cursor: isRow
                  ? SystemMouseCursors.resizeColumn
                  : SystemMouseCursors.resizeRow,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragUpdate: isRow ? drag : null,
                onVerticalDragUpdate: isRow ? null : drag,
              ),
            ),
          ),
        ],
      );
    },
  );
}
