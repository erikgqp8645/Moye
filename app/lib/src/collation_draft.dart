part of 'collation.dart';

String _digest(Object data) =>
    JsonUtf8Encoder().fuse(sha256).convert(data).toString();

typedef _Decision = (Reading?, String);

class CollationDraft {
  CollationDraft(Collation book, this.index, this.append)
    : _signature = book.signature,
      _decisions = [for (final d in book.differences) (d.choice, d.note)];

  CollationDraft._(this._signature, this.index, this.append, this._decisions);

  final String _signature;
  final int index;
  final bool append;
  final List<_Decision> _decisions;

  static const maxNoteLength = 240;
  static const _maxBytes = 32 * 1024 * 1024;
  static const _invalid = FormatException('对勘暂存损坏或版本不兼容。');

  static Future<Directory> library() async => Directory.fromUri(
    (await Preferences.location()).parent.uri.resolve('collations/'),
  );

  static File file(Directory dir, Collation book) =>
      File.fromUri(dir.uri.resolve('${book.signature}.json'));

  static Future<void> clearAll(Directory dir) async {
    if (!await dir.exists()) return;
    final name = RegExp(r'^[a-f0-9]{64}\.json$');
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is File && name.hasMatch(entry.uri.pathSegments.last)) {
        await entry.delete();
      }
    }
  }

  Future<void> save(File file) => Isolate.run(() async {
    if (index < 0 || index >= _decisions.length) throw _invalid;
    final data = {
      'version': 1,
      'signature': _signature,
      'index': index,
      'append': append,
      'decisions': [
        for (final (choice, note) in _decisions)
          if (note.characters.length <= maxNoteLength)
            [choice?.name, note]
          else
            throw const FormatException('按语超过 $maxNoteLength 字，请缩短后再暂存。'),
      ],
    };
    final bytes = utf8.encode(jsonEncode({...data, 'checksum': _digest(data)}));
    if (bytes.length > _maxBytes) throw const FormatException('对勘暂存过大，请缩短按语。');
    await writeSetting(file, bytes);
  });

  static Future<CollationDraft> read(File file) => Isolate.run(() async {
    if (await file.length() > _maxBytes) throw _invalid;
    final data = jsonDecode(await file.readAsString());
    if (data
        case {
          'version': 1,
          'signature': final String signature,
          'index': final int index,
          'append': final bool append,
          'decisions': final List entries,
          'checksum': final String checksum,
        }
        when index >= 0 &&
            index < entries.length &&
            entries.length <= _Comparison.maxChanges) {
      data.remove('checksum');
      if (checksum != _digest(data)) throw _invalid;
      final decisions = <_Decision>[];
      for (final entry in entries) {
        if (entry case [final String? name, final String note]
            when note.characters.length <= maxNoteLength) {
          final choice = switch (name) {
            null => null,
            'left' => Reading.left,
            'right' => Reading.right,
            _ => throw _invalid,
          };
          decisions.add((choice, note));
        } else {
          throw _invalid;
        }
      }
      return CollationDraft._(signature, index, append, decisions);
    }
    throw _invalid;
  });

  void apply(Collation book) {
    if (book.signature != _signature ||
        book.differences.length != _decisions.length) {
      throw const FormatException('甲乙底本或异文对齐与暂存不符。');
    }
    for (final (i, d) in book.differences.indexed) {
      final (choice, note) = _decisions[i];
      d.choice = choice;
      d.note = note;
    }
  }
}
