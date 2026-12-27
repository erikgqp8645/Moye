import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'collation.dart';
import 'panels.dart';
import 'reader.dart';

Future<void> openCollation(BuildContext context, Reader reader) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CollationPanel(reader, reader.selected!),
    );

Iterable<String> _chunks(String text) sync* {
  final it = text.characters.iterator;
  while (it.moveNext(320)) {
    yield it.current;
  }
  if (it.isNotEmpty) yield it.current;
}

Future<void> showNotes(BuildContext context, String notes) {
  final lines = notes.split('\n').expand(_chunks).toList();
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('校记'),
      content: SizedBox(
        width: 620,
        height: 480,
        child: ListView.builder(
          itemCount: lines.length,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(lines[i]),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            String message;
            try {
              await Clipboard.setData(ClipboardData(text: notes));
              message = '已复制校记';
            } on PlatformException catch (e) {
              message = '无法复制：${e.message ?? e.code}';
            }
            if (!context.mounted) return;
            Navigator.pop(context);
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(message)));
          },
          child: const Text('复制全部校记'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

enum _DraftAction {
  save('暂存进度'),
  restore('恢复进度'),
  clear('清除暂存'),
  clearAll('清除全部对勘暂存');

  const _DraftAction(this.label);
  final String label;
}

enum _Leave { discard, save }

class CollationPanel extends StatefulWidget {
  const CollationPanel(this.reader, this.base, {super.key, this.onClose});
  final Reader reader;
  final QueueEntry base;
  final VoidCallback? onClose;

  @override
  State<CollationPanel> createState() => CollationPanelState();
}

class CollationPanelState extends State<CollationPanel> {
  Collation? result;
  int index = 0;
  bool append = false;
  bool changed = false;
  String? activity;
  String? error;
  String? _notice;
  int _request = 0;
  bool _locked = false;
  bool _asking = false;
  bool _hasSnapshot = false;
  bool get _embedded => widget.onClose != null;

  @override
  void initState() {
    super.initState();
    widget.reader.confirmCollation = confirmLeave;
  }

  @override
  void dispose() {
    if (widget.reader.confirmCollation == confirmLeave) {
      widget.reader.confirmCollation = null;
    }
    super.dispose();
  }

  Future<void> _compare([QueueEntry? other]) async {
    if (_locked || activity != null) return;
    final request = ++_request;
    bool active() => mounted && request == _request;
    setState(() {
      activity = '读取底本…';
      error = null;
      _notice = null;
    });
    try {
      final reader = widget.reader;
      final b = other == null
          ? await reader.pickWitness()
          : await reader.witness(other);
      if (!active() || b == null) return;
      final a = await reader.witness(widget.base);
      if (!active()) return;
      setState(() => activity = '正在本机对勘…');
      final compared = await Collation.compare(a, b);
      if (active()) result = compared;
    } on Exception catch (e) {
      if (active()) error = '无法对勘：$e';
    } finally {
      if (active()) setState(() => activity = null);
    }
  }

  Future<void> _finish() async {
    if (_locked || activity != null) return;
    _locked = true;
    setState(() {
      activity = '排印校订副本…';
      error = null;
    });
    try {
      final revision = await result!.revise(appendNotes: append);
      if (!mounted) return;
      final reader = widget.reader;
      if (reader.selected != widget.base || reader.busy) {
        error = '甲本已切换或正在处理，请回到原稿后重试。';
        return;
      }
      await reader.openDraft(
        revision.draft,
        preserveCharacters: true,
        collationNotes: revision.notes,
      );
      if (!mounted) return;
      if (reader.draft != revision.draft) {
        error = reader.message ?? '未能加入排印队列，请重试。';
        return;
      }
      _exit();
    } on Exception catch (e) {
      error = '无法排印校订副本：$e';
    } finally {
      _locked = false;
      if (mounted) setState(() => activity = null);
    }
  }

  Future<bool> _confirm(String title, String message, String action) async {
    final operation = activity;
    setState(() => activity = null);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      );
      return confirmed == true;
    } finally {
      if (mounted) setState(() => activity = operation);
    }
  }

  Future<bool> _progress(_DraftAction action) async {
    if (_locked || activity != null) return false;
    _locked = true;
    setState(() {
      activity = '正在${action.label}…';
      error = _notice = null;
    });
    try {
      final dir = await CollationDraft.library();
      if (!mounted) return false;
      if (action == _DraftAction.clearAll) {
        if (!await _confirm(
              '清除全部对勘暂存？',
              '将删除本机所有底本组合的暂存进度和按语，无法撤回。不影响原稿或已排印的副本。',
              '全部清除',
            ) ||
            !mounted) {
          return false;
        }
        await CollationDraft.clearAll(dir);
        if (!mounted) return false;
        _notice = '已清除本机全部对勘暂存。';
        return true;
      }
      final book = result!;
      final file = CollationDraft.file(dir, book);
      final exists = await file.exists();
      if (!mounted) return false;
      if (action == _DraftAction.save) {
        if (exists &&
            !_hasSnapshot &&
            !await _confirm(
              '覆盖这组底本的暂存？',
              '将用当前进度替换原有取舍与按语。也可取消后先恢复进度。',
              '覆盖暂存',
            )) {
          return false;
        }
        if (!mounted) return false;
        await CollationDraft(book, index, append).save(file);
        if (!mounted) return false;
        _notice = '已暂存进度';
      } else if (!exists) {
        error = '没有匹配的暂存。请核对甲乙顺序、原字、分段和标题层级。';
        return false;
      } else if (action == _DraftAction.restore) {
        final draft = await CollationDraft.read(file);
        if (!mounted) return false;
        if (changed &&
            !await _confirm('恢复暂存进度？', '当前未暂存的取舍、按语和位置将被替换。', '确认恢复')) {
          return false;
        }
        if (!mounted) return false;
        draft.apply(book);
        index = draft.index;
        append = draft.append;
        _request++;
        _notice = '已恢复进度';
      } else {
        if (!await _confirm(
              '清除这组底本的暂存？',
              '只删除本机这组甲乙本的暂存进度和按语，无法撤回。当前对勘不变。',
              '确认清除',
            ) ||
            !mounted) {
          return false;
        }
        await file.delete();
        if (!mounted) return false;
        _forgetSnapshot();
        _notice = '已清除暂存';
        return true;
      }
      _hasSnapshot = true;
      changed = false;
      return true;
    } on FormatException catch (e) {
      error = action == _DraftAction.restore
          ? '无法恢复进度：暂存损坏、版本不兼容或与当前甲乙本不符。'
          : e.message;
    } on FileSystemException catch (e) {
      error = '无法${action.label}：${e.osError?.message ?? e.message}';
    } on Exception catch (e) {
      error = '无法${action.label}：$e';
    } finally {
      if (action == _DraftAction.restore && error != null) _forgetSnapshot();
      _locked = false;
      if (mounted) setState(() => activity = null);
    }
    return false;
  }

  void _forgetSnapshot() {
    if (_hasSnapshot) changed = true;
    _hasSnapshot = false;
  }

  Future<bool> confirmLeave() async {
    if (!mounted || _locked || _asking) return false;
    if (!changed) return true;
    _asking = true;
    try {
      final choice = await showDialog<_Leave>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('对勘进度尚未暂存'),
          content: const Text('暂存会将位置、取舍和按语以明文保存在本机，不保存底本。放弃只丢失未暂存的改动。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('继续对勘'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, _Leave.discard),
              child: const Text('放弃'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, _Leave.save),
              child: const Text('暂存后退出'),
            ),
          ],
        ),
      );
      if (!mounted || choice == null) return false;
      return choice == _Leave.discard || await _progress(_DraftAction.save);
    } finally {
      _asking = false;
    }
  }

  void _exit() {
    if (_embedded) {
      widget.onClose!();
    } else {
      Navigator.pop(context);
    }
  }

  Future<void> close() async {
    if (await confirmLeave() && mounted) _exit();
  }

  Future<void> _changeWitness() async {
    if (!await confirmLeave() || !mounted) return;
    setState(() {
      result = null;
      error = _notice = null;
      _hasSnapshot = changed = append = false;
      index = 0;
    });
  }

  void _edit(VoidCallback update) {
    if (_locked) return;
    update();
    setState(_markChanged);
  }

  void _markChanged() {
    changed = true;
    error = _notice = null;
  }

  Widget _choose() {
    final entries = widget.reader.queue
        .where((e) => e != widget.base && !e.isEdition)
        .toList();
    return ListView.builder(
      itemCount: entries.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('甲本 · ${widget.base.name}', style: fieldLabel),
              const SizedBox(height: 10),
              const Text(
                '选择乙本，与当前甲本逐处比对。只读本地原字，保留已有删改，按各稿设置跳过版权页。不比封面、书目或原版页码。',
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _compare(),
                icon: const Icon(Icons.folder_open),
                label: const Text('打开本地乙本…'),
              ),
              const SizedBox(height: 8),
              const Text(
                '可选 TXT、DOCX、文字 EPUB、文字 PDF 或无保护的 Kindle 文字书。不读取保版成书。',
                style: detail,
              ),
              const SizedBox(height: 12),
              const Text(
                '续校请按原顺序选回同一组甲乙本，再点「恢复进度」。暂存仅在本机明文保存，不含底本。',
                style: detail,
              ),
              TextButton(
                onPressed: () => _progress(_DraftAction.clearAll),
                child: const Text('清除全部对勘暂存…'),
              ),
              if (entries.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 24),
                  child: Text('或从队列选择乙本', style: fieldLabel),
                ),
            ],
          );
        }
        final entry = entries[i - 1];
        return ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(entry.name),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _compare(entry),
        );
      },
    );
  }

  Widget _reading(Collation book, Difference d, Reading side) {
    final left = side == Reading.left;
    final p = book.passage(d, side, abbreviate: true);
    final selected = d.choice == side;
    final color = left ? seal : pine;
    final name = left ? '甲' : '乙';
    final length = left ? d.endA - d.a : d.endB - d.b;
    return Material(
      color: selected ? color.withValues(alpha: .06) : desk,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: selected ? color : border),
      ),
      child: InkWell(
        onTap: () => _edit(() => d.choice = side),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$name本 · 第 ${p.paragraph} 段',
                      style: fieldLabel,
                    ),
                  ),
                  Icon(
                    selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    color: color,
                    size: 18,
                  ),
                  const SizedBox(width: 5),
                  Text('取$name', style: fieldLabel.copyWith(color: color)),
                ],
              ),
              const SizedBox(height: 8),
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: p.before),
                    TextSpan(
                      text: length == 0 ? '〔无〕' : p.change,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                        backgroundColor: color.withValues(alpha: .12),
                      ),
                    ),
                    TextSpan(text: p.after),
                  ],
                ),
                style: const TextStyle(color: ink, fontSize: 19, height: 1.6),
              ),
              if (length > 160)
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => _LongPassage(book.passage(d, side).change),
                  ),
                  child: const Text('展开长段…'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _review(Collation book) {
    final changes = book.differences;
    final skipped = '跳过版权单元：甲 ${book.skipped.$1}、乙 ${book.skipped.$2}';
    if (changes.isEmpty) {
      return ListView(
        children: [
          Text('甲《${book.title}》与乙《${book.otherTitle}》的可见正文、分段和标题层级相同。'),
          Text(skipped, style: detail),
          TextButton(onPressed: _changeWitness, child: const Text('另选乙本')),
        ],
      );
    }
    final d = changes[index];
    final pending = changes.where((e) => e.choice == null).length;
    final status =
        _notice ??
        (changed
            ? '尚未暂存'
            : _hasSnapshot
            ? '已暂存进度'
            : null);
    return ListView(
      key: ValueKey((_request, index)),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '甲《${book.title}》  对  乙《${book.otherTitle}》',
                style: fieldLabel,
              ),
            ),
            TextButton(onPressed: _changeWitness, child: const Text('另选乙本')),
          ],
        ),
        Text('$skipped · 〈段〉表示分段，# 表示标题 · 不判断哪本有误', style: detail),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final action in [
              _DraftAction.save,
              _DraftAction.restore,
              _DraftAction.clear,
            ])
              TextButton(
                onPressed: () => _progress(action),
                child: Text(action.label),
              ),
            Text(
              status == null ? '本机明文 · 不存底本' : '$status · 本机明文',
              style: detail.copyWith(
                color: _hasSnapshot && !changed ? savedColor : muted,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '第 ${index + 1} / ${changes.length} 处 · ${d.label}',
              style: fieldLabel.copyWith(color: seal),
            ),
            IconButton(
              tooltip: '上一处',
              onPressed: index > 0 ? () => _edit(() => index--) : null,
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: '下一处',
              onPressed: index + 1 < changes.length
                  ? () => _edit(() => index++)
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
            TextButton(
              onPressed: pending == 0
                  ? null
                  : () => _edit(() {
                      final next = changes.indexWhere(
                        (e) => e.choice == null,
                        index + 1,
                      );
                      index = next < 0
                          ? changes.indexWhere((e) => e.choice == null)
                          : next;
                    }),
              child: Text(pending == 0 ? '已全部取舍' : '下一待定 · 余 $pending 处'),
            ),
          ],
        ),
        if (d.coarse)
          const Text('本段未能逐字对齐，合并为一处。请核对整段后取舍。', style: TextStyle(color: seal)),
        LayoutBuilder(
          builder: (context, box) {
            final left = _reading(book, d, Reading.left);
            final right = _reading(book, d, Reading.right);
            if (box.maxWidth < 620) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [left, const SizedBox(height: 10), right],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: left),
                const SizedBox(width: 14),
                Expanded(child: right),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        TextFormField(
          initialValue: d.note,
          maxLength: CollationDraft.maxNoteLength,
          decoration: const InputDecoration(
            labelText: '校记按语（选填）',
            hintText: '如：据乙本补脱字，甲本此处留白',
          ),
          onChanged: (text) {
            if (_locked) return;
            d.note = text;
            if (!changed || error != null || _notice != null) {
              setState(_markChanged);
            }
          },
        ),
        CheckboxListTile(
          value: append,
          onChanged: (v) => _edit(() => append = v!),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('在副本末尾排入校记', style: fieldLabel),
          subtitle: const Text(
            '副本可从“更多操作 → 书签与批注”查阅、复制校记。不附入正文时，移除或退出前请保存书稿或复制留存。',
            style: detail,
          ),
        ),
        const Text('副本作为新手编稿排印，默认不转繁。保留标题层级，其他体裁由工作台重新识别。', style: detail),
        const SizedBox(height: 12),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (pending != 0)
              TextButton(
                onPressed: () => _edit(() {
                  for (final item in changes) {
                    item.choice ??= Reading.left;
                  }
                }),
                child: const Text('其余待定取甲'),
              ),
            FilledButton(
              onPressed: pending == 0 ? _finish : null,
              child: const Text('排印校订副本'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _content() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (!_embedded)
        Row(
          children: [
            const Expanded(
              child: Text(
                '两种底本对勘',
                style: TextStyle(color: pine, fontSize: 19),
              ),
            ),
            if (activity == null) CloseButton(onPressed: close),
          ],
        ),
      if (error != null)
        Text(
          error!,
          style: const TextStyle(color: seal),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
      if (result == null && _notice != null) Text(_notice!, style: detail),
      Expanded(
        child: activity != null
            ? Center(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(activity!),
                      if (!_locked)
                        TextButton(
                          onPressed: () => setState(() {
                            _request++;
                            activity = null;
                          }),
                          child: const Text('取消对勘'),
                        ),
                    ],
                  ),
                ),
              )
            : result == null
            ? _choose()
            : _review(result!),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (_embedded) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Material(
            color: Colors.white,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: _content(),
            ),
          ),
        ),
      );
    }
    return PopScope(
      canPop: !changed && activity == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && activity == null) close();
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
            child: _content(),
          ),
        ),
      ),
    );
  }
}

class _LongPassage extends StatelessWidget {
  const _LongPassage(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final chunks = _chunks(text).toList();
    return AlertDialog(
      title: const Text('本处异文'),
      content: SizedBox(
        width: 620,
        height: 480,
        child: ListView.builder(
          itemCount: chunks.length,
          itemBuilder: (_, i) => Text(chunks[i]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
