import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sayso_app/components/chat/search_match.dart';

void main() {
  testWidgets('literal matches preserve text, case, and draft context', (
    tester,
  ) async {
    expect(searchPreview('last', 'A+ draft', ' a+ '), 'Draft: A+ draft');
    expect(searchPreview('last', 'other', ' a+ '), 'last');
    await tester.pumpWidget(
      MaterialApp(home: searchResultText('A+ a+ aa', style: const TextStyle())),
    );
    final text = tester.widget<Text>(find.text('A+ a+ aa'));
    expect(text.data, 'A+ a+ aa');
    expect(text.textSpan, isNull);
    expect(text.style?.backgroundColor, isNull);
  });

  testWidgets('new search results replace previous tap targets immediately', (
    tester,
  ) async {
    var tapped = '';
    Widget results(String id) => MaterialApp(
      home: Scaffold(
        body: SearchResultEntry(
          key: ValueKey(id),
          child: TextButton(onPressed: () => tapped = id, child: Text(id)),
        ),
      ),
    );
    await tester.pumpWidget(results('direct'));
    await tester.pumpWidget(results('group'));
    expect(find.text('direct'), findsNothing);
    await tester.tap(find.text('group'));
    expect(tapped, 'group');
    await tester.pumpAndSettle();
  });
}
