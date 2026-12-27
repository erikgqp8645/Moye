part of 'reader.dart';

typedef _Snapshot = ({File file, int time, String title});

// Each published .moye is self-contained. A missing or torn index must never
// make the last successful save undiscoverable.
class RecoveryDraft {
  RecoveryDraft._(this._id);

  final String _id;
  final _versions = <_Snapshot>[];
  _Snapshot? _lastGood;

  String get title => _versions.first.title;
  String get number => _id.substring(0, 6);
  DateTime get modified =>
      DateTime.fromMicrosecondsSinceEpoch(_versions.first.time);

  static final _name = RegExp(
    r'^([a-f0-9]{32})-(\d{1,18})-(.+)\.moye$',
    dotAll: true,
  );

  static Future<List<RecoveryDraft>> _read(Directory root) async {
    final drafts = <String, RecoveryDraft>{};
    await for (final file in root.list(followLinks: false)) {
      if (file is! File) continue;
      final match = _name.firstMatch(p.basename(file.path));
      if (match == null) continue;
      final id = match[1]!;
      final draft = drafts.putIfAbsent(id, () => RecoveryDraft._(id));
      draft._versions.add((
        file: file,
        time: int.parse(match[2]!),
        title: match[3]!,
      ));
    }
    for (final draft in drafts.values) {
      draft._versions.sort((a, b) => b.time.compareTo(a.time));
    }
    return drafts.values.toList();
  }

  factory RecoveryDraft._new() {
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return RecoveryDraft._(id);
  }

  Future<void> _save(Directory root, Engine engine, QueueEntry entry) async {
    final label = String.fromCharCodes(entry.title.runes.take(36))
        .replaceAll(RegExp(r'[\x00-\x1f/\\:*?"<>|]'), '_')
        .trim();
    final title = label.isEmpty ? '未题名' : label;
    final time = max(
      DateTime.now().microsecondsSinceEpoch,
      (_versions.firstOrNull?.time ?? 0) + 1,
    );
    final file = File(p.join(root.path, '$_id-$time-$title.moye'));
    await entry._writeManuscript(engine, file.path);
    final previous = _lastGood;
    final version = (file: file, time: time, title: title);
    _lastGood = version;
    _versions.insert(0, version);
    // After falling back from a damaged file, keep the version we actually
    // opened rather than the one with the newest timestamp.
    for (final old in _versions.skip(1).toList()) {
      if (old != previous) await _remove(old);
    }
  }

  Future<void> _remove(_Snapshot version) async {
    try {
      await version.file.delete();
    } on PathNotFoundException {
      // The local copy has already been removed.
    }
    _versions.remove(version);
  }
}

class _Recovery {
  _Recovery(this.reader, File preferences)
    : root = Directory.fromUri(preferences.parent.uri.resolve('.recovery'));

  final Reader reader;
  final Directory root;
  File get _disabled => File.fromUri(root.uri.resolve('disabled'));
  final pending = <RecoveryDraft>[];
  final attached = <QueueEntry, RecoveryDraft>{};
  final _dirty = <QueueEntry>{};
  bool ready = false;
  bool enabled = false;
  String? warning;
  String? _failedAction;
  Timer? _delay;
  Timer? _limit;
  bool _due = false;
  Future<bool> _tail = Future.value(true);

  Future<bool> _serial(String label, Future<void> Function() action) {
    return _tail = _tail.then((_) async {
      try {
        await action();
        if (_failedAction == label) warning = null;
        return true;
      } on Exception catch (error) {
        final text = '$label失败：${reader._errorText(label, error)}';
        _failedAction = label;
        warning = text;
        reader._localNotice(text);
        return false;
      }
    });
  }

  Future<bool> load() => _serial('读取本机草稿', () async {
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      ready = enabled = true;
      return;
    }
    if (type != FileSystemEntityType.directory) {
      throw const MoyeError('recovery', '草稿目录不可用，请手动保存书稿。');
    }
    pending.addAll(await RecoveryDraft._read(root));
    enabled =
        await FileSystemEntity.type(_disabled.path, followLinks: false) ==
        FileSystemEntityType.notFound;
    ready = true;
  });

  Future<bool> setEnabled(bool value) => _serial('更改自动保存设置', () async {
    if (enabled == value) return;
    if (!value) {
      await writeSetting(_disabled, Uint8List.fromList([1]));
      _cancelTimers();
      _dirty.clear();
      enabled = false;
    } else {
      await _disabled.delete();
      enabled = true;
      for (final entry in reader.queue) {
        if (entry.unsaved) changed(entry);
      }
    }
  });

  void changed(QueueEntry entry) {
    if (reader._closed ||
        reader.showingExample ||
        entry.book == null ||
        entry.isEdition) {
      return;
    }
    if (identical(entry.draft, example) && !entry.canRestore) return;
    if (!enabled && !attached.containsKey(entry)) return;
    _dirty.add(entry);
    _delay?.cancel();
    _delay = Timer(const Duration(seconds: 2), flush);
    _limit ??= Timer(const Duration(seconds: 10), flush);
  }

  void replaced(QueueEntry old, QueueEntry entry) {
    _dirty.remove(old);
    if (attached.remove(old) case final draft?) attached[entry] = draft;
  }

  void leaving(QueueEntry? entry) {
    if (_dirty.contains(entry)) unawaited(flush());
  }

  void idle() {
    if (_due || _dirty.any((entry) => !entry.unsaved)) unawaited(flush());
  }

  void _cancelTimers() {
    _delay?.cancel();
    _limit?.cancel();
    _limit = null;
    _due = false;
  }

  Future<void> flush({bool force = false}) async {
    _cancelTimers();
    for (final entry in _dirty.toList()) {
      unawaited(
        _serial('自动保存《${entry.title}》', () async {
          if (!_dirty.contains(entry)) return;
          if (enabled && entry.unsaved) await root.create(recursive: true);
          // Do not send a stale editor buffer while Rust is changing the same
          // session. After this check the bridge request is sent synchronously.
          if (reader.busy && !force) {
            _due = true;
            return;
          }
          if (!_dirty.remove(entry)) return;
          if (!entry.unsaved) {
            if (attached.remove(entry) case final draft?) await _clear(draft);
            return;
          }
          if (!enabled) return;
          final draft = attached.putIfAbsent(entry, RecoveryDraft._new);
          try {
            await draft._save(root, reader._engine, entry);
          } on Exception {
            if (attached[entry] == draft) _dirty.add(entry);
            rethrow;
          }
        }),
      );
    }
    await _tail;
  }

  Future<void> _clear(RecoveryDraft draft) async {
    try {
      for (final version in draft._versions.reversed.toList()) {
        await draft._remove(version);
      }
      pending.remove(draft);
    } on FileSystemException {
      if (!pending.contains(draft)) pending.add(draft);
      rethrow;
    }
  }

  Future<bool> forget(QueueEntry entry) {
    _dirty.remove(entry);
    final draft = attached.remove(entry);
    if (draft == null) return Future.value(true);
    return _serial('清除本机草稿', () => _clear(draft));
  }

  Future<bool> discardOpen() async {
    _cancelTimers();
    _dirty.clear();
    var ok = true;
    for (final entry in attached.keys.toList()) {
      final draft = attached[entry]!;
      if (!await forget(entry)) {
        pending.remove(draft);
        attached[entry] = draft;
        ok = false;
      }
    }
    if (!ok) {
      // Exit was cancelled. Keep protecting the entries already cleared.
      for (final entry in reader.queue) {
        if (entry.unsaved) changed(entry);
      }
    }
    return ok;
  }
}

extension ManuscriptRecovery on Reader {
  bool get recoveryAvailable => _recovery?.ready ?? false;
  bool get autoSaveEnabled => _recovery?.enabled ?? false;
  String? get recoveryWarning => _recovery?.warning;
  List<RecoveryDraft> get recoveryDrafts {
    final store = _recovery;
    if (store == null) return const [];
    return [
      ...store.pending,
      ...store.attached.values.where((draft) => draft._versions.isNotEmpty),
    ]..sort((a, b) => b.modified.compareTo(a.modified));
  }

  bool recoveryInUse(RecoveryDraft draft) =>
      _recovery?.attached.containsValue(draft) ?? false;

  Future<void> flushRecovery() async => _recovery?.flush();

  Future<bool> discardRecoveryOnExit() async {
    if (_closed || busy) return false;
    if (_recovery == null) return true;
    var ok = false;
    await _run('清除本机草稿', (_) async {
      ok = await _recovery!.discardOpen();
    }, exclusive: true);
    return ok;
  }

  Future<bool> setAutoSaveEnabled(bool enabled) async {
    final store = _recovery;
    if (store == null || !store.ready || _closed) return false;
    return store.setEnabled(enabled);
  }

  Future<bool> clearRecoveryDraft(RecoveryDraft draft) async {
    final store = _recovery;
    if (store == null || _closed || busy) return false;
    for (final entry in store.attached.entries) {
      if (entry.value == draft) return store.forget(entry.key);
    }
    if (!store.pending.remove(draft)) return false;
    return store._serial('清除本机草稿', () => store._clear(draft));
  }

  Future<bool> recoverDraft(RecoveryDraft draft) async {
    final store = _recovery;
    if (store == null || _closed || busy || !store.pending.contains(draft)) {
      return false;
    }
    await _run('恢复书稿', (revision) async {
      MoyeError? failure;
      for (final version in draft._versions) {
        try {
          await _open(
            revision,
            _engine.openFile(version.file.path, options),
            null,
            recovered: draft,
          );
          if (!_current(revision)) return;
          draft._lastGood = version;
          if (failure != null) {
            _appendNotice('最新草稿无法打开，已恢复上一份。${failure.message}');
          }
          _appendNotice('已恢复《${selected!.title}》，请另存书稿。');
          return;
        } on MoyeError catch (error) {
          if (!store.pending.contains(draft)) rethrow;
          failure ??= error;
        }
      }
      throw MoyeError('recovery', '无法恢复，已保留本机草稿。${failure!.message}');
    }, exclusive: true);
    return !_closed && store.attached[selected] == draft;
  }
}
