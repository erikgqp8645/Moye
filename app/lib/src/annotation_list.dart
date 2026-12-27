import 'package:material_ui/material_ui.dart';

import 'book.dart';
import 'engine.dart' show AnnotationBatch, AnnotationEntry;
import 'panels.dart' show detail, fieldLabel, ink, pine, seal;
import 'reader.dart';

class AnnotationList extends StatelessWidget {
  const AnnotationList({
    super.key,
    required this.reader,
    required this.onLocated,
  });

  final Reader reader;
  final VoidCallback onLocated;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reader,
    builder: (_, _) {
      final opened = reader.selected?.book;
      if (opened == null || opened.edition != null) {
        return const Center(child: Text('请先打开可重排的文稿。'));
      }
      // Edits keep the native session ID but replace the OpenBook and its anchors.
      return _Entries(reader, opened, onLocated, key: ObjectKey(opened));
    },
  );
}

class _Entries extends StatefulWidget {
  const _Entries(this.reader, this.opened, this.onLocated, {super.key});
  final Reader reader;
  final OpenBook opened;
  final VoidCallback onLocated;

  @override
  State<_Entries> createState() => _EntriesState();
}

class _EntriesState extends State<_Entries>
    with AutomaticKeepAliveClientMixin<_Entries> {
  static const _limit = 40;
  int _offset = 0;
  AnnotationBatch? _batch;
  String? _error;
  bool _locating = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load(0);
  }

  Future<void> _load(int offset) async {
    setState(() {
      _offset = offset;
      _batch = null;
      _error = null;
    });
    try {
      final batch = await widget.reader.annotationList(
        widget.opened,
        offset,
        _limit,
      );
      if (mounted) setState(() => _batch = batch);
    } on MoyeError catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _locate(BookAnnotation item) async {
    final reader = widget.reader;
    if (reader.busy || _locating) return;
    setState(() {
      _locating = true;
      _error = null;
    });
    await reader.locateAnnotation(widget.opened, item.range);
    if (!mounted) return;
    final located = !reader.failed && reader.book == widget.opened;
    setState(() {
      _locating = false;
      if (!located) _error = reader.message ?? '文稿已变更，请重新查看批注。';
    });
    if (located && ModalRoute.isCurrentOf(context) != false) widget.onLocated();
  }

  Widget _row(AnnotationEntry entry) {
    final item = entry.annotation;
    final block = item.range.start.block;
    final hidden = widget.opened.reading?.hiddenBlocks.contains(block) == true;
    final red = item.ink == AnnotationInk.vermilion;
    final color = red ? seal : ink;
    return InkWell(
      onTap: hidden || widget.reader.busy || _locating
          ? null
          : () => _locate(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${red ? '朱' : '墨'} · ${item.kind.label}',
                        style: fieldLabel.copyWith(color: color),
                      ),
                      Text('原稿第 ${block + 1} 段', style: detail),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: entry.before),
                        TextSpan(
                          text: '〔${entry.selected}〕',
                          style: TextStyle(
                            color: color,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        TextSpan(text: entry.after),
                      ],
                    ),
                    style: const TextStyle(color: ink, fontSize: 16),
                  ),
                  if (item.text.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(item.text, style: TextStyle(color: color)),
                    ),
                  if (hidden) const Text('原文已隐藏，请切回「经注疏合读」后定位。', style: detail),
                ],
              ),
            ),
            if (!hidden)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: Tooltip(
                  message: '定位原文',
                  child: Icon(Icons.my_location, size: 20, color: pine),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _body(AnnotationBatch? batch) {
    if (batch == null) {
      return Center(
        child: _error == null
            ? const CircularProgressIndicator(semanticsLabel: '读取全书评点')
            : TextButton(
                onPressed: () => _load(_offset),
                child: const Text('重试'),
              ),
      );
    }
    if (batch.total == 0) {
      return const Center(
        child: Text(
          '本稿还没有评点。\n在「校对与批注」中选字，点「评点」即可添加。',
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView.separated(
      primary: false,
      itemCount: batch.items.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (_, i) {
        if (i > 0) return _row(batch.items[i - 1]);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            '${widget.reader.page?.annotationsVisible == false ? '评点已隐藏，仍可定位原文。\n' : ''}'
            '点条目定位原字。在「校对与批注」中点高亮字，选「评点」可修改或移除。',
            style: detail,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final batch = _batch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (batch != null) Text('全书评点 · ${batch.total} 条', style: fieldLabel),
        if (_locating) const LinearProgressIndicator(semanticsLabel: '定位评点'),
        Expanded(child: _body(batch)),
        if (_error case final message?)
          Flexible(
            child: SingleChildScrollView(
              child: Text(message, style: const TextStyle(color: seal)),
            ),
          ),
        if (batch != null && batch.total > _limit)
          Row(
            children: [
              IconButton(
                tooltip: '上一组评点',
                onPressed: _locating || _offset == 0
                    ? null
                    : () => _load(_offset - _limit),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  '${_offset + 1}–${_offset + batch.items.length} / ${batch.total}',
                  textAlign: TextAlign.center,
                  style: fieldLabel,
                ),
              ),
              IconButton(
                tooltip: '下一组评点',
                onPressed: _locating || _offset + _limit >= batch.total
                    ? null
                    : () => _load(_offset + _limit),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }
}
