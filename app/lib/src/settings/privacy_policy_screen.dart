import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the policy that is also published on GitHub, from the same file.
class PrivacyPolicyScreen extends StatefulWidget {
  const PrivacyPolicyScreen({super.key});

  static const asset = 'assets/legal/privacy_policy.md';

  @override
  State<PrivacyPolicyScreen> createState() => _PrivacyPolicyScreenState();
}

class _PrivacyPolicyScreenState extends State<PrivacyPolicyScreen> {
  final _text = rootBundle.loadString(PrivacyPolicyScreen.asset);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Privacy policy')),
    body: FutureBuilder(
      future: _text,
      builder: (context, snapshot) => SelectionArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final block in policyBlocks(snapshot.data ?? ''))
              _Block(block),
          ],
        ),
      ),
    ),
  );
}

class _Block extends StatelessWidget {
  const _Block(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final styles = Theme.of(context).textTheme;
    if (text.startsWith('## ')) {
      return Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Semantics(
          header: true,
          child: Text(text.substring(3), style: styles.titleMedium),
        ),
      );
    }
    final isInList = text.startsWith('- ');
    return Padding(
      padding: EdgeInsetsDirectional.only(start: isInList ? 12 : 0, bottom: 12),
      child: Text(
        isInList ? '•  ${text.substring(2)}' : text,
        style: styles.bodyMedium,
      ),
    );
  }
}

/// The headings, paragraphs and list items of [markdown], each on one line. The
/// title is left out. The policy uses no other formatting.
List<String> policyBlocks(String markdown) => [
  for (final block in markdown.split(RegExp(r'\n\s*\n|\n(?=- )')))
    if (block.trim().isNotEmpty && !block.startsWith('# '))
      block.trim().replaceAll(RegExp(r'\s*\n\s*'), ' '),
];
