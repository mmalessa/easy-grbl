import 'dart:convert';

// Comes with file_selector; needed only to fake the file dialog.
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:easy_grbl/screens/home/home_screen.dart';
import 'package:easy_grbl/widgets/right_panel.dart';

class _FakeFileSelector extends FileSelectorPlatform {
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async =>
      // In memory: real file access does not complete in a widget test.
      XFile.fromData(
        utf8.encode('<svg viewBox="0 0 100 50">'
            '<rect id="r" x="10" y="5" width="60" height="20"/></svg>'),
        name: 'a.svg',
        path: '/tmp/a.svg',
      );
}

/// The whole path a user takes: connect (mock), open a file, Set Home.
void main() {
  testWidgets('corner buttons appear after opening a file and Set Home',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(2000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final selector = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = _FakeFileSelector();
    addTearDown(() => FileSelectorPlatform.instance = selector);

    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect (mock)'));
    await tester.pumpAndSettle(const Duration(seconds: 3));

    await tester.tap(find.text('File'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open SVG file…'));
    await tester.pumpAndSettle();

    final corner = find.byIcon(Icons.north_east);
    expect(corner, findsNothing);
    await tester.tap(find.text('Set Home'));
    await tester.pumpAndSettle();
    expect(corner, findsOneWidget);

    // No operation assigned yet: the corners are those of the drawing.
    final grbl = tester.widget<RightPanel>(find.byType(RightPanel)).service;
    await tester.tap(corner);
    await tester.pump(const Duration(seconds: 3));
    expect((grbl.x, grbl.y), (70, 45));
  });
}
