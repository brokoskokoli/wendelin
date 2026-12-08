import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wendelin/ui/design/design.dart';

import 'helpers.dart';

/// Pumpt [w] in einer senkrecht scrollenden Liste wie im Chat.
Future<void> _pump(WidgetTester tester, Widget w) async {
  await tester.pumpWidget(
    themed(
      Scaffold(
        body: ListView(padding: const EdgeInsets.all(WSpace.l), children: [w]),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Alle Spans aller sichtbaren Texte.
List<InlineSpan> _allSpans(WidgetTester tester) {
  final out = <InlineSpan>[];
  for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
    r.text.visitChildren((span) {
      out.add(span);
      return true;
    });
  }
  return out;
}

/// Der Span, der genau [text] trägt, mit seinem wirksamen Stil.
TextStyle _styleOf(WidgetTester tester, String text) {
  for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
    TextStyle? found;
    void walk(InlineSpan span, TextStyle? inherited) {
      if (span is! TextSpan) return;
      final style = inherited?.merge(span.style) ?? span.style;
      if (span.text == text) found ??= style;
      for (final c in span.children ?? const <InlineSpan>[]) {
        walk(c, style);
      }
    }

    walk(r.text, null);
    if (found != null) return found!;
  }
  throw StateError('Kein Span mit $text');
}

const _table3 = '''
| Ab | An | Dauer |
|---|---|---|
| 08:02 | 09:10 | 1:08 |
| 08:32 | 09:45 | 1:13 |
| 09:02 | 10:10 | 1:08 |''';

const _table7 = '''
| Ab | An | Dauer | Umstiege | Zug | Gleis | Verspätung |
|---|---|---|---|---|---|---|
| 08:02 Hauptbahnhof | 09:10 Zielbahnhof | 1 Stunde 8 Minuten | 0 | RE 1 Express | 4 | +3 Minuten |
| 08:32 Hauptbahnhof | 09:45 Zielbahnhof | 1 Stunde 13 Minuten | 1 | RB 2 | 5 | keine |''';

void main() {
  group('MarkdownText', () {
    testWidgets('Tabelle 3×3: Zellen einzeln, Kopfzeile hervorgehoben', (
      tester,
    ) async {
      await _pump(tester, const AssistantText(_table3));
      expect(tester.takeException(), isNull);
      expect(find.byType(Table), findsOneWidget);
      for (final cell in [
        'Ab',
        'An',
        'Dauer',
        '08:02',
        '09:10',
        '1:08',
        '08:32',
        '09:45',
        '1:13',
        '09:02',
        '10:10',
      ]) {
        expect(
          find.descendant(of: find.byType(Table), matching: find.text(cell)),
          findsWidgets,
          reason: cell,
        );
      }
      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children, hasLength(4));
      expect(table.children.first.decoration, isNotNull);
      expect(table.children[1].decoration, isNull);
      expect(_styleOf(tester, 'Ab').fontWeight, FontWeight.w600);
      expect(_styleOf(tester, '08:02').fontWeight, FontWeight.w400);
    });

    testWidgets('Tabelle mit 7 Spalten bei 360 dp scrollt waagerecht', (
      tester,
    ) async {
      setView(tester, const Size(360, 800));
      await _pump(tester, const AssistantText(_table7));
      expect(tester.takeException(), isNull);
      final horizontal = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      );
      expect(horizontal, findsOneWidget);
      // Nur die Tabelle scrollt waagerecht, der Verlauf nicht.
      expect(
        find.ancestor(of: find.byType(Table), matching: horizontal),
        findsOneWidget,
      );
      final width = tester.getSize(find.byType(Table)).width;
      expect(width, greaterThan(360));
      final before = tester.getTopLeft(find.text('Verspätung')).dx;
      await tester.drag(find.text('Ab'), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getTopLeft(find.text('Verspätung')).dx, lessThan(before));
      // Lange Zellen brechen um statt die Spalte beliebig zu verbreitern.
      final cell = tester.getSize(find.text('1 Stunde 13 Minuten'));
      expect(cell.width, lessThanOrEqualTo(MarkdownText.maxColumnWidth));
    });

    testWidgets('Fett, Kursiv, Listen, Überschrift, Inline-Code', (
      tester,
    ) async {
      await _pump(
        tester,
        const AssistantText(
          '# Titel\n\n'
          'Ein **fetter** und ein *kursiver* Teil mit `code`.\n\n'
          '- Milch\n- Brot\n\n'
          '1. Erstens\n2. Zweitens\n\n'
          '---\n\n'
          'Ende.',
        ),
      );
      expect(tester.takeException(), isNull);
      expect(_styleOf(tester, 'fetter').fontWeight, FontWeight.w600);
      expect(_styleOf(tester, 'kursiver').fontStyle, FontStyle.italic);
      expect(_styleOf(tester, 'code').fontFamily, WFonts.mono);
      final heading = _styleOf(tester, 'Titel');
      expect(heading.fontWeight, FontWeight.w600);
      // Optisch zurückhaltend: höchstens eine Stufe über der Antwortschrift.
      expect(heading.fontSize, lessThanOrEqualTo(WText.answer.fontSize!));
      expect(find.text('•'), findsNWidgets(2));
      expect(find.text('Milch'), findsOneWidget);
      expect(find.text('Brot'), findsOneWidget);
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      expect(find.text('Erstens'), findsOneWidget);
      expect(find.text('Ende.'), findsOneWidget);
      expect(find.textContaining('**'), findsNothing);
      expect(find.textContaining('#'), findsNothing);
    });

    testWidgets('reiner Text bleibt ein einzelner Text wie bisher', (
      tester,
    ) async {
      const plain = 'Ruhig: 0,4 m Welle.\nWasser 19 °C.';
      await _pump(tester, const AssistantText(plain));
      final text = tester.widget<Text>(find.text(plain));
      expect(text.style, WText.chatAnswer);
      expect(find.byType(Column), findsNothing);
      await _pump(tester, const AssistantText(plain, large: true));
      expect(tester.widget<Text>(find.text(plain)).style, WText.answer);
    });

    testWidgets('groß: Markdown nutzt den Antwortstil des Overlays', (
      tester,
    ) async {
      await _pump(tester, const AssistantText('A **b**', large: true));
      expect(_styleOf(tester, 'b').fontSize, WText.answer.fontSize);
      await _pump(tester, const AssistantText('A **b**'));
      expect(_styleOf(tester, 'b').fontSize, WText.chatAnswer.fontSize);
    });

    testWidgets('Link nur als Text, Bild nur als Alt-Text, HTML als Text', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          calls.add(call);
          return true;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/url_launcher'),
          null,
        ),
      );
      await _pump(
        tester,
        const AssistantText(
          'Siehe [x](https://example.org).\n\n'
          '![alt](https://example.org/a.png)\n\n'
          '<b>x</b>',
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Siehe x.'), findsOneWidget);
      expect(find.textContaining('example.org'), findsNothing);
      // Kein Span ist antippbar.
      expect(
        _allSpans(tester)
            .whereType<TextSpan>()
            .where((s) => s.recognizer != null),
        isEmpty,
      );
      await tester.tapOnText(find.textRange.ofSubstring('x.'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      // Bild: kein Image-Widget (kein Netzwerk), nur der Alt-Text.
      expect(find.byType(Image), findsNothing);
      expect(find.text('alt'), findsOneWidget);
      expect(find.text('<b>x</b>'), findsOneWidget);
    });

    testWidgets('unvollständiges Markdown rendert ohne Ausnahme', (
      tester,
    ) async {
      await _pump(tester, const AssistantText('| a | b |'));
      expect(tester.takeException(), isNull);
      expect(find.text('| a | b |'), findsOneWidget);
      expect(find.byType(Table), findsNothing);

      await _pump(tester, const AssistantText('Das ist **offen'));
      expect(tester.takeException(), isNull);
      expect(find.text('Das ist **offen'), findsOneWidget);

      // Zeichenweise wie beim Streamen: jeder Zwischenstand baut fehlerfrei.
      const full = 'Ergebnis **fett**:\n\n$_table3\n\n- a\n- `b`';
      for (var i = 1; i <= full.length; i++) {
        await tester.pumpWidget(
          themed(Scaffold(body: AssistantText(full.substring(0, i)))),
        );
        expect(tester.takeException(), isNull, reason: 'Länge $i');
      }
      expect(find.byType(Table), findsOneWidget);
    });

    testWidgets('Link von AssistantText bleibt tippbar, auch mit Markdown', (
      tester,
    ) async {
      var opened = 0;
      await _pump(
        tester,
        AssistantText(
          '**Fertig.** Notiz angelegt.',
          linkLabel: 'Notiz öffnen',
          onLinkTap: () => opened++,
        ),
      );
      expect(
        find.textContaining('Notiz öffnen', findRichText: true),
        findsOneWidget,
      );
      await tester.tapOnText(find.textRange.ofSubstring('Notiz öffnen'));
      expect(opened, 1);

      await _pump(
        tester,
        AssistantText(
          '- a\n- b',
          linkLabel: 'Details',
          onLinkTap: () => opened++,
        ),
      );
      await tester.tapOnText(find.textRange.ofSubstring('Details'));
      expect(opened, 2);
    });
  });
}
