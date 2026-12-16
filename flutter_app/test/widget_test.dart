import 'package:flutter_test/flutter_test.dart';
import 'package:boks_takip/main.dart';

void main() {
  testWidgets('BoksApp smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const BoksApp());
    expect(find.text('BoksTakip'), findsOneWidget);
  });
}
