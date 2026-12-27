import 'package:material_ui/material_ui.dart';

import 'book.dart';
import 'panels.dart';
import 'reader.dart';
import 'text_search.dart';

Future<void> openTextSearch(BuildContext context, Reader reader) async {
  final opened = reader.selected?.book;
  if (opened == null || opened.edition != null || reader.busy) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('请在工作台空闲时选择一份可重排书稿。')));
    return;
  }
  await showDialog<void>(
    context: context,
    barrierColor: const Color(0x24000000),
    builder: (_) => _SearchDialog(reader, opened),
  );
}

class _SearchDialog extends StatefulWidget {
  const _SearchDialog(this.reader, this.opened);
  final Reader reader;
  final OpenBook opened;

  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  final _query = TextEditingController();
  final _replacement = TextEditingController();
  late OpenBook _opened = widget.opened;
  Reader get reader => widget.reader;
  SearchMatch? _match;
  SourceSpan? _cursor;
  bool _scripts = false;
  bool _variants = false;
  bool _busy = false;
  int _changes = 0;
  String? _notice;
  String? _error;

  @override
  void dispose() {
    _query.dispose();
    _replacement.dispose();
    super.dispose();
  }

  void _reset() {
    _cursor = null;
    _match = null;
    _error = _notice = null;
  }

  bool get _composing => [
    _query,
    _replacement,
  ].any((c) => c.value.isComposingRangeValid && !c.value.composing.isCollapsed);

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _composing) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = _notice = null;
    });
    try {
      if (reader.busy || reader.book != _opened) throw staleSearch;
      await action();
    } on MoyeError catch (error) {
      _error = error.message;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find({bool backwards = false, String prefix = ''}) async {
    final from = backwards ? _cursor?.start : _cursor?.end;
    _match = null;
    final found = await reader.findText(
      _opened,
      _query.text,
      from: from,
      backwards: backwards,
      scripts: _scripts,
      variants: _variants,
    );
    _match = found;
    _cursor = found?.hit.range;
    if (found == null) {
      _notice =
          prefix +
          (from == null
              ? '未找到匹配原文。'
              : backwards
              ? '已到稿首，再按上一处从稿末查找。'
              : '已到稿末，再按下一处从稿首查找。');
    } else if (prefix.isNotEmpty) {
      _notice = prefix;
    }
  }

  void _afterEdit() {
    if (reader.failed) throw MoyeError('edit', reader.message!);
    final next = reader.book;
    if (next == null || next.session != _opened.session || next == _opened) {
      throw staleSearch;
    }
    _opened = next;
    _reset();
  }

  Future<void> _replace() async {
    if (_busy || _composing) return;
    final match = _match!;
    final text = _replacement.text;
    if (text.characters.length > 128) {
      setState(() => _error = '替换文字最多 128 个字素。');
      return;
    }
    FocusScope.of(context).unfocus();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('只替换这一处？'),
        content: Text(
          '正文第 ${match.page.index + 1} 页\n原字：${match.hit.text}\n改为：$text\n\n按输入改这一处原字，不改其他匹配项。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认替换'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(() async {
      await reader.replaceMatch(match, text);
      if (!mounted) return;
      _afterEdit();
      _changes++;
      // The inverse patch is expressed in the new manuscript's UTF-8 bytes.
      _cursor = _opened.undoCorrection!.range;
      await _find(prefix: '已替换一处。');
    });
  }

  Future<void> _undo() async {
    final start = _opened.undoCorrection!.range.start;
    await reader.undo();
    if (!mounted) return;
    _afterEdit();
    _changes--;
    _cursor = (start: start, end: start);
    if (_query.text.trim().isNotEmpty) {
      await _find(prefix: '已撤销替换。');
    } else {
      _notice = '已撤销替换。';
    }
  }

  @override
  Widget build(BuildContext context) {
    final match = _match;
    final canFind = !_busy && _query.text.trim().isNotEmpty;
    final canReplace =
        !_busy &&
        match != null &&
        match.issue == null &&
        _replacement.text.trim().isNotEmpty &&
        _replacement.text != match.hit.text;
    return PopScope(
      canPop: !_busy,
      child: Dialog(
        alignment: Alignment.bottomCenter,
        insetPadding: const EdgeInsets.all(12),
        child: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '查找与替换',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: '返回书页',
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                TextField(
                  controller: _query,
                  enabled: !_busy,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '查找原文',
                    isDense: true,
                  ),
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(_reset),
                  onSubmitted: (_) => _run(_find),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('简繁通查'),
                      selected: _scripts,
                      onSelected: _busy
                          ? null
                          : (value) => setState(() {
                              _scripts = value;
                              _reset();
                            }),
                    ),
                    FilterChip(
                      label: const Text('含异体'),
                      selected: _variants,
                      onSelected: _busy
                          ? null
                          : (value) => setState(() {
                              _variants = value;
                              _reset();
                            }),
                    ),
                  ],
                ),
                Text(
                  '按现稿原字逐段查找，保留标点，跳过隐藏段。'
                  '${_scripts ? '简繁按字典单字对应，不辨词义。' : ''}'
                  '${_variants ? '按常见异体字对（如髙／高）查找，忽略汉字变体选择符，不按读音匹配。' : ''}',
                  style: detail,
                ),
                if (_busy) const LinearProgressIndicator(),
                if (match != null) ...[
                  Text(
                    '正文第 ${match.page.index + 1} 页 · 原稿第 ${match.hit.range.start.block + 1} 段',
                    style: fieldLabel,
                  ),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: match.hit.before),
                        TextSpan(
                          text: match.hit.text,
                          style: const TextStyle(
                            color: ink,
                            backgroundColor: Color(0xffffe3a1),
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextSpan(text: match.hit.after),
                      ],
                    ),
                  ),
                  if (match.printed.isNotEmpty &&
                      match.printed != match.hit.text)
                    Text('排印：${match.printed}', style: detail),
                  if (match.issue case final issue?)
                    Text(issue, style: const TextStyle(color: seal)),
                ],
                if (_notice case final notice?)
                  Text(notice, style: const TextStyle(color: pine)),
                if (_error case final error?)
                  Text(error, style: const TextStyle(color: seal)),
                TextField(
                  controller: _replacement,
                  enabled: !_busy,
                  decoration: const InputDecoration(
                    labelText: '替换为（原字）',
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() => _error = null),
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  children: [
                    if (_changes > 0 &&
                        _opened.undoCorrection?.original != null)
                      TextButton(
                        onPressed: _busy ? null : () => _run(_undo),
                        child: const Text('撤销替换'),
                      ),
                    TextButton(
                      onPressed: canFind
                          ? () => _run(() => _find(backwards: true))
                          : null,
                      child: const Text('上一处'),
                    ),
                    FilledButton.tonal(
                      onPressed: canFind ? () => _run(_find) : null,
                      child: const Text('下一处'),
                    ),
                    FilledButton(
                      onPressed: canReplace ? _replace : null,
                      child: const Text('替换此处'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
