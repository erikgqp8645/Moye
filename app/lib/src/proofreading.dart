import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'book.dart';
import 'panels.dart';
import 'reader.dart';
import 'text_search.dart';

typedef _Ignored = (Source, ProofKind, String);

extension on ProofSuspect {
  _Ignored get key => (hit.range.start, kind, hit.text);

  IconData get icon => switch (kind) {
    ProofKind.width => Icons.space_bar,
    ProofKind.repeated => Icons.all_inclusive,
    ProofKind.number => Icons.tag,
    ProofKind.unpaired => Icons.format_quote,
  };

  String get hint => switch (kind) {
    ProofKind.width => '此处与前后用字的宽度不同，请核对全角、半角。',
    ProofKind.repeated => '相邻标点重复，请核对是否有意重叠。',
    ProofKind.number => '字母 ${hit.text} 可能是数字 $suggestion，请核对底本。',
    ProofKind.unpaired => '本段未找到配对符号。跨段引语可忽略，不确定时不猜补。',
  };
}

class ProofreadingPanel extends StatefulWidget {
  const ProofreadingPanel(
    this.reader,
    this.opened, {
    super.key,
    required this.compact,
  });
  final Reader reader;
  final OpenBook opened;
  final bool compact;

  @override
  State<ProofreadingPanel> createState() => _ProofreadingPanelState();
}

class _ProofreadingPanelState extends State<ProofreadingPanel> {
  final _list = ScrollController();
  final _suggestion = TextEditingController();
  final _items = <ProofSuspect>[];
  final _pages = <Source, int>{};
  var _ignored = <_Ignored>{};
  var _visible = <ProofSuspect>[];
  late OpenBook _opened = widget.opened;
  Reader get reader => widget.reader;
  ProofKind? _kind;
  bool _pending = true;
  bool _busy = false;
  bool _scanning = false;
  bool _showPage = false;
  int _changes = 0;
  int _index = -1;
  SearchMatch? _match;
  String? _error;
  static const _extent = 84.0;

  @override
  void initState() {
    super.initState();
    _run(_scan);
  }

  @override
  void dispose() {
    _list.dispose();
    _suggestion.dispose();
    super.dispose();
  }

  bool get _composing {
    final input = _suggestion.value;
    return input.isComposingRangeValid && !input.composing.isCollapsed;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || _composing) return;
    if (_match != null) FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (reader.busy || reader.book != _opened) throw staleSearch;
      await action();
    } on MoyeError catch (error) {
      _error = error.message;
      if (reader.book != _opened || error.code == 'stale_selection') {
        _match = null;
        _index = -1;
      }
    } finally {
      if (mounted) setState(() => _busy = _scanning = false);
    }
  }

  Future<void> _scan({Source? resume}) async {
    _scanning = true;
    _match = null;
    _index = -1;
    _pages.clear();
    _visible.clear();
    _items.clear();
    Source? cursor;
    do {
      final batch = await reader.proofread(_opened, from: cursor);
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      setState(() => _items.addAll(batch.items));
      cursor = batch.next;
    } while (cursor != null);
    _scanning = false;
    await _filter(resume: resume);
  }

  Future<void> _filter({Source? resume}) async {
    _visible = [
      for (final item in _items)
        if ((_kind == null || item.kind == _kind) &&
            (!_pending || !_ignored.contains(item.key)))
          item,
    ];
    _match = null;
    _index = -1;
    if (_visible.isEmpty) return;
    var index = resume == null
        ? 0
        : _visible.indexWhere((item) => !item.hit.range.start.before(resume));
    if (index == -1) index = 0;
    // Don't force a long book to paginate up to a distant first suspect.
    if (resume != null || _visible[index].page != null) await _select(index);
  }

  Future<void> _select(int index) async {
    final item = _visible[index];
    setState(() {
      _match = null;
      _index = index;
    });
    final match = await reader.locateSuspect(_opened, item);
    if (!mounted) return;
    _match = match;
    _pages[item.hit.range.start] = match.page.index;
    _suggestion.text = item.suggestion ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_list.hasClients) return;
      final pos = _list.position;
      final top = index * _extent;
      if (top < pos.pixels ||
          top + _extent > pos.pixels + pos.viewportDimension) {
        _list.jumpTo(top.clamp(0.0, pos.maxScrollExtent));
      }
    });
  }

  Future<void> _next() => _select((_index + 1) % _visible.length);

  Future<void> _ignore() async {
    final item = _visible[_index];
    if (!_ignored.remove(item.key)) _ignored.add(item.key);
    if (_pending) {
      await _filter(resume: item.hit.range.end);
    } else {
      await _next();
    }
  }

  Future<void> _edit({required bool undo}) async {
    final original = undo ? _opened.undoCorrection!.range : _match!.hit.range;
    final text = undo ? _opened.undoCorrection!.original! : _suggestion.text;
    if (undo) {
      await reader.undo();
    } else {
      await reader.replaceMatch(_match!, text);
    }
    if (!mounted) return;
    if (reader.failed) throw MoyeError('edit', reader.message!);
    final next = reader.book;
    if (next == null || next.session != _opened.session || next == _opened) {
      throw staleSearch;
    }
    _opened = next;
    _changes += undo ? -1 : 1;
    // Keep only manual dismissals, not the old candidates or page numbers.
    final end = original.start.byte + utf8.encode(text).length;
    final delta = end - original.end.byte;
    _ignored = {
      for (final (at, kind, old) in _ignored)
        if (at.block != original.start.block || at.before(original.start))
          (at, kind, old)
        else if (!at.before(original.end))
          ((block: at.block, byte: at.byte + delta), kind, old),
    };
    await _scan(resume: original.start);
  }

  Future<void> _confirm() async {
    if (_busy || _composing) return;
    final match = _match!;
    final text = _suggestion.text;
    if (text.characters.length > 128) {
      setState(() => _error = '建议最多 128 个字素。');
      return;
    }
    FocusScope.of(context).unfocus();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('只修改这一处原文？'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text('正文第 ${match.page.index + 1} 页 · 原文', style: detail),
            _excerpt(match.hit),
            const Text('改为', style: detail),
            _excerpt(match.hit, replacement: text),
            const Text('不改其他疑点，不回写底本。', style: detail),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('只改本处'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(() {
      if (_match != match || _suggestion.text != text) throw staleSearch;
      return _edit(undo: false);
    });
  }

  Widget _excerpt(TextHit hit, {bool compact = false, String? replacement}) =>
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: hit.before),
            TextSpan(
              text: replacement ?? hit.text,
              style: TextStyle(
                backgroundColor: replacement == null
                    ? const Color(0xffffe6ae)
                    : const Color(0xffdcece3),
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(text: hit.after),
          ],
        ),
        maxLines: compact ? 1 : null,
        overflow: compact ? TextOverflow.ellipsis : null,
        style: const TextStyle(fontSize: 16, height: 1.5, color: ink),
      );

  Widget _row(BuildContext context, int index) {
    final item = _visible[index];
    final page = _pages[item.hit.range.start] ?? item.page;
    final ignored = _ignored.contains(item.key);
    return Material(
      color: index == _index ? const Color(0xffe1ede7) : surface,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        onTap: _busy ? null : () => _run(() => _select(index)),
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              Row(
                spacing: 8,
                children: [
                  Icon(item.icon, size: 17, color: muted),
                  Expanded(
                    child: Text(
                      item.kind.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: fieldLabel,
                    ),
                  ),
                  if (ignored) const Text('已忽略', style: detail),
                  Text(
                    page == null ? '正文待排' : '正文第 ${page + 1} 页',
                    style: detail,
                  ),
                ],
              ),
              _excerpt(item.hit, compact: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filters() => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      DropdownButton<ProofKind>(
        value: _kind,
        hint: const Text('全部类型'),
        underline: const SizedBox.shrink(),
        style: fieldLabel,
        icon: const Icon(Icons.unfold_more, size: 18),
        items: [
          const DropdownMenuItem(child: Text('全部类型')),
          for (final kind in ProofKind.values)
            DropdownMenuItem(value: kind, child: Text(kind.label)),
        ],
        onChanged: _busy
            ? null
            : (kind) => _run(() {
                _kind = kind;
                return _filter();
              }),
      ),
      FilterChip(
        selected: _pending,
        label: const Text('仅看待确认'),
        onSelected: _busy
            ? null
            : (value) => _run(() {
                _pending = value;
                return _filter();
              }),
      ),
    ],
  );

  Widget _editor(SearchMatch match) {
    final item = _visible[_index];
    final ignored = _ignored.contains(item.key);
    final editable = !_busy && !ignored && match.issue == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Row(
          children: [
            const Expanded(child: Text('本处校改', style: fieldLabel)),
            if (widget.compact)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _showPage = true),
                child: const Text('查看正文'),
              ),
            Text('${_index + 1} / ${_visible.length}', style: detail),
          ],
        ),
        Text(item.hint, style: detail),
        Row(
          children: [
            const Text('原文　', style: detail),
            Expanded(child: _excerpt(match.hit)),
          ],
        ),
        if (match.printed.isEmpty)
          const Text('此处在排印页中隐藏，按原文核对。', style: detail),
        if (match.issue case final issue?)
          Text(
            match.printed.isEmpty ? '此处含受保护的隐藏符号。如需修改，请切回原样句读后再查。' : issue,
            style: detail,
          )
        else
          TextField(
            controller: _suggestion,
            enabled: editable,
            decoration: const InputDecoration(
              labelText: '建议（仅替换标亮原字）',
              hintText: '核对后手动输入',
              suffixIcon: Icon(Icons.edit_outlined, size: 17),
              isDense: true,
            ),
          ),
        const Text('确认后只修改这一处原文。', style: detail),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 6,
          runSpacing: 6,
          children: [
            OutlinedButton(
              onPressed: _busy ? null : () => _run(_ignore),
              child: Text(ignored ? '恢复待确认' : '忽略'),
            ),
            ValueListenableBuilder(
              valueListenable: _suggestion,
              builder: (context, value, _) => FilledButton(
                onPressed:
                    editable &&
                        value.text.trim().isNotEmpty &&
                        value.text != match.hit.text
                    ? _confirm
                    : null,
                child: const Text('确认修正'),
              ),
            ),
            OutlinedButton(
              onPressed: _busy ? null : () => _run(_next),
              child: const Text('下一处'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_showPage && widget.compact) {
      return TextButton.icon(
        onPressed: () => setState(() => _showPage = false),
        icon: const Icon(Icons.keyboard_arrow_up),
        label: const Text('返回符号与数字检查'),
      );
    }
    return PopScope(
      canPop: !_busy || _scanning,
      child: LayoutBuilder(
        builder: (context, box) {
          final listHeight = math.max(
            142.0,
            box.maxHeight - (_match == null ? 240 : 475),
          );
          return SizedBox.expand(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: '返回书页',
                        onPressed: _busy && !_scanning
                            ? null
                            : () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back_ios_new, size: 16),
                      ),
                      if (_changes > 0)
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _run(() => _edit(undo: true)),
                          child: const Text('撤销修正'),
                        ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run(() {
                                _ignored.clear();
                                return _scan();
                              }),
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('重新检查'),
                      ),
                    ],
                  ),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '符号与数字检查',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        _scanning
                            ? '已找到 ${_items.length} 处'
                            : '${_items.where((i) => !_ignored.contains(i.key)).length} 处待确认',
                        style: fieldLabel,
                      ),
                    ],
                  ),
                  _filters(),
                  if (_busy)
                    const LinearProgressIndicator(minHeight: 2)
                  else
                    const Divider(height: 2),
                  if (_error case final error?)
                    Text(error, style: const TextStyle(color: seal)),
                  if (_scanning)
                    const Text('正在检查原稿，关闭面板可停止。', style: detail)
                  else if (_visible.isNotEmpty) ...[
                    SizedBox(
                      height: listHeight,
                      child: ListView.builder(
                        controller: _list,
                        itemExtent: _extent,
                        itemCount: _visible.length,
                        itemBuilder: _row,
                      ),
                    ),
                    const Divider(),
                    if (_match case final match?)
                      _editor(match)
                    else if (!_busy)
                      const Text('点选疑点，定位正文并查看校改建议。', style: detail),
                  ] else if (_error == null)
                    Text(
                      _items.isEmpty ? '未发现符号或数字疑点。' : '当前筛选下没有疑点。',
                      style: detail,
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
