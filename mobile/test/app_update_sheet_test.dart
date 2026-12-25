import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:so_ky_niem/app_update_sheet.dart';
import 'package:so_ky_niem/journal_style.dart';

AppUpdateOffer get _offer => AppUpdateOffer(
  installed: '1.0.15',
  version: '1.0.18',
  destination: Uri.parse('https://example.invalid/app-release.apk'),
  size: 4 * 1024 * 1024,
);

void main() {
  testWidgets(
    'offers the new version, shows progress and opens the installer',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final download = Completer<String>();
      final opened = <String>[];
      late UpdateProgress report;
      await tester.pumpWidget(
        MaterialApp(
          theme: journalTheme(),
          home: Scaffold(
            body: AppUpdateSheet(
              offer: _offer,
              download: (progress) {
                report = progress;
                return download.future;
              },
              install: (file) async => opened.add(file),
            ),
          ),
        ),
      );

      expect(find.text('Có bản cập nhật mới'), findsOneWidget);
      expect(find.text('v1.0.15'), findsOneWidget);
      expect(find.text('v1.0.18'), findsOneWidget);
      await tester.tap(find.text('Cập nhật ngay'));
      await tester.pump();
      report(2 * 1024 * 1024, 4 * 1024 * 1024);
      await tester.pump();
      expect(find.textContaining('50%'), findsOneWidget);
      expect(opened, isEmpty);
      download.complete('/tmp/sokyniem-update.apk');
      await tester.pumpAndSettle();
      expect(opened, ['/tmp/sokyniem-update.apk']);
      expect(find.text('Sẵn sàng cài đặt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'retries a failed download and reuses the APK after installer failure',
    (tester) async {
      var downloads = 0;
      var installs = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: journalTheme(),
          home: Scaffold(
            body: AppUpdateSheet(
              offer: _offer,
              download: (_) async {
                if (++downloads == 1) throw StateError('Offline');
                return '/tmp/sokyniem-update.apk';
              },
              install: (_) async {
                if (++installs == 1) throw StateError('Permission needed');
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Cập nhật ngay'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa tải được bản cập nhật'), findsOneWidget);
      await tester.tap(find.text('Thử tải lại'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa mở được trình cài đặt'), findsOneWidget);
      await tester.tap(find.text('Mở lại trình cài đặt'));
      await tester.pumpAndSettle();
      expect(find.text('Sẵn sàng cài đặt'), findsOneWidget);
      expect(downloads, 2);
      expect(installs, 2);
    },
  );
}
