part of 'layout_details.dart';

const _numberSample = Manuscript(
  title: '江南小記',
  text:
      '底本第12卷題作《溪上讀書》。\n此本乾隆25年刊於吳門。'
      '\n重校於2026年春告成。\n原圖橋長約3.14寸。\n異文詳見卷末校注[12]。',
);

class _TypeComparison extends StatefulWidget {
  const _TypeComparison(this.trial, this.fonts);
  final Reader trial;
  final BookFonts fonts;

  @override
  State<_TypeComparison> createState() => _TypeComparisonState();
}

class _TypeComparisonState extends State<_TypeComparison> {
  final _transform = TransformationController();
  final _viewport = GlobalKey();
  late Digits _selected;
  late bool _sample;
  bool _highlight = true;
  Map<Digits, BookPage>? _pages;
  Set<Source> _changes = const {};
  String? _error;
  String? _warnings;

  @override
  void initState() {
    super.initState();
    _selected = widget.trial.options.typesetting.digits;
    _sample = widget.trial.page?.firstDigit == null;
    unawaited(_load());
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _transform.value = Matrix4.identity();
    setState(() {
      _pages = null;
      _error = null;
      _warnings = null;
    });
    try {
      final pages = await widget.trial.numberProofs(
        sample: _sample ? _numberSample : null,
      );
      if (!mounted) return;
      final variants = <Source, Set<(Digits, String)>>{};
      final warnings = <String>{};
      for (final page in pages.values) {
        final setup = widget.fonts.preparePreview(page);
        await setup.loading;
        if (!mounted) return;
        warnings.addAll(setup.warnings);
        for (final g in page.glyphs) {
          if (!g.hidden) {
            (variants[g.source] ??= {}).add((g.figure, g.printed));
          }
        }
      }
      setState(() {
        _pages = pages;
        _changes = {
          for (final e in variants.entries)
            if (e.value.length > 1) e.key,
        };
        if (warnings.isNotEmpty) _warnings = warnings.join('\n');
      });
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '无法试排：$e');
    }
  }

  void _zoom(double scale) {
    final size = _viewport.currentContext?.size;
    if (size != null) zoomAt(_transform, size, scale);
  }

  Widget _tools(bool compact) {
    final loading = _pages == null && _error == null;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        PopupMenuButton<bool>(
          tooltip: '试排内容',
          enabled: !loading,
          initialValue: _sample,
          onSelected: (value) {
            if (value == _sample) return;
            _sample = value;
            unawaited(_load());
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: false, child: Text('当前稿')),
            PopupMenuItem(value: true, child: Text('今人校记 · 节选')),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_sample ? '今人校记 · 节选' : '当前稿', style: fieldLabel),
                const Icon(Icons.expand_more, size: 18),
              ],
            ),
          ),
        ),
        TextButton.icon(
          onPressed: () => setState(() => _highlight = !_highlight),
          style: compactButton(touch: true),
          icon: Icon(
            _highlight ? Icons.check_box : Icons.check_box_outline_blank,
            size: 18,
          ),
          label: const Text('标出差异'),
        ),
        if (_warnings case final value?)
          IconButton(
            tooltip: '字库提示',
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                scrollable: true,
                title: const Text('样页字库提示'),
                content: Text(value),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            ),
            icon: const Icon(Icons.warning_amber, color: seal),
          ),
        if (!compact)
          ValueListenableBuilder(
            valueListenable: _transform,
            builder: (_, matrix, _) {
              final scale = matrix.getMaxScaleOnAxis();
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: '缩小对比页',
                    onPressed: scale <= 1 ? null : () => _zoom(scale - .25),
                    icon: const Icon(Icons.zoom_out),
                  ),
                  TextButton(
                    onPressed: () => _zoom(1),
                    child: Text('${(scale * 100).round()}%'),
                  ),
                  IconButton(
                    tooltip: '放大对比页',
                    onPressed: scale >= 4 ? null : () => _zoom(scale + .25),
                    icon: const Icon(Icons.zoom_in),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _page(Digits mode, bool compact) {
    final page = _pages![mode]!;
    final chosen = mode == _selected;
    return Expanded(
      child: Column(
        children: [
          if (!compact)
            Semantics(
              selected: chosen,
              child: TextButton.icon(
                style: compactButton(touch: true, color: chosen ? pine : muted),
                onPressed: () => setState(() => _selected = mode),
                icon: Icon(
                  chosen ? Icons.radio_button_checked : Icons.radio_button_off,
                  size: 19,
                ),
                label: Text(mode.label, style: const TextStyle(fontSize: 17)),
              ),
            ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.all(compact ? 8 : 16),
              child: PreviewPaper(
                page: page,
                child: InteractiveViewer(
                  key: compact || mode == Digits.original ? _viewport : null,
                  transformationController: _transform,
                  maxScale: 4,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: SheetPainter(
                        page,
                        widget.trial.options.withDigits(mode),
                        widget.fonts,
                        differences: _highlight ? _changes : const {},
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (!_sample) Text('正文第 ${page.index + 1} 页', style: detail),
        ],
      ),
    );
  }

  Widget _proofs(bool compact) {
    if (_error case final error?) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            children: [
              Text(error, style: detail.copyWith(color: seal)),
              TextButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    if (_pages == null) return const Center(child: CircularProgressIndicator());
    return Row(
      children: [
        if (compact)
          _page(_selected, true)
        else
          for (final mode in Digits.values) _page(mode, false),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Dialog.fullscreen(
    backgroundColor: surface,
    child: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 820 || box.maxHeight < 450;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: '返回详细排版',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  const Expanded(
                    child: Text(
                      '试排对比',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
              const Divider(height: 1),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24),
                child: _tools(compact),
              ),
              if (compact)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                  child: ChoiceRow<Digits>(
                    label: '排法',
                    choices: {
                      for (final mode in Digits.values) mode: mode.label,
                    },
                    selected: _selected,
                    onChanged: (mode) => setState(() => _selected = mode),
                    touch: true,
                  ),
                ),
              Expanded(
                child: ColoredBox(color: desk, child: _proofs(compact)),
              ),
              if (box.maxHeight > 480 && _pages != null)
                ColoredBox(
                  color: desk,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      _changes.isEmpty
                          ? '本页未见差异，可切换试排内容或调整按用途排印。'
                          : '差异仅在试排中显示，不改动原文。',
                      style: detail,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: FilledButton(
                        onPressed: _pages == null
                            ? null
                            : () => Navigator.pop(context, _selected),
                        child: Text('使用${_selected.label}'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}
