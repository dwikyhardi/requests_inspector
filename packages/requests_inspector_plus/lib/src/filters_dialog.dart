import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:requests_inspector_plus/src/enums/requests_methods.dart';
import 'package:requests_inspector_plus/src/inspector_controller.dart';

class FiltersDialog extends StatefulWidget {
  const FiltersDialog({super.key, required this.isDarkMode});

  final bool isDarkMode;

  @override
  State<FiltersDialog> createState() => _FiltersDialogState();
}

class _FiltersDialogState extends State<FiltersDialog> {
  final TextEditingController _statusCodeController = TextEditingController();
  RequestMethod? _selectedMethod;

  @override
  void initState() {
    super.initState();
    final controller = InspectorController();
    _selectedMethod = controller.filterRequestMethod;
    _statusCodeController.text = controller.filterStatusCode?.toString() ?? '';
  }

  @override
  void dispose() {
    _statusCodeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Filter requests'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RequestMethodDropdown(
              value: _selectedMethod,
              onChanged: (value) => setState(() => _selectedMethod = value),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _statusCodeController,
              decoration: const InputDecoration(
                labelText: 'Status code',
                hintText: 'e.g. 200',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              keyboardType: TextInputType.number,
            ),
          ],
        ),
      ),
      actions: [
        ElevatedButton.icon(
          style: filterButtonStyle(false, isDarkMode: widget.isDarkMode),
          icon: const Icon(Icons.clear_all),
          label: const Text('Clear'),
          onPressed: () {
            setState(() {
              _selectedMethod = null;
              _statusCodeController.clear();
            });
            InspectorController().clearFilters();
            Navigator.of(context).pop();
          },
        ),
        ElevatedButton.icon(
          style: filterButtonStyle(true, isDarkMode: widget.isDarkMode),
          icon: const Icon(Icons.check),
          label: const Text('Apply'),
          onPressed: () {
            final c = InspectorController();
            c.setRequestMethodFilter(_selectedMethod);
            c.setStatusCodeFilter(int.tryParse(_statusCodeController.text));
            Navigator.of(context).pop();
          },
        ),
      ],
    );
  }
}

ButtonStyle filterButtonStyle(bool isPrimary, {required bool isDarkMode}) {
  return ElevatedButton.styleFrom(
    backgroundColor: isPrimary
        ? (isDarkMode ? Colors.grey[600] : Colors.grey[300])
        : (isDarkMode ? Colors.grey[700] : Colors.grey[400]),
    foregroundColor: isDarkMode ? Colors.white : Colors.black87,
    elevation: 2,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
    ),
  );
}

class RequestMethodDropdown extends StatelessWidget {
  const RequestMethodDropdown({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final RequestMethod? value;
  final ValueChanged<RequestMethod?> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<RequestMethod?>(
      decoration: const InputDecoration(
        labelText: 'Request Method',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      initialValue: value,
      items: [
        const DropdownMenuItem<RequestMethod?>(
          value: null,
          child: Text('Any'),
        ),
        ...RequestMethod.values.map(
          (m) => DropdownMenuItem<RequestMethod?>(
            value: m,
            child: Text(m.name),
          ),
        ),
      ],
      onChanged: onChanged,
    );
  }
}
