part of 'book.dart';

enum StopPosition { auto, lower, side }

enum QuoteStyle { auto, original, corner, hidden }

enum BookMarks { auto, original, wave, hidden }

enum Digits {
  original('原样逐位'),
  horizontal('纵中横'),
  han('汉字数字');

  const Digits(this.label);
  final String label;
}

extension NumberLayout on LayoutOptions {
  LayoutOptions withDigits(Digits mode) =>
      copyWith(typesetting: typesetting.copyWith(digits: mode));
}

enum NumberUse {
  era('年号', 'era_digits'),
  year('公元年份', 'year_digits'),
  volume('卷次', 'volume_digits'),
  note('注号', 'note_digits');

  const NumberUse(this.label, this.key);
  final String label;
  final String key;
}

class Typesetting {
  const Typesetting({
    this.position = StopPosition.auto,
    this.fullStops = false,
    this.quotes = QuoteStyle.auto,
    this.bookMarks = BookMarks.auto,
    this.redWave = false,
    this.digits = Digits.original,
    this.limit = 2,
    this.rules = const {},
    this.protectDecimals = true,
    this.protectCodes = true,
  });

  final StopPosition position;
  final bool fullStops;
  final QuoteStyle quotes;
  final BookMarks bookMarks;
  final bool redWave;
  final Digits digits;
  final int limit;
  final Map<NumberUse, Digits> rules;
  final bool protectDecimals;
  final bool protectCodes;

  Typesetting copyWith({
    StopPosition? position,
    bool? fullStops,
    QuoteStyle? quotes,
    BookMarks? bookMarks,
    bool? redWave,
    Digits? digits,
    int? limit,
    Map<NumberUse, Digits>? rules,
    bool? protectDecimals,
    bool? protectCodes,
  }) => Typesetting(
    position: position ?? this.position,
    fullStops: fullStops ?? this.fullStops,
    quotes: quotes ?? this.quotes,
    bookMarks: bookMarks ?? this.bookMarks,
    redWave: redWave ?? this.redWave,
    digits: digits ?? this.digits,
    limit: limit ?? this.limit,
    rules: rules ?? this.rules,
    protectDecimals: protectDecimals ?? this.protectDecimals,
    protectCodes: protectCodes ?? this.protectCodes,
  );

  Typesetting withRule(NumberUse use, Digits? value) => copyWith(
    rules: Map.unmodifiable({...Map.of(rules)..remove(use), use: ?value}),
  );

  Json toJson() => {
    'stop_position': position.name,
    'full_stops': fullStops,
    'quote_style': quotes.name,
    'book_marks': bookMarks.name,
    'red_book_wave': redWave,
    'digits': digits.name,
    'digit_limit': limit,
    for (final use in NumberUse.values)
      use.key: rules[use]?.name ?? (use == NumberUse.note ? 'original' : null),
    'protect_decimals': protectDecimals,
    'protect_codes': protectCodes,
  };

  factory Typesetting.fromJson(Json json) {
    const invalid = FormatException('句读或数字排印参数无效。');
    T choice<T extends Enum>(String key, List<T> values) =>
        values.asNameMap()[json[key]] ?? (throw invalid);
    bool flag(String key) => switch (json[key]) {
      final bool value => value,
      _ => throw invalid,
    };
    final limit = json['digit_limit'];
    if (limit is! int || limit < 2 || limit > 4) throw invalid;
    return Typesetting(
      position: choice('stop_position', StopPosition.values),
      fullStops: flag('full_stops'),
      quotes: choice('quote_style', QuoteStyle.values),
      bookMarks: choice('book_marks', BookMarks.values),
      redWave: flag('red_book_wave'),
      digits: choice('digits', Digits.values),
      limit: limit,
      rules: Map.unmodifiable({
        for (final use in NumberUse.values)
          if (use == NumberUse.note || json[use.key] != null)
            use: choice(use.key, Digits.values),
      }),
      protectDecimals: flag('protect_decimals'),
      protectCodes: flag('protect_codes'),
    );
  }
}
