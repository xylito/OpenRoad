import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:openroad_app/main.dart';

void main() {
  testWidgets('앱이 기본 화면으로 빌드된다', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: OpenRoadApp()));

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'OpenRoad Dashboard');
  });
}
