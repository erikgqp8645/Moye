part of 'layout_details.dart';

class _TypeTabs extends StatelessWidget {
  const _TypeTabs({
    required this.numbers,
    required this.onSelect,
    this.compare,
  });
  final bool numbers;
  final ValueChanged<bool> onSelect;
  final VoidCallback? compare;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final number in [false, true])
            Semantics(
              selected: numbers == number,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      width: 2,
                      color: numbers == number ? pine : border,
                    ),
                  ),
                ),
                child: TextButton(
                  style: compactButton(
                    touch: true,
                    color: numbers == number ? pine : muted,
                  ),
                  onPressed: () => onSelect(number),
                  child: Text(number ? '数字排印' : '标点符号'),
                ),
              ),
            ),
        ],
      ),
      TextButton.icon(
        style: compactButton(touch: true),
        onPressed: compare,
        icon: const Icon(Icons.compare_outlined, size: 17),
        label: const Text('试排对比'),
      ),
    ],
  );
}

extension _TypeSettings on _LayoutDetailsState {
  List<Widget> _typeSettings(bool compact) {
    final o = trial.options;
    final t = o.typesetting;
    void update(Typesetting next) =>
        trial.configure(o.copyWith(typesetting: next));
    Widget choices<T extends Object>(
      String label,
      Map<T, String> items,
      T selected,
      ValueChanged<T> change, {
      bool enabled = true,
      Map<T, String>? short,
    }) => ChoiceRow<T>(
      label: label,
      choices: items,
      shortChoices: short,
      selected: selected,
      onChanged: _busy || !enabled ? null : change,
      touch: compact,
      minHeight: compact ? 44 : 36,
    );
    if (!_numbers) {
      final plain = o.punctuation == Punctuation.plain;
      return [
        choices(
          '标点',
          Punctuation.labels,
          o.punctuation,
          (v) => trial.configure(o.copyWith(punctuation: v)),
          short: Punctuation.shortLabels,
        ),
        if (o.punctuation == Punctuation.vermilion ||
            o.punctuation == Punctuation.ink)
          choices(
            '句读位置',
            const {
              StopPosition.auto: '随版式',
              StopPosition.lower: '字右下',
              StopPosition.side: '字右侧',
            },
            t.position,
            (v) => update(t.copyWith(position: v)),
            enabled: !t.fullStops,
          ),
        if (!plain) ...[
          _switch(
            '标点独占一格',
            t.fullStops,
            (v) => update(t.copyWith(fullStops: v)),
          ),
          const Divider(height: 1),
          choices(
            '引号',
            const {
              QuoteStyle.auto: '随版式',
              QuoteStyle.original: '原样',
              QuoteStyle.corner: '直角引号',
              QuoteStyle.hidden: '隐藏',
            },
            t.quotes,
            (v) => update(t.copyWith(quotes: v)),
          ),
          choices(
            '书名号',
            const {
              BookMarks.auto: '随版式',
              BookMarks.original: '原样',
              BookMarks.wave: '波浪线',
              BookMarks.hidden: '隐藏',
            },
            t.bookMarks,
            (v) => update(t.copyWith(bookMarks: v)),
          ),
          if (t.bookMarks == BookMarks.wave ||
              t.bookMarks == BookMarks.auto &&
                  o.punctuation != Punctuation.original)
            choices(
              '书名线颜色',
              const {false: '墨色', true: '朱色'},
              t.redWave,
              (v) => update(t.copyWith(redWave: v)),
            ),
        ] else
          const Text('白文隐去标点，保留注号和字内分隔符。切回其他样式可继续调整。', style: detail),
        _switch(
          '篇题波浪线',
          o.titleWave,
          (v) => trial.configure(o.copyWith(titleWave: v)),
        ),
        const Text('要标专名、写眉批或调行款，请回到预览，点「校对与批注」后选字。', style: detail),
      ];
    }
    LayoutOptions limit(int n) => o.copyWith(typesetting: t.copyWith(limit: n));
    return [
      const Text('阿拉伯数字', style: fieldLabel),
      choices(
        '排法',
        {for (final mode in Digits.values) mode: mode.label},
        t.digits,
        (v) => trial.configure(o.withDigits(v)),
      ),
      if (t.digits == Digits.horizontal ||
          t.rules.containsValue(Digits.horizontal)) ...[
        _step(
          '合排上限',
          '${t.limit} 位',
          t.limit > 2 ? limit(t.limit - 1) : null,
          t.limit < 4 ? limit(t.limit + 1) : null,
        ),
        const Text('短数字横排共一格，超过上限则逐位排印。', style: detail),
      ],
      const Divider(height: 1),
      const Text('按用途排印', style: fieldLabel),
      for (final use in NumberUse.values)
        _DigitRule(use: use, options: t, onChange: _busy ? null : update),
      _switch(
        '保护小数（3.14）',
        t.protectDecimals,
        (v) => update(t.copyWith(protectDecimals: v)),
      ),
      _switch(
        '保护编号（001）',
        t.protectCodes,
        (v) => update(t.copyWith(protectCodes: v)),
      ),
      const Text('已配对或带链接的注号始终保留。注号选项只调整未配对的括号数字，如 [12]。', style: detail),
    ];
  }
}

class _DigitRule extends StatelessWidget {
  const _DigitRule({
    required this.use,
    required this.options,
    required this.onChange,
  });
  final NumberUse use;
  final Typesetting options;
  final ValueChanged<Typesetting>? onChange;

  @override
  Widget build(BuildContext context) {
    final note = use == NumberUse.note;
    final selected = options.rules[use]?.name ?? (note ? 'original' : 'auto');
    final labels = {
      if (!note)
        'auto': use == NumberUse.year && options.digits == Digits.horizontal
            ? '自动 · 公元逐位'
            : '跟随排法',
      for (final mode in Digits.values)
        mode.name: note && mode == Digits.original ? '保留原样' : mode.label,
    };
    return Row(
      children: [
        SizedBox(width: 88, child: Text(use.label, style: fieldLabel)),
        Expanded(
          child: PopupMenuButton<String>(
            tooltip: '${use.label}排印',
            enabled: onChange != null,
            initialValue: selected,
            onSelected: (value) => onChange!(
              options.withRule(
                use,
                value == 'auto' ? null : Digits.values.byName(value),
              ),
            ),
            itemBuilder: (_) => [
              for (final item in labels.entries)
                CheckedPopupMenuItem(
                  value: item.key,
                  checked: selected == item.key,
                  child: Text(item.value),
                ),
            ],
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xffeff2ef),
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                children: [
                  Expanded(child: Text(labels[selected]!, style: fieldLabel)),
                  const Icon(Icons.unfold_more, size: 18, color: pine),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
