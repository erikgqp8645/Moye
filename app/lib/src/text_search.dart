import 'book.dart';

class TextHit {
  TextHit.fromJson(Json json)
    : range = sourceSpan(json['range'] as Json),
      before = json['before'] as String,
      text = json['text'] as String,
      after = json['after'] as String,
      protected = json['protected'] as bool;

  final SourceSpan range;
  final String before;
  final String text;
  final String after;
  final bool protected;
}

enum ProofKind {
  width('全半角混用'),
  repeated('重复标点'),
  number('数字疑点'),
  unpaired('引号括号未配对');

  const ProofKind(this.label);
  final String label;
}

class ProofSuspect {
  ProofSuspect.fromJson(Json json)
    : hit = TextHit.fromJson(json),
      kind = ProofKind.values.byName(json['kind'] as String),
      suggestion = json['suggestion'] as String?,
      page = json['page'] as int?;

  final TextHit hit;
  final ProofKind kind;
  final String? suggestion;
  final int? page;
}

typedef ProofBatch = ({List<ProofSuspect> items, Source? next});

const staleSearch = MoyeError('stale_selection', '文稿或书页已变化，请关闭后重新查找。');

class SearchMatch {
  const SearchMatch._(
    this.book,
    this.page,
    this.hit,
    this.printed,
    this.issue,
    this.highlight,
  );

  final OpenBook book;
  final BookPage page;
  final TextHit hit;
  final String printed;
  final String? issue;
  final Source? highlight;

  // A phrase may span columns or pages. Check every intervening glyph with
  // the same lane, hidden-mark and note rules as an on-page selection.
  static Future<SearchMatch> check(
    OpenBook book,
    BookPage first,
    TextHit hit,
    Future<PageResult> Function(int index) read, {
    bool proofreading = false,
  }) async {
    final original = StringBuffer();
    final printed = StringBuffer();
    final end = hit.range.end;
    var next = hit.range.start;
    var leaf = first;
    String? issue = hit.protected ? '含有链接的注号，不能替换。' : null;
    String? lane;
    Source? highlight;
    while (true) {
      final start = leaf.glyphs.indexWhere((g) => g.source == next);
      if (start < 0) throw staleSearch;
      var i = start;
      while (i < leaf.glyphs.length && next.before(end)) {
        final glyph = leaf.glyphs[i];
        if (glyph.source != next || glyph.endByte > end.byte) throw staleSearch;
        lane ??= glyph.lane;
        if (lane != glyph.lane) issue ??= '正文和夹注请分开替换，夹注逐行替换。';
        original.write(leaf.originalAt(i));
        if (!glyph.hidden) {
          printed.write(glyph.printed);
          if (leaf == first && highlight == null) {
            highlight = leaf.glyphs[leaf.selectionStart(i)].source;
          }
        }
        next = (block: next.block, byte: glyph.endByte);
        i++;
      }
      issue ??= leaf.selectionIssue(start, i - 1, allowHiddenStops: true);
      if (next == end) break;
      do {
        leaf = (await read(leaf.index + 1)).page ?? (throw staleSearch);
      } while (leaf.glyphs.isEmpty && leaf.reservedSource == next);
    }
    if (original.toString() != hit.text) throw staleSearch;
    if (printed.isEmpty && highlight == null && !proofreading) {
      issue ??= '此处仅有隐藏符号，请切换到原样句读后再改。';
    }
    return SearchMatch._(
      book,
      first,
      hit,
      printed.toString(),
      issue,
      highlight ?? (proofreading ? hit.range.start : null),
    );
  }
}
