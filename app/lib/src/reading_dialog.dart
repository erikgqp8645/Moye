import 'package:material_ui/material_ui.dart';

import 'book.dart';
import 'panels.dart' show detail, pine, seal;
import 'reader.dart';

Future<void> showAddRibbon(BuildContext context, Reader reader) async {
  if (reader.busy || !reader.canAddRibbon) return;
  final leaf = reader.visiblePage!;
  final result = await showDialog<_RibbonEdit>(
    context: context,
    builder: (_) => _Editor(reader, null),
  );
  if (result == null || !context.mounted || reader.busy) return;
  await reader.addRibbon(leaf, result.source!, result.kind, result.note);
  if (context.mounted && reader.failed) await _failure(context, reader);
}

Future<void> _failure(BuildContext context, Reader reader) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    content: Text(reader.message!),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('好'),
      ),
    ],
  ),
);

class RibbonPanel extends StatelessWidget {
  const RibbonPanel({super.key, required this.reader, this.onJump});
  final Reader reader;
  final VoidCallback? onJump;

  Future<void> _run(
    BuildContext context,
    Future<void> Function() action, {
    bool jump = false,
  }) async {
    if (reader.busy) return;
    final entry = reader.selected;
    await action();
    if (!context.mounted || reader.selected != entry) return;
    if (reader.failed) {
      await _failure(context, reader);
    } else if (jump) {
      onJump?.call();
    }
  }

  Future<void> _edit(BuildContext context, Ribbon mark) async {
    final result = await showDialog<_RibbonEdit>(
      context: context,
      builder: (_) => _Editor(reader, mark),
    );
    if (result == null || !context.mounted) return;
    await _run(
      context,
      () => reader.editRibbon(mark, result.kind, result.note),
    );
  }

  Future<void> _confirm(
    BuildContext context,
    String title,
    String message,
    Future<void> Function() action,
  ) async {
    final entry = reader.selected;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (yes == true && context.mounted && reader.selected == entry) {
      await _run(context, action);
    }
  }

  Widget _header(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 8,
    children: [
      Text(
        reader.localReading
            ? '自动记住上次阅读的正文。进度、原文片段和夹签只存本机，不写入书稿或成书。'
            : '当前仅在队列中保留。保存书稿时会在本机为副本留存一份记录，不随书稿分享。',
        style: detail,
      ),
      if (reader.readingWarning case final warning?)
        Text(warning, style: const TextStyle(color: seal)),
      if (!reader.damagedReading)
        if (reader.canAddRibbon)
          FilledButton(
            onPressed: () => showAddRibbon(context, reader),
            child: const Text('添加夹签'),
          )
        else
          const Text('请在正文文字页添加夹签。'),
      if (reader.ribbons.isEmpty && !reader.damagedReading)
        const Text('本稿还没有夹签。', style: detail),
    ],
  );

  Widget _item(BuildContext context, Ribbon mark) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Divider(),
      Text(
        '${mark.kind.label} · ${mark.excerpt}',
        style: const TextStyle(color: pine),
      ),
      if (mark.note.isNotEmpty) Text(mark.note),
      if (mark.detached) const Text('位置待核对', style: TextStyle(color: seal)),
      Wrap(
        children: [
          TextButton(
            onPressed: mark.detached
                ? null
                : () =>
                      _run(context, () => reader.jumpRibbon(mark), jump: true),
            child: const Text('跳转'),
          ),
          TextButton(
            onPressed: () => _edit(context, mark),
            child: const Text('编辑'),
          ),
          TextButton(
            onPressed: () => _confirm(
              context,
              '删除夹签',
              '${mark.kind.label} · ${mark.excerpt}',
              () => reader.deleteRibbon(mark),
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reader,
    builder: (context, _) {
      if (!reader.canUseRibbons) {
        return const Center(child: Text('请先打开可重排文稿。'));
      }
      final marks = reader.ribbons;
      return AbsorbPointer(
        absorbing: reader.busy,
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: marks.length + 2,
          itemBuilder: (_, i) {
            if (i == 0) return _header(context);
            if (i <= marks.length) return _item(context, marks[i - 1]);
            return Wrap(
              alignment: WrapAlignment.end,
              children: [
                if (reader.hasReadingPosition)
                  TextButton(
                    onPressed: () => _confirm(
                      context,
                      '清除进度',
                      '保留夹签。下次翻到正文其他页时重新记录。',
                      reader.clearReading,
                    ),
                    child: const Text('清除进度'),
                  ),
                if (reader.damagedReading || marks.isNotEmpty)
                  TextButton(
                    onPressed: () => _confirm(
                      context,
                      '清空本稿记录',
                      '删除本稿的阅读进度、全部夹签和备注，无法撤销。',
                      () => reader.clearReading(includeRibbons: true),
                    ),
                    child: const Text('清空本稿记录'),
                  ),
              ],
            );
          },
        ),
      );
    },
  );
}

typedef _RibbonEdit = ({Source? source, RibbonKind kind, String note});

class _Editor extends StatefulWidget {
  const _Editor(this.reader, this.mark);
  final Reader reader;
  final Ribbon? mark;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _targets = widget.reader.ribbonTargets;
  late Source? _source = widget.reader.ribbonTarget;
  late var _kind = widget.mark?.kind ?? RibbonKind.proof;
  late final _note = TextEditingController(text: widget.mark?.note);

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    scrollable: true,
    title: Text(widget.mark == null ? '添加夹签' : '编辑夹签'),
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          if (widget.mark case final mark?)
            Text(mark.excerpt)
          else
            PopupMenuButton<Source>(
              tooltip: '选择本页段落',
              initialValue: _source,
              onSelected: (value) => setState(() => _source = value),
              itemBuilder: (_) => [
                for (final choice in _targets.entries)
                  PopupMenuItem(value: choice.key, child: Text(choice.value)),
              ],
              child: Row(
                children: [
                  Expanded(child: Text('本页段落 · ${_targets[_source]}')),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
          Wrap(
            spacing: 6,
            children: [
              for (final kind in RibbonKind.values)
                ChoiceChip(
                  selected: _kind == kind,
                  label: Text(kind.label),
                  onSelected: (_) => setState(() => _kind = kind),
                ),
            ],
          ),
          TextField(
            controller: _note,
            maxLength: 120,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(labelText: '名称或备注（选填）'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (
          source: _source,
          kind: _kind,
          note: _note.text,
        )),
        child: const Text('保存'),
      ),
    ],
  );
}
