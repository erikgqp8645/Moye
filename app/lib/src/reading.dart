part of 'reader.dart';

enum RibbonKind {
  proof('待校'),
  question('存疑'),
  focus('重点');

  const RibbonKind(this.label);
  final String label;
}

class Ribbon {
  const Ribbon._(this._point, this.kind, this.note);

  final _ReadingPoint _point;
  final RibbonKind kind;
  final String note;
  String get excerpt => _point.quote;
  bool get detached => _point.source == null;
}

const _lost = MoyeError('reading', '无法核实原文位置，文字可能已改动或删除。请重新定位。');
const _damaged = FormatException('本机阅读记录损坏或版本不符，请清除后再试。');

// Only byte deltas are kept. The bridge knows which paragraphs actually
// survived a cut (including hidden and whitespace-only paragraphs).
class _ReadingChange {
  _ReadingChange(this.previous, this.ranges, this.inserted)
    : depth = (previous?.depth ?? 0) + 1,
      blocks = inserted == 0 ? {} : previous?.blocks;

  final _ReadingChange? previous;
  final int depth;
  // After each cut, cache only positions the bridge has verified. A byte
  // replacement does not renumber blocks and can keep using the same map.
  final Map<int, int>? blocks;
  final List<SourceSpan> ranges;
  final int inserted;

  int? shift(int block, int byte, {required bool undo}) {
    for (final span in undo ? ranges : ranges.reversed) {
      final (:start, :end) = span;
      if (block != start.block && block != end.block) continue;
      final from = block == start.block ? start.byte : 0;
      if (byte < from) continue;
      if (block != end.block) return null;
      final old = end.byte - from;
      if (byte < from + (undo ? inserted : old)) return null;
      byte += undo ? old - inserted : inserted - old;
    }
    return byte;
  }
}

class _ReadingPoint {
  const _ReadingPoint(this.source, this.quote, [this.change]);

  // Block numbers always refer to the opening manuscript. Bytes refer to
  // the revision in which this point was made, not the printed text.
  final Source? source;
  final String quote;
  final _ReadingChange? change;

  Source? at(_ReadingChange? target) {
    final position = source;
    if (position == null) return null;
    final block = position.block;
    int? byte = position.byte;
    var from = change;
    final forward = <_ReadingChange>[];
    while (from != target) {
      if ((from?.depth ?? 0) > (target?.depth ?? 0)) {
        byte = from!.shift(block, byte!, undo: true);
        if (byte == null) return null;
        from = from.previous;
      } else {
        forward.add(target!);
        target = target.previous;
      }
    }
    for (final step in forward.reversed) {
      byte = step.shift(block, byte!, undo: false);
      if (byte == null) return null;
    }
    return (block: block, byte: byte!);
  }

  factory _ReadingPoint.decode(Object? value) {
    if (value case {'quote': final String text, 'source': final at}
        when text.isNotEmpty && text.length <= 256) {
      if (at == null) return _ReadingPoint(null, text);
      if (at case [final int block, final int byte]
          when block >= 0 && byte >= 0) {
        return _ReadingPoint((block: block, byte: byte), text);
      }
    }
    throw _damaged;
  }
}

class _Reading {
  File? file;
  _ReadingChange? fileRevision;
  String? warning;
  bool damaged = false;
  BookPage? seen;
  _ReadingChange? change;
  _ReadingPoint? last;
  List<Ribbon> marks = const [];

  void decode(Object? data) {
    if (data case {
      'version': 1,
      'last': final position,
      'marks': final List items,
    }) {
      final decoded = <Ribbon>[];
      for (final item in items) {
        if (item case {'kind': final String name, 'note': final String note}) {
          final kind = RibbonKind.values.asNameMap()[name];
          if (kind != null && note.length <= 1024) {
            decoded.add(Ribbon._(_ReadingPoint.decode(item), kind, note));
            continue;
          }
        }
        throw _damaged;
      }
      last = position == null ? null : _ReadingPoint.decode(position);
      marks = decoded;
      return;
    }
    throw _damaged;
  }

  Future<void> write(File target, [_ReadingChange? revision]) async {
    if (last == null && marks.isEmpty) {
      if (await target.exists()) await target.delete();
      return;
    }
    Json encode(_ReadingPoint point) {
      final at = point.at(revision);
      final blocks = revision?.blocks;
      final block = blocks == null ? at?.block : blocks[at?.block];
      return {
        'source': at == null || block == null ? null : [block, at.byte],
        'quote': point.quote,
      };
    }

    await writeSetting(
      target,
      utf8.encode(
        jsonEncode({
          'version': 1,
          'last': last == null ? null : encode(last!),
          'marks': [
            for (final mark in marks)
              {
                ...encode(mark._point),
                'kind': mark.kind.name,
                'note': mark.note,
              },
          ],
        }),
      ),
    );
  }
}

// Stable local file identity, not a security token. Mobile pickers change
// their cache path on every open; desktop copies keep independent histories.
String _readingKey(String path) {
  final source = File(path);
  var hash = 0xcbf29ce484222325;
  int add(int value, Uint8List bytes, int count) {
    for (var i = 0; i < count; i++) {
      value = (value ^ bytes[i]) * 0x100000001b3;
    }
    return value;
  }

  if (!mobile) {
    final key = utf8.encode(
      '${documentKey(source.resolveSymbolicLinksSync())}\x00',
    );
    hash = add(hash, key, key.length);
  }
  final input = source.openSync();
  try {
    final buffer = Uint8List(128 * 1024);
    while (true) {
      final n = input.readIntoSync(buffer);
      if (n == 0) break;
      hash = add(hash, buffer, n);
    }
  } finally {
    input.closeSync();
  }
  return hash.toRadixString(16);
}

extension PersonalReading on Reader {
  bool get canUseRibbons => selected?._reading != null && !_closed;
  bool get canAddRibbon =>
      canUseRibbons &&
      !damagedReading &&
      part == BookPart.body &&
      sample == null &&
      page?.glyphs.any((g) => !g.hidden && g.text.trim().isNotEmpty) == true;
  List<Ribbon> get ribbons =>
      List.unmodifiable(selected?._reading?.marks ?? const []);
  bool get hasReadingPosition => selected?._reading?.last != null;
  String? get readingWarning => selected?._reading?.warning;
  bool get damagedReading => selected?._reading?.damaged == true;
  bool get localReading => selected?._reading?.file != null;

  // One choice for each paragraph on the active leaf; a targeted jump keeps
  // the exact word even when it is not the paragraph's first visible glyph.
  Map<Source, String> get ribbonTargets {
    final leaf = visiblePage;
    if (!canAddRibbon || leaf == null) return const {};
    final targets = <Source, String>{};
    final anchor = _active!._anchor;
    int? block;
    for (final (i, glyph) in leaf.glyphs.indexed) {
      if (glyph.hidden || glyph.text.trim().isEmpty) continue;
      final at = glyph.source;
      if (at.block != block || at == anchor) targets[at] = _quote(leaf, i);
      block = at.block;
    }
    return targets;
  }

  Source? get ribbonTarget {
    final targets = ribbonTargets;
    final at = _active?._anchor;
    return targets.containsKey(at) ? at : targets.keys.firstOrNull;
  }

  String _quote(BookPage leaf, int index) {
    final at = leaf.glyphs[index].source;
    final text = StringBuffer();
    for (var i = index; i < leaf.glyphs.length && i < index + 16; i++) {
      if (leaf.glyphs[i].source.block != at.block) break;
      final next = leaf.originalAt(i);
      if (text.length + next.length > 256) break;
      text.write(next);
    }
    return text.toString();
  }

  Future<File?> _readingFile(String path) async {
    final preferences = _preferencesFile;
    if (preferences == null) return null;
    final key = await Isolate.run(() => _readingKey(path));
    return File.fromUri(preferences.parent.uri.resolve('reading/$key.json'));
  }

  Future<void> _openReading(
    QueueEntry entry,
    int revision, {
    QueueEntry? replacing,
  }) async {
    if (_preview || entry.isEdition) return;
    final state = entry._reading = _Reading();
    if (replacing?._reading case final previous?) {
      final same = replacing!.draft?.text == entry.draft?.text;
      state.marks = [
        for (final mark in previous.marks)
          Ribbon._(
            _ReadingPoint(
              same && previous.change == null ? mark._point.source : null,
              mark.excerpt,
            ),
            mark.kind,
            mark.note,
          ),
      ];
      if (state.marks.any((m) => m.detached)) {
        state.warning = '已重新提交全文，旧夹签保留备注，但需重新核对位置。';
      }
      return;
    }
    final path = entry.path;
    if (path == null || _preferencesFile == null) return;
    try {
      final file = state.file = await withFileAccess([
        ?entry._bookmark,
      ], () => _readingFile(path));
      await _saving;
      if (file == null || !_current(revision)) return;
      // A saved draft and the separately opened copy can coexist. Do not
      // let a subsequent turn in the draft overwrite the reopened file.
      for (final other in _queue) {
        if (other != entry && other._reading?.file?.path == file.path) {
          other._reading!
            ..file = null
            ..warning = '同一份文件已另行打开，此处后续记录仅留在队列中。';
        }
      }
      if (!await file.exists()) return;
      state.decode(jsonDecode(await file.readAsString()));
      if (state.last case final point?) {
        await _readPoint(entry, point, revision);
        state.seen = entry._page;
      }
    } on FormatException {
      state.damaged = true;
      state.warning = _damaged.message;
    } on FileSystemException catch (error) {
      state.file = null;
      state.warning = '未能读取本机阅读记录：${_errorText('读取', error)}';
    } on MoyeError catch (error) {
      state.warning = '未能恢复阅读进度：${_errorText('定位', error)}';
    } on PlatformException catch (error) {
      state.warning = '无法访问阅读记录：${_errorText('读取', error)}';
    }
  }

  Future<int> _openingBlock(int session, int block) async =>
      (await _engine.openingText(session, [
        (block: block, byte: 0),
      ])).single.openingBlock;

  Future<_ReadingChange?> _readingChange(
    List<SourceSpan> spans, {
    String? replacement,
  }) async {
    final reading = selected?._reading;
    if (reading == null) return null;
    final previous = reading.change;
    if (previous?.blocks != null) {
      final id = book!.session;
      final blocks = <int, int>{};
      for (final span in spans) {
        for (final at in [span.start, span.end]) {
          blocks[at.block] ??= await _openingBlock(id, at.block);
        }
      }
      Source mapped(Source at) => (block: blocks[at.block]!, byte: at.byte);
      spans = [
        for (final s in spans) (start: mapped(s.start), end: mapped(s.end)),
      ];
    }
    return _ReadingChange(
      previous,
      spans,
      replacement == null ? 0 : utf8.encode(replacement).length,
    );
  }

  Future<_ReadingPoint> _capture(
    QueueEntry entry,
    Source source,
    String quote,
  ) async {
    if (quote.isEmpty) throw _lost;
    final change = entry._reading!.change;
    final block = change?.blocks != null
        ? await _openingBlock(entry.book!.session, source.block)
        : source.block;
    change?.blocks?[block] = source.block;
    return _ReadingPoint((block: block, byte: source.byte), quote, change);
  }

  Future<Source> _resolve(QueueEntry entry, _ReadingPoint point) async {
    final change = entry._reading!.change;
    final at = point.at(change);
    if (at == null) throw _lost;
    final blocks = change?.blocks;
    if (blocks == null) return at;
    if (blocks[at.block] case final block?) {
      return (block: block, byte: at.byte);
    }
    // Paragraphs can be removed but never reordered by in-place edits.
    var low = 0, high = at.block;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      try {
        final original = await _openingBlock(entry.book!.session, mid);
        if (original == at.block) {
          blocks[original] = mid;
          return (block: mid, byte: at.byte);
        }
        if (original < at.block) {
          low = mid + 1;
        } else {
          high = mid - 1;
        }
      } on MoyeError catch (error) {
        if (error.code != 'invalid_source') rethrow;
        high = mid - 1;
      }
    }
    throw _lost;
  }

  Future<void> _readPoint(
    QueueEntry entry,
    _ReadingPoint point,
    int revision,
  ) async {
    final at = await _resolve(entry, point);
    final id = entry.book!.session;
    final index = await _engine.locate(id, at);
    final result = await _engine.page(id, index, book: entry.publication);
    var leaf = result.page;
    var offset = 0, byte = at.byte;
    while (leaf != null && _current(revision)) {
      final first = leaf.glyphs.indexWhere(
        (g) => g.source == (block: at.block, byte: byte),
      );
      if (first < 0) throw _lost;
      for (var i = first; i < leaf.glyphs.length; i++) {
        final glyph = leaf.glyphs[i];
        final text = leaf.originalAt(i);
        if (glyph.source != (block: at.block, byte: byte) ||
            !point.quote.startsWith(text, offset)) {
          throw _lost;
        }
        byte = glyph.endByte;
        offset += text.length;
        if (offset == point.quote.length) {
          entry._showBody(result, at);
          entry._proofTarget = at;
          return;
        }
      }
      // Reflow may split the saved excerpt across a page boundary.
      leaf = (await _engine.proofPage(
        id,
        leaf.index + 1,
        entry.publication,
      )).page;
    }
    throw _lost;
  }

  void _rememberReading() {
    final entry = selected;
    final state = entry?._reading;
    final leaf = visiblePage;
    if (_closed ||
        _preferencesFile == null ||
        busy ||
        state == null ||
        state.damaged ||
        leaf == null ||
        state.seen == leaf ||
        part != BookPart.body ||
        sample != null) {
      return;
    }
    state.seen = leaf;
    final at = entry!._anchor;
    if (at == null) return;
    final i = leaf.glyphs.indexWhere((g) => g.source == at);
    if (i < 0) return;
    final quote = _quote(leaf, i);
    if (quote.isNotEmpty && state.change?.blocks == null) {
      state.last = _ReadingPoint(at, quote, state.change);
      if (state.file == null) return;
    }
    Future<bool> record() async {
      try {
        final point = await _capture(entry, at, quote);
        if (state.seen != leaf) return false;
        state.last = point;
        return true;
      } on MoyeError catch (error) {
        state.warning = '未能核实阅读位置：${error.message}';
        if (entry == selected) _localNotice(state.warning!);
        return false;
      }
    }

    // Queue the native lookup before a following edit or close can change
    // the session. Only disk writes wait for earlier preference writes.
    final ready = state.change?.blocks != null || quote.isEmpty
        ? record()
        : null;
    _saving = _saving.then((_) async {
      if (ready != null && !await ready ||
          state.seen != leaf ||
          state.file == null) {
        return;
      }
      try {
        await state.write(state.file!, state.fileRevision);
        state.warning = null;
      } on FileSystemException catch (error) {
        state.warning = '未能记住阅读进度：${_errorText('保存', error)}';
        if (entry == selected) _localNotice(state.warning!);
      }
    });
  }

  Future<void> _copyReading(QueueEntry entry, File copy) async {
    final state = entry._reading;
    if (state == null || state.damaged) return;
    await _saving;
    final snapshot = _Reading();
    Future<_ReadingPoint> resolve(_ReadingPoint point) async {
      try {
        return _ReadingPoint(await _resolve(entry, point), point.quote);
      } on MoyeError catch (error) {
        if (![
          'reading',
          'hidden_source',
          'invalid_source',
        ].contains(error.code)) {
          rethrow;
        }
        return _ReadingPoint(null, point.quote);
      }
    }

    try {
      if (copy.path != state.file?.path && await copy.exists()) {
        _appendNotice('此副本已有本机阅读记录，未覆盖。');
        return;
      }
      if (state.last case final last?) snapshot.last = await resolve(last);
      snapshot.marks = [
        for (final m in state.marks)
          Ribbon._(await resolve(m._point), m.kind, m.note),
      ];
      await snapshot.write(copy);
      if (entry.path == null) {
        state
          ..file = copy
          ..fileRevision = state.change;
      }
      if (snapshot.marks.any((m) => m.detached)) {
        _appendNotice('副本中有夹签无法核实位置，已保留备注。');
      }
    } on FileSystemException catch (error) {
      _appendNotice('未能保存副本的阅读记录：${_errorText('保存', error)}');
    } on MoyeError catch (error) {
      _appendNotice('未能保存副本的阅读记录：${error.message}');
    }
  }

  Future<void> _updateReading(
    String label,
    FutureOr<void> Function(_Reading next) edit, {
    bool reset = false,
  }) => _run(label, (revision) async {
    final state = selected?._reading;
    if (state == null) throw const MoyeError('reading', '请先打开可重排文稿。');
    if (state.damaged && !reset) {
      throw const MoyeError('reading', '请先清除损坏的本机阅读记录。');
    }
    await _saving;
    if (!_current(revision)) return;
    final next = _Reading()
      ..last = state.last
      ..marks = [...state.marks];
    await edit(next);
    if (state.file case final file?) await next.write(file, state.fileRevision);
    state
      ..marks = next.marks
      ..last = next.last
      ..warning = null
      ..damaged = false;
    if (next.last == null) state.seen = page;
  }, exclusive: true);

  Future<void> addRibbon(
    BookPage leaf,
    Source at,
    RibbonKind kind,
    String note,
  ) => _updateReading('添加夹签', (next) async {
    final quote = ribbonTargets[at];
    if (leaf != visiblePage || quote == null) throw _lost;
    final point = await _capture(selected!, at, quote);
    next.marks.add(Ribbon._(point, kind, _ribbonNote(note)));
  });

  String _ribbonNote(String value) {
    if (value.length > 1024) {
      throw const MoyeError('reading', '夹签备注过长，请缩短后再保存。');
    }
    return value.trim();
  }

  Future<void> editRibbon(Ribbon mark, RibbonKind kind, String note) =>
      _updateReading('编辑夹签', (next) {
        final i = next.marks.indexOf(mark);
        if (i < 0) throw _lost;
        next.marks[i] = Ribbon._(mark._point, kind, _ribbonNote(note));
      });

  Future<void> deleteRibbon(Ribbon mark) => _updateReading('删除夹签', (next) {
    if (!next.marks.remove(mark)) throw _lost;
  });

  Future<void> clearReading({bool includeRibbons = false}) =>
      _updateReading('清除阅读进度', (next) {
        next.last = null;
        if (includeRibbons) next.marks.clear();
      }, reset: includeRibbons);

  Future<void> jumpRibbon(Ribbon mark) => _run('定位夹签', (revision) async {
    final entry = selected;
    if (entry == null || !ribbons.contains(mark)) throw _lost;
    await _readPoint(entry, mark._point, revision);
  }, exclusive: true);
}
