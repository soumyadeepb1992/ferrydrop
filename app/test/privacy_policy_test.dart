import 'dart:io';

import 'package:ferrydrop/src/settings/privacy_policy_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/app.dart';

void main() {
  testWidgets('can be read in the app', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    await pumpApp(tester);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Privacy policy'), 100);
    await tester.tap(find.text('Privacy policy'));
    await tester.pumpAndSettle();
    expect(find.text('In short'), findsOneWidget);
    expect(find.textContaining('an app by DeepCraft'), findsOneWidget);
  });

  test('is shown without leftover formatting', () {
    final text = File(PrivacyPolicyScreen.asset).readAsStringSync();
    final blocks = policyBlocks(text);
    expect(blocks, contains('## Deleting it'));
    expect(blocks.where((b) => b.startsWith('- ')), hasLength(10));
    for (final block in blocks) {
      expect(block, isNot(matches(r'\n|\*|`|\[|^# |.- [A-Z]')));
    }
  });
}
