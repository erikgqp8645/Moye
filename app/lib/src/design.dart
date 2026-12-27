part of 'book.dart';

enum RuleInk { ink, pale, red }

enum FishStyle { black, white, flower }

enum RailTitle { auto, custom, hidden }

enum RailSubtitle { auto, volume, chapter, hidden }

enum FolioStyle { chinese, capitals, arabic, hidden }

enum EarStyle { none, single, double, dark }

enum EarPosition { leftTop, leftBottom, rightTop, rightBottom }

enum Opener { none, inner, title }

enum Ending { none, bookVolume, volume, book }

enum Colophon { none, single, double }

String _snake(String word) =>
    word.replaceAllMapped(RegExp('[A-Z]'), (m) => '_${m[0]!.toLowerCase()}');

enum DesignKey<T extends Object> {
  noFrame<bool>(false),
  noRules<bool>(false),
  outerInk<RuleInk>(RuleInk.ink, choices: RuleInk.values),
  innerInk<RuleInk>(RuleInk.ink, choices: RuleInk.values),
  ruleInk<RuleInk>(RuleInk.ink, choices: RuleInk.values),
  outerWidth<int>(300, range: (10, 500)),
  innerWidth<int>(100, range: (10, 300)),
  ruleWidth<int>(45, range: (5, 200)),
  strength<int>(100, range: (1, 100)),
  noRail<bool>(false),
  thinMouth<bool>(false),
  singleFish<bool>(false),
  fish<FishStyle>(FishStyle.black, choices: FishStyle.values),
  ear<EarStyle>(EarStyle.none, choices: EarStyle.values),
  earText<String>('', bytes: 32),
  earPosition<EarPosition>(EarPosition.leftTop, choices: EarPosition.values),
  title<RailTitle>(RailTitle.auto, choices: RailTitle.values),
  customTitle<String>('', bytes: 128),
  subtitle<RailSubtitle>(RailSubtitle.auto, choices: RailSubtitle.values),
  folio<FolioStyle>(FolioStyle.chinese, choices: FolioStyle.values),
  start<int>(1, range: (1, 9999)),
  restart<bool>(false),
  signature<String>('', bytes: 48),
  above<bool>(false),
  opener<Opener>(Opener.none, choices: Opener.values),
  ending<Ending>(Ending.none, choices: Ending.values),
  gap<int>(0, range: (0, 2)),
  credit<String>('', bytes: 72),
  seal<String>('', bytes: 24),
  intaglio<bool>(false),
  colophon<Colophon>(Colophon.none, choices: Colophon.values),
  newLeaf<bool>(false),
  absolute<bool>(false, type: true),
  volume<int>(0, type: true),
  chapter<int>(0, type: true),
  byline<int>(0, type: true),
  gloss<int>(0, type: true),
  rail<int>(0, type: true);

  const DesignKey(
    this.initial, {
    this.choices,
    this.range,
    this.bytes,
    this.type = false,
  });
  final T initial;
  final List<Enum>? choices;
  final (int, int)? range;
  final int? bytes;
  final bool type;
  String get field => _snake(name);

  T decode(Object? value, bool fixed) {
    final v = choices == null
        ? value
        : choices!.where((item) => _snake(item.name) == value).firstOrNull;
    if (v is! T ||
        v is String &&
            (utf8.encode(v).length > bytes! ||
                v.contains(
                  RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029\ufffe\uffff]'),
                )) ||
        v is int &&
            (range != null
                ? v < range!.$1 || v > range!.$2
                : v != 0 && (fixed ? v < 60 || v > 540 : v < 20 || v > 200))) {
      throw FormatException('版式选项 $field 无效。');
    }
    return v;
  }
}

class PrintDesign {
  const PrintDesign._(this._values, this.glossFace);
  const PrintDesign() : this._(const {}, null);
  final Map<DesignKey, Object> _values;
  final BodyFace? glossFace;
  bool get isEmpty => _values.isEmpty && glossFace == null;

  T get<T extends Object>(DesignKey<T> key) =>
      (_values[key] ?? key.initial) as T;
  PrintDesign set<T extends Object>(DesignKey<T> key, T value) {
    final next = {..._values};
    if (key.initial == value) {
      next.remove(key);
    } else {
      next[key] = value;
    }
    return PrintDesign._(next, glossFace);
  }

  PrintDesign withGlossFace(BodyFace? face) => PrintDesign._(_values, face);

  PrintDesign withoutBorders() {
    final values = {..._values};
    for (final key in const [
      DesignKey.noFrame,
      DesignKey.noRules,
      DesignKey.noRail,
      DesignKey.innerInk,
      DesignKey.outerInk,
      DesignKey.ruleInk,
      DesignKey.innerWidth,
      DesignKey.outerWidth,
      DesignKey.ruleWidth,
      DesignKey.strength,
      DesignKey.thinMouth,
      DesignKey.singleFish,
      DesignKey.fish,
      DesignKey.ear,
      DesignKey.earText,
      DesignKey.earPosition,
    ]) {
      values.remove(key);
    }
    return PrintDesign._(values, glossFace);
  }

  factory PrintDesign.fromJson(Object? input) {
    if (input == null) return const PrintDesign();
    if (input is! Json) throw const FormatException('版式选项无效。');
    final sizes = input['sizes'] ?? const <String, Object?>{};
    if (sizes is! Json) throw const FormatException('字号选项无效。');
    final face = sizes['gloss_face'];
    final glossFace = BodyFace.values.asNameMap()[face];
    if (face != null && glossFace == null) {
      throw const FormatException('夹注字体无效。');
    }
    final values = <DesignKey, Object>{};
    for (final key in DesignKey.values) {
      final group = key.type ? sizes : input;
      if (!group.containsKey(key.field)) continue;
      final value = key.decode(group[key.field], sizes['absolute'] == true);
      if (value != key.initial) values[key] = value;
    }
    final design = PrintDesign._(values, glossFace);
    if (design.get(DesignKey.title) == RailTitle.custom &&
        design.get(DesignKey.customTitle).trim().isEmpty) {
      throw const FormatException('自定版心书名不可为空。');
    }
    return design;
  }

  Json toJson() {
    final data = <String, Object?>{};
    final sizes = <String, Object?>{'gloss_face': ?glossFace?.name};
    for (final key in DesignKey.values) {
      final value = _values[key];
      if (value != null) {
        (key.type ? sizes : data)[key.field] = value is Enum
            ? _snake(value.name)
            : value;
      }
    }
    if (sizes.isNotEmpty) data['sizes'] = sizes;
    return data;
  }
}

class PrintedFrame {
  PrintedFrame.fromJson(Json data)
    : rules = (data['rules'] as List).map((item) {
        final rule = item as List;
        return (
          point(rule[0]),
          point(rule[1]),
          (rule[2] as num).toDouble(),
          rule[3] as int,
        );
      }).toList(),
      fish = (data['fish'] as List)
          .map((f) => (f as List).map(point).toList())
          .toList(),
      boxes = (data['boxes'] as List).map((item) {
        final box = (item as List).cast<num>();
        return (
          Rect.fromLTWH(
            box[0].toDouble(),
            box[1].toDouble(),
            box[2].toDouble(),
            box[3].toDouble(),
          ),
          box[4].toDouble(),
          box[5].toInt(),
        );
      }).toList();
  static ui.Offset point(Object? pair) {
    final xy = (pair as List).cast<num>();
    return ui.Offset(xy.first.toDouble(), xy.last.toDouble());
  }

  final List<(ui.Offset, ui.Offset, double, int)> rules;
  final List<List<ui.Offset>> fish;
  final List<(Rect, double, int)> boxes;
}
