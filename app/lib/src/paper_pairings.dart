part of 'layout_details.dart';

enum PaperPairing {
  manuscript(
    '素笺写本',
    BodyFace.ming,
    BodyPaper.xuan,
    LayoutOptions(columns: 9, fontSize: 32, topMargin: 90, bottomMargin: 70),
  ),
  song(
    '宋韵白文',
    BodyFace.serif,
    BodyPaper.bailuo,
    LayoutOptions(
      columns: 12,
      fontSize: 27,
      topMargin: 75,
      bottomMargin: 60,
      punctuation: Punctuation.plain,
    ),
  ),
  verse(
    '诗笺小品',
    BodyFace.wenkai,
    BodyPaper.zhusu,
    LayoutOptions(
      columns: 8,
      fontSize: 36,
      topMargin: 100,
      bottomMargin: 100,
      punctuation: Punctuation.plain,
    ),
  ),
  bamboo(
    '仿古抄本',
    BodyFace.kai,
    BodyPaper.bamboo,
    LayoutOptions(columns: 10, fontSize: 30, topMargin: 80, bottomMargin: 65),
  ),
  single(
    '单边无界',
    BodyFace.zhuque,
    BodyPaper.bailuo,
    LayoutOptions(
      columns: 10,
      fontSize: 29,
      topMargin: 75,
      bottomMargin: 65,
      punctuation: Punctuation.original,
    ),
  ),
  red(
    '朱丝淡栏',
    BodyFace.ming,
    BodyPaper.bailuo,
    LayoutOptions(
      columns: 9,
      fontSize: 32,
      topMargin: 90,
      bottomMargin: 70,
      punctuation: Punctuation.plain,
    ),
  );

  const PaperPairing(this.label, this.face, this.paper, this._layout);

  final String label;
  final BodyFace face;
  final BodyPaper paper;
  final LayoutOptions _layout;

  String get borderLabel => switch (this) {
    single => '细墨单边',
    red => '淡朱竖线',
    _ => '无框无界',
  };

  BodyTemplate templateFor(LayoutOptions current) {
    final layout = _layout.copyWith(
      smart: current.smart,
      titleWave: current.titleWave,
      typesetting: current.typesetting,
      design: current.design.withoutBorders(),
    );
    final styled = switch (this) {
      single =>
        layout
            .copyWith(singleFrame: true, sideDouble: false)
            .withBorders(frame: true, rules: false),
      red => layout.withBorders(
        frame: false,
        rules: true,
        ruleInk: RuleInk.red,
        ruleStrength: 50,
        ruleWidth: 30,
      ),
      _ => layout.withBorders(frame: false, rules: false),
    };
    return BodyTemplate(styled, face, paper);
  }
}

class _PaperPairings extends StatelessWidget {
  const _PaperPairings({
    required this.selected,
    required this.fonts,
    required this.onPaper,
    required this.onApply,
  });

  final BodyTemplate selected;
  final BookFonts fonts;
  final ValueChanged<BodyPaper>? onPaper;
  final ValueChanged<BodyTemplate>? onApply;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text('搭配小样', style: fieldLabel.copyWith(fontSize: 17)),
    subtitle: const Text('可单换纸样，也可试排整套正文版式。', style: detail),
    children: [for (final pairing in PaperPairing.values) _sample(pairing)],
  );

  Widget _sample(PaperPairing pairing) {
    final template = pairing.templateFor(selected.layout);
    final layout = template.layout;
    final active = template.matches(selected);
    final available = fonts.available(pairing.face);
    final name = pairing.label;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 12,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: Image.asset(
                  'assets/templates/$name.png',
                  width: 108,
                  height: 66,
                  excludeFromSemantics: true,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(name, style: fieldLabel.copyWith(fontSize: 15)),
                        Text(pairing.borderLabel, style: detail),
                      ],
                    ),
                    Text(
                      '${pairing.face.label} · ${pairing.paper.label}',
                      style: detail,
                    ),
                    Text(
                      '${layout.columns} 栏 · ${layout.fontSize.toInt()} pt · ${layout.punctuation.shortLabel}',
                      style: detail,
                    ),
                    if (!available)
                      const Text('缺字库，仅可换纸', style: TextStyle(color: seal)),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                style: compactButton(touch: true),
                onPressed: onPaper == null
                    ? null
                    : () => onPaper!(pairing.paper),
                child: Text('仅换纸', semanticsLabel: '$name · 仅换纸'),
              ),
              Semantics(
                selected: active,
                child: OutlinedButton.icon(
                  style: outlineButton(touch: true),
                  onPressed: !available || onApply == null
                      ? null
                      : () => onApply!(template),
                  icon: active ? const Icon(Icons.check, size: 16) : null,
                  label: Text('套用搭配', semanticsLabel: '$name · 套用搭配'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
