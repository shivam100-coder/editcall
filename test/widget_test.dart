import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nova_call/main.dart';
import 'package:nova_call/data.dart';

void main() {
  test('import preserves edits and trash', () {
    final history = [
      ['9876543210', 'Sam', 123, 80, 1],
    ];
    final r = mergeHistory([], history);
    r.first['trash'] = true;
    r.first['note'] = 'saved';
    final merged = mergeHistory(r, history);
    expect(merged.single['trash'], true);
    expect(merged.single['note'], 'saved');
    expect(() => parse('[{}]'), throwsA(anything));
  });
  test(
    'authenticated backup round trip and tamper rejection',
    () async {
      final encrypted = await vault('private', 'test-password', true);
      expect(await vault(encrypted, 'test-password', false), 'private');
      await expectLater(
        vault(encrypted, 'wrong-password', false),
        throwsA(anything),
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
  testWidgets('create, trash and restore', (t) async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall c) async => dir.path);
    await t.pumpWidget(const MaterialApp(home: Journal()));
    Future<void> settle() async {
      for (int i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(
          () => Future.delayed(const Duration(milliseconds: 40)),
        );
      }
      await t.pumpAndSettle();
    }

    await settle();
    await t.tap(find.text('Log call'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).at(1), '9876543210');
    await t.drag(find.byType(ListView), const Offset(0, -500));
    await t.pumpAndSettle();
    await t.tap(find.text('Save entry'));
    await settle();
    expect(find.text('9876543210'), findsOneWidget);
    await t.tap(find.byTooltip('Move to trash'));
    await settle();
    expect(find.text('9876543210'), findsNothing);
    await t.tap(find.text('Trash'));
    await t.pumpAndSettle();
    await t.tap(find.text('Restore'));
    await settle();
    await t.tap(find.text('Journal'));
    await t.pumpAndSettle();
    expect(find.text('9876543210'), findsOneWidget);
  });
}
