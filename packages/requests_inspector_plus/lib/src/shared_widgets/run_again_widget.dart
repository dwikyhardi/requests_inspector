import 'package:material_ui/material_ui.dart';

class RunAgainButton extends StatefulWidget {
  const RunAgainButton({
    super.key,
    required this.onTap,
    required this.isDarkMode,
  });

  final Future<void> Function() onTap;
  final bool isDarkMode;

  @override
  State<RunAgainButton> createState() => _RunAgainButtonState();
}

class _RunAgainButtonState extends State<RunAgainButton> {
  bool _isLoading = false;

  @override
  Widget build(BuildContext context) {
    return _isLoading
        ? const Center(
            child: Padding(
              padding: EdgeInsets.all(8.0),
              child: CircularProgressIndicator(color: Colors.white),
            ),
          )
        : InkWell(
            onTap: _run,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Run',
                  style: TextStyle(
                    color: widget.isDarkMode ? Colors.white : Colors.black87,
                  ),
                ),
                Icon(
                  Icons.play_arrow,
                  color: widget.isDarkMode ? Colors.white : Colors.black87,
                ),
              ],
            ),
          );
  }

  Future<void> _run() async {
    setState(() => _isLoading = true);
    try {
      await widget.onTap();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$error')));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}
