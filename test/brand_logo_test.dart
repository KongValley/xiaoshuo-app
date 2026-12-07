import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shijuan_reader/core/brand_logo.dart';
import 'package:shijuan_reader/core/theme.dart';

void main() {
  testWidgets('ShijuanLogo renders emblem, mark, dark mode, and small optical cut',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: Column(
            children: [
              ShijuanLogo(size: 48, variant: ShijuanLogoVariant.emblem),
              ShijuanLogo(size: 74, variant: ShijuanLogoVariant.mark),
              ShijuanLogo(size: 20, variant: ShijuanLogoVariant.emblem),
              ShijuanBrandLockup(),
              ShijuanBrandLockup(compact: true),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(ShijuanLogo), findsNWidgets(5));
    expect(find.text('拾卷'), findsNWidgets(2));
    expect(find.text('SHIJUAN READER'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: Column(
            children: [
              ShijuanLogo(size: 48, variant: ShijuanLogoVariant.emblem),
              ShijuanLogo(size: 74, variant: ShijuanLogoVariant.mark),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(ShijuanLogo), findsNWidgets(2));
  });
}
