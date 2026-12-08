import 'package:flutter/widgets.dart';
import 'package:markdown/markdown.dart' as md;

import '../theme/app_theme.dart';

/// Geschriebene Antwort als Markdown: Absätze, Fett/Kursiv, Listen,
/// Überschriften, Inline-Code, Codeblöcke, Zitate, Trennlinien und
/// GFM-Tabellen.
///
/// Sicherheit: Links erscheinen nur als Text (keine Aktion), Bilder werden nie
/// geladen (nur der Alt-Text), Roh-HTML bleibt Text. Text ohne Markdown wird
/// unverändert als ein [Text] gezeigt, damit er aussieht wie bisher.
/// Unvollständiges Markdown beim Streamen (offene Tabelle, offenes `**`)
/// bleibt Text, bis das Konstrukt vollständig ist.
class MarkdownText extends StatelessWidget {
  /// Erstellt die Anzeige für den Markdown-Quelltext [data].
  const MarkdownText(
    this.data, {
    super.key,
    required this.style,
    this.trailing,
  });

  /// Markdown-Quelltext.
  final String data;

  /// Grundstil (z. B. [WText.chatAnswer]).
  final TextStyle style;

  /// Optionaler Abschluss (z. B. ein Link), hinter dem letzten Absatz.
  final InlineSpan? trailing;

  /// Mindestbreite einer Tabellenspalte.
  static const minColumnWidth = 64.0;

  /// Breite, ab der Tabellenzellen umbrechen.
  static const maxColumnWidth = 220.0;

  /// Der Markdown-Baum von [source], ohne Roh-HTML.
  static List<md.Node> parse(String source) => md.Document(
    encodeHtml: false,
    withDefaultBlockSyntaxes: false,
    blockSyntaxes: _blockSyntaxes,
    inlineSyntaxes: [md.StrikethroughSyntax()],
  ).parseLines(source.replaceAll('\r\n', '\n').split('\n'));

  // Standard-Blöcke plus GFM-Tabellen, ohne HtmlBlockSyntax: HTML bleibt Text.
  static const _blockSyntaxes = <md.BlockSyntax>[
    md.FencedCodeBlockSyntax(),
    md.TableSyntax(),
    md.EmptyBlockSyntax(),
    md.SetextHeaderSyntax(),
    md.HeaderSyntax(),
    md.CodeBlockSyntax(),
    md.BlockquoteSyntax(),
    md.HorizontalRuleSyntax(),
    md.UnorderedListSyntax(),
    md.OrderedListSyntax(),
    md.LinkReferenceDefinitionSyntax(),
    md.ParagraphSyntax(),
  ];

  /// Ob [nodes] nur aus Absätzen mit reinem Text bestehen.
  static bool isPlain(List<md.Node> nodes) => nodes.every(
    (n) =>
        n is md.Element &&
        n.tag == 'p' &&
        (n.children ?? const []).every((c) => c is md.Text),
  );

  @override
  Widget build(BuildContext context) {
    final nodes = parse(data);
    if (isPlain(nodes)) {
      final t = trailing;
      if (t == null) return Text(data, style: style);
      return Text.rich(
        TextSpan(
          style: style,
          children: [
            TextSpan(text: '$data '),
            t,
          ],
        ),
      );
    }
    return _MarkdownBuilder(style).blocks(nodes, trailing: trailing);
  }
}

const _blockTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'ul',
  'ol',
  'blockquote',
  'hr',
  'pre',
  'table',
};

bool _isBlock(md.Node n) => n is md.Element && _blockTags.contains(n.tag);

/// Baut Widgets aus dem Markdown-Baum.
class _MarkdownBuilder {
  _MarkdownBuilder(this.style);

  final TextStyle style;

  double get _size => style.fontSize ?? 16;

  /// Abstand zwischen Blöcken: drei Viertel der Schriftgröße.
  double get _gap => _size * _gapFactor;

  /// Abstand zwischen Listenpunkten.
  double get _itemGap => _gap / _itemGapDivisor;

  static const _gapFactor = 0.75, _itemGapDivisor = 3;

  /// Inline-Code etwas kleiner als der Fließtext.
  static const _codeFactor = 0.875;

  /// Breite der Aufzählungszeichen bzw. Nummern (× Schriftgröße).
  static const _bulletFactor = 1.25, _numberFactor = 1.75;

  /// Überschrift 1 ist eine Stufe größer als der Fließtext, 2–6 gleich groß.
  static const _headingStep = 2.0;

  /// [nodes] untereinander; [trailing] hängt am letzten Absatz.
  Widget blocks(List<md.Node> nodes, {InlineSpan? trailing}) {
    final children = <Widget>[];
    final inline = <md.Node>[];
    void flushInline() {
      if (inline.isEmpty) return;
      children.add(_paragraph(List.of(inline), style));
      inline.clear();
    }

    for (final n in nodes) {
      if (_isBlock(n)) {
        flushInline();
        children.add(_block(n as md.Element));
      } else {
        inline.add(n);
      }
    }
    flushInline();
    if (trailing != null) {
      final last = nodes.isEmpty ? null : nodes.last;
      if (last is md.Element && last.tag == 'p') {
        children.last = _paragraph(last.children ?? [], style, trailing);
      } else {
        children.add(Text.rich(TextSpan(style: style, children: [trailing])));
      }
    }
    if (children.length == 1) return children.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(height: _gap),
          children[i],
        ],
      ],
    );
  }

  Widget _block(md.Element e) {
    final children = e.children ?? const <md.Node>[];
    return switch (e.tag) {
      'p' => _paragraph(children, style),
      'h1' => _paragraph(children, _heading(_size + _headingStep)),
      'h2' ||
      'h3' ||
      'h4' ||
      'h5' ||
      'h6' => _paragraph(children, _heading(_size)),
      'ul' || 'ol' => _list(e),
      'blockquote' => Container(
        padding: const EdgeInsets.only(left: WSpace.m),
        decoration: const BoxDecoration(
          border: Border(
            left: BorderSide(color: WColors.line, width: WSize.border),
          ),
        ),
        child: _MarkdownBuilder(style.copyWith(color: WColors.textMuted))
            .blocks(children),
      ),
      'hr' => Container(height: WSize.borderThin, color: WColors.line),
      'pre' => _codeBlock(e.textContent),
      'table' => _table(e),
      _ => blocks(children),
    };
  }

  TextStyle _heading(double size) => style.copyWith(
    fontSize: size,
    fontWeight: FontWeight.w600,
    color: WColors.text,
  );

  TextStyle get _code => style.copyWith(
    fontFamily: WFonts.mono,
    fontSize: _size * _codeFactor,
    height: WText.normalHeight(WFonts.mono, _size * _codeFactor),
  );

  Widget _paragraph(
    List<md.Node> nodes,
    TextStyle base, [
    InlineSpan? trailing,
  ]) => Text.rich(
    TextSpan(
      style: base,
      children: [
        ..._spans(nodes, base),
        if (trailing != null) ...[const TextSpan(text: ' '), trailing],
      ],
    ),
  );

  List<InlineSpan> _spans(List<md.Node> nodes, TextStyle s) => [
    for (final n in nodes) ..._span(n, s),
  ];

  List<InlineSpan> _span(md.Node n, TextStyle s) {
    if (n is md.Text) return [TextSpan(text: n.text)];
    if (n is! md.Element) return [TextSpan(text: n.textContent)];
    final children = n.children ?? const <md.Node>[];
    return switch (n.tag) {
      'strong' => [
        TextSpan(
          style: const TextStyle(fontWeight: FontWeight.w600),
          children: _spans(children, s),
        ),
      ],
      'em' => [
        TextSpan(
          style: const TextStyle(fontStyle: FontStyle.italic),
          children: _spans(children, s),
        ),
      ],
      'del' => [
        TextSpan(
          style: const TextStyle(decoration: TextDecoration.lineThrough),
          children: _spans(children, s),
        ),
      ],
      'code' => [
        TextSpan(
          text: n.textContent,
          style: _code.copyWith(
            color: s.color,
            backgroundColor: WColors.surfaceRaised,
          ),
        ),
      ],
      'br' => [const TextSpan(text: '\n')],
      // Bilder werden nie geladen: nur der Alt-Text.
      'img' => [TextSpan(text: n.attributes['alt'] ?? '')],
      // Links nur als Text, ohne Aktion (Fremdinhalte, kein Abfluss).
      _ => _spans(children, s),
    };
  }

  Widget _codeBlock(String code) => Container(
    padding: const EdgeInsets.all(WSpace.s10),
    decoration: BoxDecoration(
      color: WColors.surfaceRaised,
      borderRadius: BorderRadius.circular(WRadius.small),
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Text(code.trimRight(), style: _code),
    ),
  );

  Widget _list(md.Element e) {
    final ordered = e.tag == 'ol';
    var number = int.tryParse(e.attributes['start'] ?? '') ?? 1;
    final items = (e.children ?? const <md.Node>[]).whereType<md.Element>();
    final rows = <Widget>[];
    for (final item in items) {
      final marker = ordered ? '${number++}.' : '•';
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _size * (ordered ? _numberFactor : _bulletFactor),
              child: Text(marker, style: style),
            ),
            Expanded(child: blocks(item.children ?? const [])),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) SizedBox(height: _itemGap),
          rows[i],
        ],
      ],
    );
  }

  Widget _table(md.Element e) {
    final rows = <md.Element>[
      for (final section in (e.children ?? const <md.Node>[]))
        if (section is md.Element)
          for (final r in section.children ?? const <md.Node>[])
            if (r is md.Element && r.tag == 'tr') r,
    ];
    final columns = rows.fold<int>(
      0,
      (m, r) => (r.children?.length ?? 0) > m ? r.children!.length : m,
    );
    if (columns == 0) return const SizedBox.shrink();
    final head = style.copyWith(
      fontWeight: FontWeight.w600,
      color: WColors.text,
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const MaxColumnWidth(
          FixedColumnWidth(MarkdownText.minColumnWidth),
          MinColumnWidth(
            IntrinsicColumnWidth(),
            FixedColumnWidth(MarkdownText.maxColumnWidth),
          ),
        ),
        defaultVerticalAlignment: TableCellVerticalAlignment.top,
        border: const TableBorder(
          horizontalInside: BorderSide(
            color: WColors.line,
            width: WSize.borderThin,
          ),
        ),
        children: [
          for (final r in rows)
            TableRow(
              decoration: r.children?.any(_isHeaderCell) ?? false
                  ? const BoxDecoration(color: WColors.surfaceRaised)
                  : null,
              children: [
                for (var i = 0; i < columns; i++)
                  _cell(
                    i < (r.children?.length ?? 0) ? r.children![i] : null,
                    head,
                  ),
              ],
            ),
        ],
      ),
    );
  }

  static bool _isHeaderCell(md.Node n) => n is md.Element && n.tag == 'th';

  Widget _cell(md.Node? cell, TextStyle head) {
    final s = cell != null && _isHeaderCell(cell) ? head : style;
    final align = switch (cell is md.Element
        ? cell.attributes['align']
        : null) {
      'right' => TextAlign.right,
      'center' => TextAlign.center,
      _ => TextAlign.left,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: WSpace.s,
        vertical: WSpace.xs6,
      ),
      child: Text.rich(
        TextSpan(
          style: s,
          children: cell is md.Element ? _spans(cell.children ?? [], s) : [],
        ),
        textAlign: align,
      ),
    );
  }
}
