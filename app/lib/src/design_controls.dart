part of 'layout_details.dart';

enum _Motif { rail, mouth, count, fish, ear, board }

class _MotifPainter extends CustomPainter {
  const _MotifPainter(this.kind, this.index);
  final _Motif kind;
  final int index;

  @override
  void paint(Canvas c, Size size) {
    final pen = Paint()
      ..color = ink
      ..strokeWidth = 1.2;
    c.scale(size.width / 84, size.height / 64);
    void box(Rect r, {bool fill = false}) {
      c.drawRect(
        r,
        pen..style = fill ? PaintingStyle.fill : PaintingStyle.stroke,
      );
    }

    void line(double x, double top, double end) =>
        c.drawLine(Offset(x, top), Offset(x, end), pen);
    void fish(double x, double y, double sign, int style) {
      final p = Path()
        ..moveTo(x - 10, y)
        ..lineTo(x + 10, y)
        ..relativeLineTo(0, 4 * sign)
        ..lineTo(x, y + 11 * sign)
        ..lineTo(x - 10, y + 4 * sign)
        ..close();
      c.drawPath(
        p,
        pen..style = style == 1 ? PaintingStyle.stroke : PaintingStyle.fill,
      );
      if (style == 1) {
        c.drawPath(
          Path()
            ..moveTo(x - 10, y + 1 * sign)
            ..lineTo(x, y + 8 * sign)
            ..lineTo(x + 10, y + sign),
          pen,
        );
      } else if (style == 2) {
        for (final delta in [-4.0, 0.0, 4.0]) {
          c.drawCircle(
            Offset(x + delta, y + 3 * sign),
            1.5,
            Paint()..color = Colors.white,
          );
        }
      }
    }

    switch (kind) {
      case _Motif.rail:
        box(const Rect.fromLTWH(3, 4, 78, 56));
        final x = index == 0 ? 13.0 : 3.0;
        if (index != 2) {
          c.save();
          c.clipRect(const Rect.fromLTWH(3, 4, 78, 56));
          line(x + 10, 4, 60);
          fish(x, 10, 1, 0);
          fish(x, 54, -1, 0);
          c.restore();
        }
        for (var x = 68.0; x > 23; x -= 13) {
          line(x, 4, 60);
        }
      case _Motif.mouth || _Motif.count || _Motif.fish:
        box(const Rect.fromLTWH(32, 3, 20, 58));
        if (kind == _Motif.mouth && index > 0) {
          final w = index == 1 ? 3.0 : 18.0;
          box(Rect.fromLTWH(42 - w / 2, 3, w, 11), fill: true);
          box(Rect.fromLTWH(42 - w / 2, 50, w, 11), fill: true);
        }
        if (kind != _Motif.count || index > 0) {
          fish(42, 14, 1, kind == _Motif.fish ? index : 0);
        }
        if (kind != _Motif.count || index == 2) {
          fish(42, 50, -1, kind == _Motif.fish ? index : 0);
        }
      case _Motif.ear:
        line(55, 2, 62);
        line(60, 2, 62);
        const ear = Rect.fromLTWH(33, 10, 22, 43);
        box(ear, fill: index == 2);
        if (index == 1) box(ear.deflate(2.5));
        for (final y in [19.0, 34.0]) {
          c.drawRect(
            Rect.fromLTWH(40, y, 8, 10),
            Paint()..color = index == 2 ? Colors.white : ink,
          );
        }
      case _Motif.board:
        const page = Rect.fromLTWH(19, 2, 46, 60);
        if (index > 0) box(page);
        if (index == 2) box(page.deflate(3));
        line(42, 12, 46);
        line(31, 30, 50);
        line(53, 14, 29);
    }
  }

  @override
  bool shouldRepaint(_MotifPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.index != index;
}

extension _DesignControls on _LayoutDetailsState {
  LayoutOptions get _o => trial.options;
  PrintDesign get _d => _o.design;
  T _get<T extends Object>(DesignKey<T> key) => _d.get(key);
  LayoutOptions _with<T extends Object>(DesignKey<T> key, T value) =>
      _o.copyWith(design: _d.set(key, value));

  void _showVolume(LayoutOptions next, {bool plaque = false}) {
    trial.previewVolume(next, tail: _tail, plaque: plaque);
  }

  void _set<T extends Object>(DesignKey<T> key, T value) {
    final next = _with(key, value);
    if (_category == LayoutCategory.volume) {
      _showVolume(
        next,
        plaque: key == DesignKey.colophon || key == DesignKey.newLeaf,
      );
    } else {
      trial.configure(next);
    }
  }

  Widget _group(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: children,
  );

  Widget _caption(String value) =>
      Text(value, style: fieldLabel.copyWith(fontSize: 16));

  Widget _choices<T extends Object>(
    String label,
    Map<T, String> choices,
    T selected,
    ValueChanged<T> onChange, {
    _Motif? motif,
  }) {
    return _group([
      if (label.isNotEmpty) _caption(label),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          for (final (index, item) in choices.entries.indexed)
            Expanded(
              child: Semantics(
                selected: selected == item.key,
                child: OutlinedButton(
                  style: outlineButton(touch: true).copyWith(
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 3, vertical: 6),
                    ),
                    minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
                    backgroundColor: WidgetStatePropertyAll(
                      selected == item.key ? _highlight : surface,
                    ),
                    side: WidgetStatePropertyAll(
                      BorderSide(
                        color: selected == item.key ? pine : border,
                        width: selected == item.key ? 1.5 : 1,
                      ),
                    ),
                  ),
                  onPressed: _busy ? null : () => onChange(item.key),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      if (motif != null)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: CustomPaint(
                            size: const Size(72, 55),
                            painter: _MotifPainter(motif, index),
                          ),
                        ),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 5,
                          children: [
                            if (item.key case final RuleInk ink)
                              Icon(
                                Icons.circle,
                                size: 12,
                                color: switch (ink) {
                                  RuleInk.ink => const Color(0xff262626),
                                  RuleInk.pale => const Color(0xff99958d),
                                  RuleInk.red => const Color(0xffbb3c2c),
                                },
                              ),
                            Text(
                              item.value,
                              style: TextStyle(
                                fontWeight: selected == item.key
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ]);
  }

  static const _highlight = Color(0xffe6f0eb);

  Widget _option<T extends Object>(
    String label,
    DesignKey<T> key,
    Map<T, String> choices, {
    _Motif? motif,
  }) => _choices(
    label,
    choices,
    _get(key),
    (value) => _set(key, value),
    motif: motif,
  );

  Widget _weight(String name, DesignKey<int> key, {int step = 5}) {
    final value = _get(key);
    final (min, max) = key.range!;
    return _step(
      name,
      key == DesignKey.start
          ? '$value'
          : key == DesignKey.strength
          ? '$value%'
          : '${(value / 100).toStringAsFixed(2)} pt',
      value > min ? _with(key, math.max(min, value - step)) : null,
      value < max ? _with(key, math.min(max, value + step)) : null,
    );
  }

  Future<String?> _enter(
    String label,
    DesignKey<String> key, {
    bool optional = false,
  }) {
    final form = GlobalKey<FormState>();
    var value = _get(key);
    return showDialog<String>(
      context: context,
      builder: (context) {
        void confirm() {
          if (form.currentState!.validate()) {
            Navigator.pop(context, value.trim());
          }
        }

        return AlertDialog(
          scrollable: true,
          title: Text(label),
          content: Form(
            key: form,
            child: TextFormField(
              autofocus: true,
              initialValue: value,
              decoration: InputDecoration(
                hintText: optional ? '留空则不印' : '输入文字',
                helperText: '约可输入 ${key.bytes! ~/ 3} 个常用汉字',
              ),
              validator: (s) {
                final text = s?.trim() ?? '';
                if (!optional && text.isEmpty) return '请输入文字';
                if (utf8.encode(text).length > key.bytes! ||
                    text.contains(
                      RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029\ufffe\uffff]'),
                    )) {
                  return '请缩短文字并去掉控制字符';
                }
                return null;
              },
              onChanged: (s) => value = s,
              onFieldSubmitted: (_) => confirm,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: confirm, child: const Text('确认')),
          ],
        );
      },
    );
  }

  Widget _field(String label, DesignKey<String> key, {bool optional = true}) =>
      OutlinedButton(
        style: outlineButton(touch: true),
        onPressed: _busy
            ? null
            : () async {
                final next = await _enter(label, key, optional: optional);
                if (mounted && next != null) _set(key, next);
              },
        child: Row(
          children: [
            Expanded(
              child: Text(
                '$label · ${_get(key).isEmpty ? '无' : _get(key)}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.edit_outlined, size: 16),
          ],
        ),
      );

  Widget _borders(bool compact) {
    const inks = {RuleInk.ink: '墨', RuleInk.pale: '淡墨', RuleInk.red: '朱丝'};
    return _group([
      _switch(
        '无框无界',
        _o.frameless,
        (v) => trial.configure(_o.copyWith(frameless: v)),
      ),
      if (_o.frameless) const Text('不印框线、版口和鱼尾。关闭后恢复原先的框栏设置。', style: detail),
      _switch(
        '版框',
        _o.hasFrame,
        (v) => trial.configure(_o.withBorders(frame: v, rules: _o.hasRules)),
      ),
      if (_o.hasFrame) _frames(compact),
      _switch(
        '界栏',
        _o.hasRules,
        (v) => trial.configure(_o.withBorders(frame: _o.hasFrame, rules: v)),
      ),
      if (_o.hasRules) ...[
        _option('栏线颜色', DesignKey.ruleInk, inks),
        _weight('栏线粗细', DesignKey.ruleWidth),
        _weight('栏线浓度', DesignKey.strength),
      ],
      if (_o.hasFrame) ...[
        const Divider(),
        if (!_o.singleFrame) ...[
          _option('外框颜色', DesignKey.outerInk, inks),
          _weight('外框粗细', DesignKey.outerWidth, step: 10),
        ],
        _option('内框颜色', DesignKey.innerInk, inks),
        _weight('内框粗细', DesignKey.innerWidth, step: 10),
      ],
      const Divider(),
      _switch('书耳', _get(DesignKey.ear) != EarStyle.none, (enabled) async {
        if (!enabled) {
          _set(DesignKey.ear, EarStyle.none);
          return;
        }
        final text = _get(DesignKey.earText).isEmpty
            ? await _enter('书耳文字', DesignKey.earText)
            : _get(DesignKey.earText);
        if (mounted && text != null) {
          trial.configure(
            _o.copyWith(
              design: _d
                  .set(DesignKey.ear, EarStyle.single)
                  .set(DesignKey.earText, text),
            ),
          );
        }
      }),
      if (_get(DesignKey.ear) != EarStyle.none) ...[
        _option('', DesignKey.ear, const {
          EarStyle.single: '单边',
          EarStyle.double: '双边',
          EarStyle.dark: '墨地',
        }, motif: _Motif.ear),
        _field('书耳文字', DesignKey.earText, optional: false),
        if (_o.halfRail)
          _choices(
            '书耳位置',
            const {false: '外侧上方', true: '外侧下方'},
            [
              EarPosition.leftBottom,
              EarPosition.rightBottom,
            ].contains(_get(DesignKey.earPosition)),
            (v) => _set(
              DesignKey.earPosition,
              v ? EarPosition.leftBottom : EarPosition.leftTop,
            ),
          )
        else
          _option('书耳位置', DesignKey.earPosition, const {
            EarPosition.leftTop: '左上',
            EarPosition.leftBottom: '左下',
            EarPosition.rightTop: '右上',
            EarPosition.rightBottom: '右下',
          }),
      ],
    ]);
  }

  Widget _railControls(bool compact) {
    final noRail = _get(DesignKey.noRail);
    final count = _o.hideFishtails
        ? 0
        : _get(DesignKey.singleFish)
        ? 1
        : 2;
    return _group([
      _choices('', const {false: '样式', true: '题记'}, _inscription, _subTab),
      if (!_inscription) ...[
        _choices(
          '版心形式',
          const {0: '完整', 1: '半边', 2: '无版心'},
          _o.railMode,
          (v) => trial.configure(_o.withRail(v)),
          motif: _Motif.rail,
        ),
        if (noRail || !_o.hasRules || !_o.hasFrame)
          const Text('版框、界栏和版心同时开启时才显示版口和鱼尾。原选择仍会保留。', style: detail)
        else ...[
          _choices(
            '版口',
            const {0: '白口', 1: '细黑口', 2: '粗黑口'},
            !_o.blackMouth
                ? 0
                : _get(DesignKey.thinMouth)
                ? 1
                : 2,
            (v) => trial.configure(
              _with(DesignKey.thinMouth, v == 1).copyWith(blackMouth: v != 0),
            ),
            motif: _Motif.mouth,
          ),
          _choices(
            '鱼尾数量',
            const {0: '无鱼尾', 1: '单鱼尾', 2: '双鱼尾'},
            count,
            (v) => trial.configure(
              _with(
                DesignKey.singleFish,
                v == 1,
              ).copyWith(hideFishtails: v == 0),
            ),
            motif: _Motif.count,
          ),
          if (count > 0)
            _option('鱼尾样式', DesignKey.fish, const {
              FishStyle.black: '黑鱼尾',
              FishStyle.white: '白鱼尾',
              FishStyle.flower: '花鱼尾',
            }, motif: _Motif.fish),
          const Text('单鱼尾在上，双鱼尾上下相向。半边版心在相邻两面合成一叶。', style: detail),
        ],
      ] else if (noRail)
        const Text('当前无版心。请先在「样式」选择完整或半边。', style: detail)
      else ...[
        TextButton.icon(
          style: compactButton(touch: true),
          onPressed: _toggleRailZoom,
          icon: Icon(_zoomRail ? Icons.zoom_out : Icons.zoom_in),
          label: Text(_zoomRail ? '查看整页' : '放大版心'),
        ),
        _choices(
          '主书名',
          const {
            RailTitle.auto: '自动',
            RailTitle.custom: '自定',
            RailTitle.hidden: '隐藏',
          },
          _get(DesignKey.title),
          (value) async {
            if (value == RailTitle.custom &&
                _get(DesignKey.customTitle).isEmpty) {
              final text = await _enter('版心书名', DesignKey.customTitle);
              if (mounted && text != null) {
                trial.configure(
                  _o.copyWith(
                    design: _d
                        .set(DesignKey.customTitle, text)
                        .set(DesignKey.title, value),
                  ),
                );
              }
            } else {
              _set(DesignKey.title, value);
            }
          },
        ),
        if (_get(DesignKey.title) == RailTitle.custom)
          _field('版心书名', DesignKey.customTitle, optional: false),
        if (_get(DesignKey.title) == RailTitle.auto)
          Text('自动 · ${trial.page?.automaticSlip.title ?? ''}', style: detail),
        _option('副题', DesignKey.subtitle, const {
          RailSubtitle.auto: '自动',
          RailSubtitle.volume: '卷名',
          RailSubtitle.chapter: '篇名',
          RailSubtitle.hidden: '无',
        }),
        const Divider(),
        _option('叶码', DesignKey.folio, const {
          FolioStyle.chinese: '一二三',
          FolioStyle.capitals: '壹貳參',
          FolioStyle.arabic: '123',
          FolioStyle.hidden: '隐藏',
        }),
        if (_get(DesignKey.folio) != FolioStyle.hidden) ...[
          _weight('起始叶码', DesignKey.start, step: 1),
          _switch(
            '按卷重新编号',
            _get(DesignKey.restart),
            (v) => _set(DesignKey.restart, v),
          ),
        ],
        const Divider(),
        _field('版心落款', DesignKey.signature),
        if (_get(DesignKey.signature).isNotEmpty)
          _option('位置', DesignKey.above, const {true: '叶码上方', false: '叶码下方'}),
      ],
    ]);
  }

  Widget _hierarchy() {
    const roles = {
      DesignKey.volume: ('卷题', 30.0),
      DesignKey.chapter: ('篇题', 28.0),
      DesignKey.byline: ('署名', 17.0),
      DesignKey.gloss: ('双行夹注', 14.0),
      DesignKey.rail: ('版心', 21.5),
    };
    final absolute = _get(DesignKey.absolute);
    double size(DesignKey<int> key) {
      final value = _get(key);
      return value == 0
          ? roles[key]!.$2 * (key == DesignKey.rail ? 1 : _o.fontSize / 29.5)
          : absolute
          ? value / 10
          : value * _o.fontSize / 100;
    }

    Widget step(DesignKey<int> key) {
      final points = size(key);
      final percent = (points * 100 / _o.fontSize).round();
      final raw = absolute ? (points * 10).round() : percent;
      final (min, max) = absolute ? (60, 540) : (20, 200);
      final width = 451 / _o.columns;
      double actual = math.min(points, width);
      if (key == DesignKey.rail) actual = math.min(36.0, points);
      if (key == DesignKey.gloss) {
        actual = math.min(points, width * 14 / 30.2);
        if (_o.gridRows != 0) {
          actual = math.min(
            actual,
            (778 - _o.topMargin - _o.bottomMargin) / _o.gridRows / 2.07,
          );
        }
      }
      return _step(
        roles[key]!.$1,
        '$percent% · ${actual.toStringAsFixed(1)} pt',
        raw > min ? _with(key, (raw - 5).clamp(min, max)) : null,
        raw < max ? _with(key, (raw + 5).clamp(min, max)) : null,
      );
    }

    return _group([
      const Divider(),
      _switch('跟随正文', !absolute, (follow) {
        var next = _d.set(DesignKey.absolute, !follow);
        for (final key in roles.keys) {
          next = next.set(
            key,
            follow
                ? (size(key) * 100 / _o.fontSize).round().clamp(20, 200)
                : (size(key) * 10).round().clamp(60, 540),
          );
        }
        trial.configure(_o.copyWith(design: next));
      }),
      Text(
        absolute ? '按 0.5 pt 调整各级字号。' : '按正文的 5% 调整。原有版式沿用原字号比例。',
        style: detail,
      ),
      for (final role in roles.keys) step(role),
      const Text('显示相对字号和适栏字号。长题、定格夹注和版心题记还会按可用空间缩小。', style: detail),
      _caption('夹注字体'),
      OutlinedButton.icon(
        style: outlineButton(touch: true),
        onPressed: _busy
            ? null
            : () async {
                final choice = await showDialog<int>(
                  context: context,
                  builder: (context) => SimpleDialog(
                    title: const Text('夹注字体'),
                    children: [
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(context, -1),
                        child: const Text('跟随正文'),
                      ),
                      for (final face in BodyFace.values)
                        SimpleDialogOption(
                          onPressed: widget.fonts.available(face)
                              ? () => Navigator.pop(context, face.index)
                              : null,
                          child: Text(face.label),
                        ),
                    ],
                  ),
                );
                if (mounted && choice != null) {
                  trial.configure(
                    _o.copyWith(
                      design: _d.withGlossFace(
                        choice < 0 ? null : BodyFace.values[choice],
                      ),
                    ),
                  );
                }
              },
        icon: const Icon(Icons.text_fields),
        label: Text(_d.glossFace?.label ?? '与正文字体相同'),
      ),
    ]);
  }

  Widget _volumeControls(bool compact) => _group([
    _choices('', const {false: '卷首', true: '卷尾'}, _tail, _subTab),
    if (!_tail) ...[
      _option('卷首样式', DesignKey.opener, const {
        Opener.none: '不加页',
        Opener.inner: '内封',
        Opener.title: '书名页',
      }),
      const Text('按原稿的一级卷题分卷。没有卷题时作为一卷。内封有双边，书名页只排书名、卷次和署名。', style: detail),
    ] else ...[
      _switch(
        '自动卷尾题',
        _get(DesignKey.ending) != Ending.none,
        (v) => _set(DesignKey.ending, v ? Ending.bookVolume : Ending.none),
      ),
      if (_get(DesignKey.ending) != Ending.none) ...[
        _option('题文格式', DesignKey.ending, const {
          Ending.bookVolume: '书名＋卷次＋終',
          Ending.volume: '卷次＋終',
          Ending.book: '书名＋終',
        }),
        _option('与正文间隔', DesignKey.gap, const {0: '接排', 1: '空一行', 2: '空两行'}),
      ],
      const Divider(),
      _field('卷尾落款', DesignKey.credit),
      _field('印文', DesignKey.seal),
      if (_get(DesignKey.seal).isNotEmpty)
        _option('钤印', DesignKey.intaglio, const {false: '朱文', true: '白文'}),
      const Divider(),
      _option('卷末牌记', DesignKey.colophon, const {
        Colophon.none: '无牌记',
        Colophon.single: '单边牌记',
        Colophon.double: '双边牌记',
      }, motif: _Motif.board),
      if (_get(DesignKey.colophon) != Colophon.none)
        _switch(
          '另起一叶',
          _get(DesignKey.newLeaf),
          (v) => _set(DesignKey.newLeaf, v),
        ),
      const Text('卷尾余栏不足时自动移到下一面。牌记独占一面，另起一叶时按折面补空背。', style: detail),
    ],
  ]);
}
