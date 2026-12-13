import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nova_call/main.dart';

void main() {
  testWidgets('system write only after explicit review', (t) async {
    int writes = 0;
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (c) async {
          if (c.method == 'import') {
            return [
              ['123456', 'Example', 1700000000000, 50, 1, 123, 1],
            ];
          }
          expect(c.method, 'applyEdit');
          expect(c.arguments[0][5], 123);
          expect(c.arguments[1][0], '654321');
          writes++;
          return true;
        });
    await t.pumpWidget(const MaterialApp(home: PhoneHistory()));
    await t.pumpAndSettle();
    Future<void> tap(String name) async {
      await t.tap(find.text(name));
      await t.pumpAndSettle();
    }

    for (final confirm in [false, true]) {
      await tap('123456');
      await t.enterText(find.byType(TextFormField).at(1), '654321');
      await tap('Review changes');
      expect(writes, 0);
      await tap(confirm ? 'Update phone' : 'Cancel');
    }
    expect(writes, 1);
  });
}
