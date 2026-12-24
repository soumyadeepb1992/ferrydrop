import 'dart:convert';

import 'package:ferrydrop_engine/ferrydrop_engine.dart';
import 'package:material_ui/material_ui.dart';

/// Asks for a text to send. Returns null if the user changes their mind.
Future<String?> askForText(BuildContext context, {required String recipient}) =>
    showDialog<String>(
      context: context,
      // A tap beside it must not throw away a long text.
      barrierDismissible: false,
      builder: (_) => _TextDialog(recipient),
    );

class _TextDialog extends StatefulWidget {
  const _TextDialog(this.recipient);

  final String recipient;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  final _controller = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text;
    if (text.trim().isEmpty) {
      setState(() => _problem = 'Type or paste something first.');
    } else if (utf8.encode(jsonEncode({'text': text})).length >
        maxTextMessage) {
      setState(() => _problem = 'This is too long. Send it as a file instead.');
    } else {
      Navigator.of(context).pop(text);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Send a text or link'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      minLines: 3,
      maxLines: 8,
      keyboardType: TextInputType.multiline,
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        labelText: 'To ${widget.recipient}',
        alignLabelWithHint: true,
        errorText: _problem,
        errorMaxLines: 3,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _send, child: const Text('Send')),
    ],
  );
}
