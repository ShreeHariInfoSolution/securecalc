import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:securecalc/src/core/widgets/app_bottom_sheet.dart';

void main() {
  testWidgets('AppBottomSheet.showConfirm returns true/false on action tap', (
    tester,
  ) async {
    bool? lastResult;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  lastResult = await AppBottomSheet.showConfirm(
                    context,
                    title: 'Delete Item?',
                    message: 'This action cannot be undone.',
                    confirmLabel: 'Delete',
                    icon: CupertinoIcons.trash_fill,
                    tone: AppSheetTone.destructive,
                    showWarningBanner: true,
                  );
                },
                child: const Text('Open Confirm'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Confirm'));
    await tester.pumpAndSettle();

    expect(find.text('Delete Item?'), findsOneWidget);
    expect(find.text('This action cannot be undone.'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(lastResult, isTrue);

    await tester.tap(find.text('Open Confirm'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(lastResult, isFalse);
  });

  testWidgets('AppBottomSheet.showInput validates and returns trimmed input', (
    tester,
  ) async {
    String? result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await AppBottomSheet.showInput(
                    context,
                    title: 'Create New Folder',
                    placeholder: 'Folder Name',
                    confirmLabel: 'Create',
                    validator: (v) =>
                        v.isEmpty ? 'Please enter a folder name' : null,
                  );
                },
                child: const Text('Open Input'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Input'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Please enter a folder name'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '  Private Docs  ');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(result, equals('Private Docs'));
  });

  testWidgets('AppBottomSheet.showInfo displays info and closes', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => AppBottomSheet.showInfo(
                  context,
                  title: 'Privacy & Security',
                  message: 'Encrypted end-to-end.',
                ),
                child: const Text('Open Info'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Info'));
    await tester.pumpAndSettle();

    expect(find.text('Privacy & Security'), findsOneWidget);
    expect(find.text('Encrypted end-to-end.'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Privacy & Security'), findsNothing);
  });

  testWidgets('AppBottomSheet.showPermission invokes onOpenSettings', (
    tester,
  ) async {
    var openedSettings = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => AppBottomSheet.showPermission(
                  context,
                  title: 'Camera Access Required',
                  message: 'Enable Camera in Settings.',
                  onOpenSettings: () => openedSettings = true,
                ),
                child: const Text('Open Permission'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Permission'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    expect(openedSettings, isTrue);
  });
}
