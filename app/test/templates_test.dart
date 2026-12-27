import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moye/src/book.dart';
import 'package:moye/src/engine.dart';
import 'package:moye/src/example.dart';
import 'package:moye/src/fonts.dart';
import 'package:moye/src/layout_details.dart';
import 'package:moye/src/panels.dart';
import 'package:moye/src/preferences.dart';
import 'package:moye/src/reader.dart';
import 'package:moye/src/sheet.dart';
import 'package:moye/src/templates.dart';

import 'native.dart';

class _HeldPreview extends Fake implements Engine {
  _HeldPreview(this.native);

  final Engine native;
  final last = Completer<void>();
  final opened = <int>[];
  final closed = <int>[];
  late int trial;

  @override
  Future<OpenBook> open(Manuscript draft, LayoutOptions options) async {
    final book = await native.open(draft, options);
    if (draft == example) opened.add(book.session);
    return book;
  }

  @override
  Future<OpenBook> openPreview(int session) async {
    final copy = await native.openPreview(session);
    trial = copy.session;
    return copy;
  }

  @override
  Future<RetainedLocation> locateRetained(
    int session,
    Source source, {
    bool plate = false,
  }) => native.locateRetained(session, source, plate: plate);

  @override
  Future<PageResult> page(
    int session,
    int index, {
    BookPart part = BookPart.body,
    BookOptions book = const BookOptions(),
    bool deferTargets = true,
  }) async {
    if (opened.contains(session)) {
      if (opened.length == 1) throw const MoyeError('page', '测试读取失败');
      if (opened.length == 3) await last.future;
    }
    return native.page(
      session,
      index,
      part: part,
      book: book,
      deferTargets: deferTargets,
    );
  }

  @override
  Future<void> close(int session) async {
    await native.close(session);
    closed.add(session);
  }

  @override
  Future<void> shutdown() => native.shutdown();
}

Future<void> _until(
  WidgetTester tester,
  bool Function() done, {
  bool settle = true,
}) async {
  final elapsed = Stopwatch()..start();
  while (!done()) {
    if (elapsed.elapsed > const Duration(seconds: 10)) fail('试排超时');
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  if (settle) await tester.pumpAndSettle();
}

Finder _sample(String name) =>
    find.descendant(of: find.byType(TemplateStrip), matching: find.text(name));

SheetPainter _sheet(WidgetTester tester) {
  final paint = find.descendant(
    of: find.byType(PreviewPaper),
    matching: find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is SheetPainter,
    ),
  );
  return tester.widget<CustomPaint>(paint).painter! as SheetPainter;
}

Future<Reader> _details(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  late Reader reader;
  late BookFonts fonts;
  await tester.runAsync(() async {
    reader = Reader(await startNativeEngine());
    fonts = await BookFonts.load();
    await reader.openDraft(
      Manuscript(title: '試印本', text: '# 冬夜\n${'星移月落，窗外疏梅。' * 110}'),
      preserveCharacters: true,
    );
    await reader.view(BookPart.body);
  });
  addTearDown(reader.dispose);
  await tester.pumpWidget(_panel(reader, fonts));
  await _layoutTap(tester, find.text('打开详细排版'));
  return reader;
}

Future<void> _layoutTap(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }
  await tester.tap(finder);
  await tester.pump();
  await _until(
    tester,
    () =>
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        find.byType(LinearProgressIndicator).evaluate().isEmpty,
  );
}

Future<void> _showSaved(WidgetTester tester, String name) async {
  await tester.scrollUntilVisible(
    find.byTooltip('删除模板「$name」'),
    160,
    scrollable: find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Widget _panel(Reader reader, BookFonts fonts) => MaterialApp(
  home: Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => openLayoutDetails(context, reader, fonts),
        child: const Text('打开详细排版'),
      ),
    ),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('排印参数随模板和书稿重开，汉字数字仍可按原字查改、撤销和跳注', () async {
    const raw = '“第12卷”《日記》乾隆25年、2026年，3.14寸[12]。\n[12]舊注。';
    const layout = LayoutOptions(
      traditional: false,
      punctuation: Punctuation.ink,
      typesetting: Typesetting(
        quotes: QuoteStyle.corner,
        position: StopPosition.side,
        bookMarks: BookMarks.wave,
        redWave: true,
        limit: 3,
        digits: Digits.han,
        rules: {NumberUse.volume: Digits.horizontal},
      ),
    );
    const template = BodyTemplate(layout, BodyFace.kai, BodyPaper.none);
    final settings = Preferences.fromJson(
      const Preferences(templates: {'校记': template}).toJson(),
    );
    expect(settings.templates['校记']!.matches(template), isTrue);
    expect(
      () => Preferences.fromJson({
        'layout': {'digit_limit': 5},
      }),
      throwsFormatException,
    );
    final dir = await Directory.systemTemp.createTemp('moye-numbers-');
    addTearDown(() => dir.delete(recursive: true));
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    await reader.openDraft(const Manuscript(title: '校記', text: raw));
    await reader.configure(layout);
    await reader.saveManuscript(Rect.zero, directory: dir);
    expect(reader.failed, isFalse, reason: reader.message);
    final file = await dir.list().firstWhere((e) => e.path.endsWith('.moye'));
    await reader.openFile(file.path);
    await reader.view(BookPart.body);
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.options.toJson(), layout.toJson());
    final page = reader.page!;
    expect(page.sourceText, raw);
    expect(page.noteLinks.length, 2);
    expect(
      page.printedGlyphs.where((g) => !g.hidden).map((g) => g.text).join(),
      contains('「第12卷」日記乾隆二十五年、二〇二六年，3.14寸[12]。'),
    );
    expect(page.glyphs.where((g) => g.redWave).map((g) => g.text).join(), '日記');
    final hit = (await reader.findText(reader.book!, '25年'))!;
    expect(hit.printed, '二十五年');
    expect(hit.issue, isNull);
    await reader.replaceMatch(hit, '26年');
    expect(reader.page!.sourceText, contains('26年'));
    await reader.undo();
    expect(reader.page!.sourceText, raw);
    expect(reader.page!.noteLinks, page.noteLinks);
    await reader.openDraft(const Manuscript(title: '里程', text: '路長10里。'));
    await reader.configure(layout);
    final zero = (await reader.findText(reader.book!, '0'))!;
    expect(zero.issue, isNull);
    expect(zero.page.glyphs[zero.page.selectionEnd(2)].text, '0');
    expect(zero.highlight, zero.page.glyphs[2].source);
    await reader.replaceMatch(zero, '2');
    expect(reader.page!.sourceText, '路長12里。');
  });

  testWidgets('同文实排三案，放大、差异开关和窄屏选用均不串写', (tester) async {
    final reader = await _details(tester, const Size(1280, 850));
    final before = reader.page;
    Future<void> tap(String label) =>
        _layoutTap(tester, find.text(label).first);
    await tap('句读与标记');
    await tap('墨点');
    await tap('字右侧');
    await tap('直角引号');
    await tap('波浪线');
    await tap('朱色');
    await tap('数字排印');
    await tap('纵中横');
    await _layoutTap(tester, find.byTooltip('增大合排上限'));
    final trialText = _sheet(tester).page.sourceText;
    await tap('试排对比');
    final painters = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is SheetPainter,
    );
    List<SheetPainter> proofs() => tester
        .widgetList<CustomPaint>(painters)
        .map((p) => p.painter! as SheetPainter)
        .toList();
    expect(proofs().map((p) => p.options.typesetting.digits), Digits.values);
    expect(proofs().map((p) => p.page.sourceText).toSet(), hasLength(1));
    expect(
      proofs()[1].page.glyphs
          .where((g) => g.figure == Digits.horizontal)
          .map((g) => g.text)
          .join(),
      '1225',
    );
    expect(
      proofs()[2].page.printedGlyphs.map((g) => g.text).join(),
      contains('乾隆二十五年'),
    );
    expect(proofs().first.differences, hasLength(8));
    await _layoutTap(tester, find.byTooltip('放大对比页'));
    expect(find.text('125%'), findsOneWidget);
    await tap('标出差异');
    expect(proofs().every((p) => p.differences.isEmpty), isTrue);
    await _layoutTap(tester, find.byTooltip('试排内容'));
    await tap('当前稿');
    expect(proofs().map((p) => p.page.sourceText), everyElement(trialText));
    await tap('取消');
    expect(_sheet(tester).options.typesetting.digits, Digits.horizontal);
    await tap('试排对比');
    tester.view.physicalSize = const Size(360, 700);
    await tester.pumpAndSettle();
    await tap('汉字数字');
    expect(proofs().single.options.typesetting.digits, Digits.han);
    await tap('使用汉字数字');
    expect(reader.page, same(before));
    expect(_sheet(tester).differences, isEmpty);
    await tap('应用');
    await _until(tester, () => !reader.busy);
    expect(reader.options.punctuation, Punctuation.ink);
    expect(reader.options.typesetting.position, StopPosition.side);
    expect(reader.options.typesetting.digits, Digits.han);
    expect(reader.options.typesetting.limit, 3);
    expect(reader.options.typesetting.redWave, isTrue);
    await tester.runAsync(reader.shutdown);
  });

  test('自存白文组合保留补字和专名，成书可保版，线装独立写出', () async {
    final root = await Directory.systemTemp.createTemp('moye-combined-');
    addTearDown(() => root.delete(recursive: true));
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    final fonts = await BookFonts.load();
    await reader.openDraft(
      const Manuscript(title: '試校', text: '# 江行\n王維過山﨑。'),
      preserveCharacters: true,
    );
    await reader.setSupplement(true);
    await reader.view(BookPart.body);
    await reader.setName((
      start: (block: 1, byte: 0),
      end: (block: 1, byte: 6),
    ), true);
    await reader.applyTemplate(
      const BodyTemplate(
        LayoutOptions(
          punctuation: Punctuation.plain,
          topMargin: 90,
          titleWave: true,
        ),
        BodyFace.kai,
        BodyPaper.xuan,
      ),
    );
    expect(reader.failed, isFalse, reason: reader.message);
    final page = reader.page!;
    expect(
      page.glyphs.where((g) => g.nameLine).map((g) => g.text).join(),
      '王維',
    );
    expect(page.glyphs.where((g) => g.wave).map((g) => g.text).join(), '江行');
    expect(page.glyphs.last.hidden, isTrue);
    final variant = page.glyphs.singleWhere((g) => g.text == '﨑');
    expect(fonts.familyFor(page, variant), BodyFace.ming.family);
    expect(reader.options.traditional, isFalse);
    await reader.chooseOutput(root);
    await reader.export(fonts, BookFormat.pdf, Rect.zero);
    expect(reader.failed, isFalse, reason: reader.message);
    final book = reader.selected!.lastSaved!.result;
    expect(book.warnings.join(), contains('按原码点补排 1 种汉字：﨑'));
    await reader.exportThreadBound(
      fonts,
      const PrintBinding(paper: PrintPaper.a4, colophon: false),
      Rect.zero,
    );
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.message, contains('按原码点补排 1 种汉字：﨑'));
    expect(reader.selected!.lastSaved!.result.path, book.path);
    await reader.openFile(book.path);
    expect(reader.edition, isNotNull, reason: reader.message);
    await reader.exportThreadBound(
      fonts,
      const PrintBinding(paper: PrintPaper.a4, colophon: false),
      Rect.zero,
    );
    expect(reader.failed, isTrue);
    expect(reader.message, contains('墨叶成书'));
  });

  test('旧偏好、保存的自定义版式与恢复默认分别生效，换稿不带入文字处理或题签', () async {
    final root = await Directory.systemTemp.createTemp('moye-template-');
    addTearDown(() => root.delete(recursive: true));
    final file = await File.fromUri(root.uri.resolve('settings.json'))
        .writeAsString(
          '{"layout":{"columns":10,"font_size":28.5,"punctuation":"original",'
          '"traditional":false},"face":"iansui","paper":"hemp"}',
        );
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.dispose);
    await reader.initialize(preferencesFile: file);
    expect(reader.options.topMargin, 65);
    expect(reader.options.frameless, isFalse);
    expect(reader.options.columns, 10);
    expect(reader.options.punctuation, Punctuation.original);
    final style = reader.publication.style;
    final saved = BodyTemplate(reader.options, style.face, style.paper);
    reader.saveTemplates({'小楷': saved});
    await reader.applyTemplate(bodyTemplates['明刻密行']!);
    expect(reader.options.traditional, isFalse);
    expect(reader.page!.face, BodyFace.ming);
    await reader.resetStyle();
    expect(reader.options.toJson(), const LayoutOptions().toJson());
    await reader.shutdown();

    final prefs = await Preferences.read(file);
    expect(prefs.layout.toJson(), const LayoutOptions().toJson());
    final other = Reader(await startNativeEngine());
    addTearDown(() async {
      await other.shutdown();
      other.dispose();
    });
    await other.initialize(preferencesFile: file);
    await other.openDraft(const Manuscript(title: '自題', text: '# 乙\n新稿，另排。'));
    await other.setSlip(title: '保留題簽', author: '');
    await other.applyTemplate(other.templates['小楷']!);
    expect(other.failed, isFalse, reason: other.message);
    expect(other.options.traditional, isTrue);
    expect(other.options.columns, 10);
    expect(other.page!.face, BodyFace.wenkai);
    expect(other.page!.paper, BodyPaper.sajin);
    expect(other.publication.title, '保留題簽');
    expect(other.part, BookPart.body);
  });

  test('每栏字数与 Rust 实排满栏一致，天头地脚同时改变选栏边界', () async {
    final engine = await startNativeEngine();
    addTearDown(engine.shutdown);
    final fonts = await BookFonts.load();
    for (final template in bodyTemplates.values) {
      final layout = template.layout;
      final options = layout.fitCells(layout.fullCells + 1)!;
      final opened = await engine.open(
        Manuscript(title: '試排', text: '風' * 100),
        options,
      );
      final page = (await engine.page(opened.session, 0)).page!;
      final full = page.glyphs.where((g) => g.column == 1);
      expect(full.length, layout.fullCells + 1);
      expect(full.first.y, options.topMargin);
      final painter = SheetPainter(page, options, fonts);
      expect(painter.columnBox(1).top, options.topMargin - 9);
      expect(painter.columnBox(1).bottom, 778 - options.bottomMargin + 9);
      await engine.close(opened.session);
    }
  });

  testWidgets('刻本实排十行二十字，切换含注示例与保存不动当前稿，应用后按格换页', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    late Reader reader;
    late BookFonts fonts;
    await tester.runAsync(() async {
      reader = Reader(await startNativeEngine());
      fonts = await BookFonts.load();
      await reader.openDraft(Manuscript(title: '校樣', text: '${'春，秋。' * 100}末'));
      await reader.view(BookPart.body);
    });
    addTearDown(reader.dispose);
    final original = reader.page;
    await tester.pumpWidget(_panel(reader, fonts));
    Future<void> tap(String label) =>
        _layoutTap(tester, find.text(label).first);
    await tap('打开详细排版');
    await tap('句读与标记');
    await tap('白文');
    await tap('行格与版框');
    await tap('刻本行格');
    await _layoutTap(tester, find.byTooltip('减小半叶行数'));
    await tap('左右双边');
    await tap('版心与鱼尾');
    await tap('粗黑口');
    await tap('行格与版框');
    await tap('满行校样');
    final sample = _sheet(tester);
    expect(find.textContaining('实排半叶 10 行 · 每行 20 字'), findsOneWidget);
    expect(sample.page.glyphs.length, 200);
    expect(sample.options.blackMouth && sample.options.sideDouble, isTrue);
    await tap('含注示例');
    final gloss = _sheet(tester).page;
    expect(
      gloss.glyphs.map((g) => g.lane),
      containsAll(['gloss_left', 'gloss_right']),
    );
    await tap('保存为模板…');
    await tester.enterText(find.byType(TextFormField), '刻本十行');
    await tap('保存');
    expect(reader.page, same(original));
    final restored = Preferences.fromJson(
      Preferences(templates: reader.templates).toJson(),
    );
    expect(
      restored.templates['刻本十行']!.layout.toJson(),
      sample.options.toJson(),
    );
    await tap('应用版式');
    await _until(tester, () => !reader.busy);
    expect(reader.options.toJson(), sample.options.toJson());
    expect(reader.page!.glyphs.where((g) => !g.hidden), hasLength(200));
    await tester.runAsync(() async {
      await reader.goTo(1);
      expect(reader.page!.sourceText, '末');
      await reader.shutdown();
    });
  });

  testWidgets('四版试排使用当前稿副本，恢复和取消不改变当前稿，应用与样页一致', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 810);
    addTearDown(tester.view.reset);
    late Reader reader;
    late BookFonts fonts;
    await tester.runAsync(() async {
      reader = Reader(await startNativeEngine());
      fonts = await BookFonts.load();
      await reader.openDraft(Manuscript(title: '甲本', text: '樓外青山。' * 160));
      await reader.configure(
        const LayoutOptions(
          topMargin: 80,
          traditional: false,
          omitCopyright: false,
        ),
      );
      await reader.setStyle(defaultStyle.withColor(CoverScheme.indigo));
      await reader.setSlip(title: '手填題簽', author: '甲');
      await reader.setSupplement(true);
      reader.setFormat(BookFormat.epub);
      await reader.goTo(1);
    });
    addTearDown(reader.dispose);
    final original = reader.page!;
    final entry = reader.selected;
    final book = reader.publication;
    final layout = reader.options;
    expect(original.index, 1);
    await tester.pumpWidget(_panel(reader, fonts));
    Future<void> tap(String text) => _layoutTap(tester, find.text(text).first);
    await tap('打开详细排版');
    await _layoutTap(tester, find.bySemanticsLabel('选择正文模板'));
    for (final item in templateSamples.entries) {
      await _layoutTap(tester, _sample(item.key));
      final proof = _sheet(tester);
      expect(proof.page.sourceText, contains('樓外青山'));
      expect(proof.page.face, item.value.face);
      expect(proof.page.paper, item.value.paper);
      expect(proof.options.toJson(), item.value.applyTo(layout).toJson());
      expect(proof.page.supplement, isTrue);
      expect(reader.page, same(original));
    }
    await tap('打开时的正文版式');
    expect(_sheet(tester).options.toJson(), layout.toJson());
    await tap('纸张与边距');
    await _layoutTap(tester, find.byTooltip('增大天头'));
    await tap('取消');
    expect(reader.page, same(original));
    expect(reader.selected, same(entry));
    expect(reader.publication, same(book));
    expect(reader.options, same(layout));

    await tap('打开详细排版');
    await _layoutTap(tester, find.bySemanticsLabel('选择正文模板'));
    await _layoutTap(tester, _sample('明刻密行'));
    await tap('句读与标记');
    await tap('白文');
    final plain = _sheet(tester);
    final dense = bodyTemplates['明刻密行']!.applyTo(layout);
    expect(
      plain.options.toJson(),
      dense.copyWith(punctuation: Punctuation.plain).toJson(),
    );
    expect(plain.page.glyphs.firstWhere((g) => g.text == '。').hidden, isTrue);
    expect(find.text('自定义版式'), findsOneWidget);
    await tap('篇题波浪线');
    await tap('版心与鱼尾');
    await tap('无鱼尾');
    await tap('纸张与边距');
    await _layoutTap(tester, find.byTooltip('减小地脚'));
    await tap('行格与版框');
    await tap('四周单边');
    await _layoutTap(tester, find.byTooltip('增大每栏字数'));
    final proof = _sheet(tester);
    expect(proof.options.bottomMargin, 50);
    expect(proof.options.singleFrame, isTrue);
    expect(proof.options.hideFishtails, isTrue);
    expect(proof.options.fontSize, lessThan(dense.fontSize));
    expect(proof.options.titleWave, isTrue);
    await tap('应用版式');
    await _until(tester, () => !reader.busy);
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.options.toJson(), proof.options.toJson());
    expect(
      reader.publication.toJson(),
      book
          .withStyle(
            book.style.withFace(proof.page.face).withPaper(proof.page.paper),
          )
          .toJson(),
    );
    expect(reader.format, BookFormat.epub);
    expect(reader.selected, same(entry));
    expect(reader.page!.sourceText, contains('樓外青山'));
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('搭配小样按需展开，单换纸不改行款，整套试排不改文稿处理，取消不改本稿', (tester) async {
    final reader = await _details(tester, const Size(1160, 840));
    final original = reader.page;
    Future<void> tap(String label) =>
        _layoutTap(tester, find.text(label).first);
    await tap('刻本行格');
    await tap('文稿处理');
    await tap('智能排版');
    await tap('移除版权页');
    await tap('背景与纸样');
    expect(find.text('素笺写本'), findsNothing);
    await tap('搭配小样');
    final before = _sheet(tester);
    await _layoutTap(tester, find.bySemanticsLabel('素笺写本 · 仅换纸'));
    final paper = _sheet(tester);
    expect(paper.page.paper, BodyPaper.xuan);
    expect(paper.page.face, before.page.face);
    expect(paper.options.toJson(), before.options.toJson());
    for (final (name, face, stock, columns, stops) in [
      ('素笺写本', BodyFace.ming, BodyPaper.xuan, 9, Punctuation.vermilion),
      ('宋韵白文', BodyFace.serif, BodyPaper.bailuo, 12, Punctuation.plain),
      ('诗笺小品', BodyFace.wenkai, BodyPaper.zhusu, 8, Punctuation.plain),
      ('仿古抄本', BodyFace.kai, BodyPaper.bamboo, 10, Punctuation.vermilion),
      ('单边无界', BodyFace.zhuque, BodyPaper.bailuo, 10, Punctuation.original),
      ('朱丝淡栏', BodyFace.ming, BodyPaper.bailuo, 9, Punctuation.plain),
    ]) {
      await _layoutTap(tester, find.bySemanticsLabel('$name · 套用搭配'));
      final proof = _sheet(tester);
      final o = proof.options;
      expect(proof.page.sourceText, contains('星移月落'));
      expect(proof.page.face, face);
      expect(proof.page.paper, stock);
      expect(o.columns, columns);
      expect(o.punctuation, stops);
      expect(o.hasFrame, name == '单边无界');
      expect(o.hasRules, name == '朱丝淡栏');
      expect(o.gridRows, 0);
      expect(o.smart, isFalse);
      expect(o.traditional, before.options.traditional);
      expect(o.omitCopyright, before.options.omitCopyright);
      expect(reader.page, same(original));
    }
    await tap('取消');
    expect(reader.page, same(original));
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('窄屏搭配可再调纸样与字号，保存模板和应用版式互不代替', (tester) async {
    final reader = await _details(tester, const Size(360, 740));
    final original = reader.page;
    Future<void> tap(String label) =>
        _layoutTap(tester, find.text(label).first);
    await _layoutTap(tester, find.byTooltip('切换排版分类'));
    await _layoutTap(
      tester,
      find.ancestor(
        of: find.text('背景与纸样'),
        matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
      ),
    );
    await tap('搭配小样');
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await _layoutTap(tester, find.bySemanticsLabel('宋韵白文 · 套用搭配'));
    expect(
      _sheet(tester).page.glyphs.firstWhere((g) => g.text == '，').hidden,
      isTrue,
    );
    await _layoutTap(tester, find.bySemanticsLabel('仿古抄本 · 仅换纸'));
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();
    await tap('字体');
    await _layoutTap(tester, find.byTooltip('增大正文字号'));
    final proof = _sheet(tester);
    expect(proof.page.paper, BodyPaper.bamboo);
    expect(proof.page.face, BodyFace.serif);
    expect(proof.options.fontSize, 27.5);
    expect(proof.options.punctuation, Punctuation.plain);
    await _layoutTap(tester, find.byTooltip('保存为模板…'));
    await tester.enterText(find.byType(TextFormField), '竹纸白文');
    await tap('保存');
    final saved = Preferences.fromJson(
      Preferences(templates: reader.templates).toJson(),
    ).templates['竹纸白文']!;
    expect(
      saved.matches(
        BodyTemplate(proof.options, proof.page.face, proof.page.paper),
      ),
      isTrue,
    );
    expect(reader.page, same(original));
    await tap('应用');
    await _until(tester, () => !reader.busy);
    expect(reader.options.toJson(), proof.options.toJson());
    expect(reader.page!.paper, proof.page.paper);
    expect(reader.page!.face, proof.page.face);
    await tester.runAsync(reader.shutdown);
  });

  test('搭配应用只换正文版式，模板与书稿重开沿用实排参数', () async {
    final root = await Directory.systemTemp.createTemp('moye-pairings-');
    addTearDown(() => root.delete(recursive: true));
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    await reader.openDraft(example, preserveCharacters: true);
    await reader.setStyle(defaultStyle.withColor(CoverScheme.indigo));
    await reader.setSlip(title: '手填題簽', author: '甲');
    final design = const PrintDesign()
        .set(DesignKey.ear, EarStyle.dark)
        .set(DesignKey.earText, '原耳')
        .set(DesignKey.innerInk, RuleInk.red)
        .set(DesignKey.innerWidth, 180)
        .set(DesignKey.signature, '藏本')
        .set(DesignKey.opener, Opener.inner)
        .set(DesignKey.ending, Ending.bookVolume)
        .set(DesignKey.credit, '甲校')
        .set(DesignKey.seal, '藏')
        .set(DesignKey.intaglio, true)
        .set(DesignKey.colophon, Colophon.double);
    await reader.configure(
      reader.options.copyWith(
        design: design,
        blackMouth: true,
        typesetting: const Typesetting(
          digits: Digits.horizontal,
          limit: 3,
          quotes: QuoteStyle.corner,
          bookMarks: BookMarks.wave,
          redWave: true,
        ),
      ),
    );
    final settings = reader.options.typesetting.toJson();
    final proofs = await reader.numberProofs(
      sample: const Manuscript(title: '節選', text: '乾隆25年。'),
    );
    expect(
      proofs[Digits.han]!.printedGlyphs.map((g) => g.text).join(),
      contains('乾隆二十五年'),
    );
    await reader.setSupplement(true);
    reader.setFormat(BookFormat.epub);
    final book = reader.publication;
    for (final pairing in PaperPairing.values) {
      final template = pairing.templateFor(reader.options);
      await reader.applyTemplate(template);
      expect(reader.failed, isFalse, reason: reader.message);
      final applied = reader.options;
      expect(applied.typesetting.toJson(), settings);
      expect(applied.design.get(DesignKey.ear), EarStyle.none);
      expect(applied.design.get(DesignKey.signature), '藏本');
      expect(applied.design.get(DesignKey.opener), Opener.inner);
      expect(applied.design.get(DesignKey.ending), Ending.bookVolume);
      expect(applied.design.get(DesignKey.seal), '藏');
      expect(applied.design.get(DesignKey.credit), '甲校');
      expect(applied.design.get(DesignKey.intaglio), isTrue);
      expect(applied.design.get(DesignKey.colophon), Colophon.double);
      final style = book.style.withFace(pairing.face).withPaper(pairing.paper);
      expect(reader.publication.toJson(), book.withStyle(style).toJson());
      expect(reader.format, BookFormat.epub);
      expect(reader.draft!.text, example.text);
      expect(
        reader.page!.decorations.map((g) => g.text).join(),
        contains('江南小記'),
      );
      final saved = Preferences.fromJson(
        Preferences(templates: {'自选': template}).toJson(),
      ).templates['自选']!;
      expect(saved.applyTo(applied).toJson(), applied.toJson());
      final folder = await root.createTemp();
      await reader.saveManuscript(Rect.zero, directory: folder);
      expect(reader.failed, isFalse, reason: reader.message);
      await reader.resetStyle();
      await reader.openFile((await folder.list().single).path);
      expect(reader.failed, isFalse, reason: reader.message);
      expect(reader.options.toJson(), applied.toJson());
      expect(reader.publication.toJson(), book.withStyle(style).toJson());
      expect(reader.draft!.text, example.text);
      await reader.goTo(1);
      for (final part in [BookPart.contents, BookPart.body]) {
        await reader.view(part);
        final page = reader.visiblePage!;
        expect(page.part, part);
        expect(page.paper, pairing.paper);
        expect(page.frame?.fish ?? [], isEmpty);
        if (pairing == PaperPairing.single) {
          final rules = page.frame!.rules;
          expect(rules, hasLength(4));
          expect(rules.where((r) => r.$1.dy == r.$2.dy), hasLength(2));
          expect(rules.where((r) => r.$1.dx == r.$2.dx), hasLength(2));
          expect(rules.every((r) => r.$3 == 1 && r.$4 == 0x262626), isTrue);
        } else if (pairing == PaperPairing.red) {
          final rules = page.frame!.rules;
          expect(rules, hasLength(8));
          for (final (a, b, width, ink) in rules) {
            expect(a.dx, b.dx);
            expect(width, closeTo(.30, .001));
            expect(ink, 0xdd9e96);
          }
        } else {
          expect(applied.frameless, isTrue);
          expect(page.frame?.rules ?? [], isEmpty);
        }
      }
    }
  });

  testWidgets('带注号的 EPUB 校改后试排不改稿，套版保留标线、定位和撤销记录', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 810);
    addTearDown(tester.view.reset);
    late Reader reader;
    late Engine engine;
    late BookFonts fonts;
    late Directory root;
    late File input;
    late List<int> original;
    const name = (start: (block: 0, byte: 0), end: (block: 0, byte: 6));
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('moye-proof-style-');
      engine = await startNativeEngine();
      reader = Reader(engine);
      fonts = await BookFonts.load();
      await reader.openDraft(
        const Manuscript(title: '校本', text: '元積[1]。\n[1] 字微之。'),
      );
      await reader.chooseOutput(root);
      await reader.export(fonts, BookFormat.epub, Rect.zero);
      input = File(reader.selected!.outputPath!);
      original = await input.readAsBytes();
      await reader.openFile(input.path);
      await reader.view(BookPart.body);
      await reader.replace(reader.page!, name, '元稹');
      await reader.setName(name, true);
    });
    addTearDown(() => root.delete(recursive: true));
    addTearDown(reader.dispose);
    final edited = reader.page!;
    final session = reader.book!.session;
    String marked() =>
        reader.page!.glyphs.where((g) => g.nameLine).map((g) => g.text).join();
    expect(marked(), '元稹');
    expect(edited.notePairs, 1);
    await tester.pumpWidget(_panel(reader, fonts));
    for (final action in ['取消', '应用版式']) {
      await _layoutTap(tester, find.text('打开详细排版'));
      await _layoutTap(tester, find.bySemanticsLabel('选择正文模板'));
      await _layoutTap(tester, _sample('宋刻疏朗'));
      final trial = _sheet(tester).page;
      expect(trial.sourceText, contains('元稹[1]'));
      expect(trial.notePairs, 1);
      expect(
        trial.glyphs.where((g) => g.nameLine).map((g) => g.text).join(),
        '元稹',
      );
      expect(reader.page, same(edited));
      await _layoutTap(tester, find.text(action));
      await _until(tester, () => !reader.busy);
      expect(reader.book!.session, session);
      expect(marked(), '元稹');
    }
    expect(reader.page!.paper, BodyPaper.xuan);
    await tester.runAsync(() async {
      await reader.replace(reader.page!, name, '元微之');
      expect(marked(), '元微之');
      final reference = reader.page!.noteLinks.singleWhere(
        (n) => !n.definition,
      );
      expect(reference.source.start, (block: 0, byte: 9));
      await reader.followNote(reference);
      expect(reader.noteTarget, reference.target);
      await reader.followNote(
        reader.page!.noteLinks.singleWhere((n) => n.definition),
      );
      expect(reader.noteTarget, reference.source.start);
      await reader.export(fonts, BookFormat.epub, Rect.zero);
      expect(reader.failed, isFalse, reason: reader.message);
      final output = await engine.openFile(
        reader.selected!.outputPath!,
        reader.options,
      );
      final page = (await engine.page(output.session, 0)).page!;
      expect(page.sourceText, contains('元微之[1]'));
      expect(page.notePairs, 1);
      await engine.close(output.session);
      await reader.undo();
      expect(marked(), '元稹');
      await reader.undo();
      expect(marked(), isEmpty);
      await reader.undo();
      expect(reader.page!.sourceText, contains('元積[1]'));
      expect(reader.page!.notePairs, 1);
      expect(reader.page!.paper, BodyPaper.xuan);
      expect(await input.readAsBytes(), original);
      await reader.shutdown();
    });
  });

  testWidgets('示例失败可重试，待排期间不串样，关闭后释放示例和试排副本', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 810);
    addTearDown(tester.view.reset);
    late _HeldPreview engine;
    late BookFonts fonts;
    await tester.runAsync(() async {
      engine = _HeldPreview(await startNativeEngine());
      fonts = await BookFonts.load();
    });
    final reader = Reader(engine);
    addTearDown(reader.dispose);
    await tester.runAsync(
      () => reader.openDraft(
        const Manuscript(title: '校样', text: '一葉。'),
        scanSettings: const Preferences(layout: LayoutOptions(gridRows: 20)),
      ),
    );
    await tester.pumpWidget(_panel(reader, fonts));
    await _layoutTap(tester, find.text('打开详细排版'));
    await _layoutTap(tester, find.text('含注示例'));
    expect(find.textContaining('测试读取失败'), findsOneWidget);
    expect(find.byType(PreviewPaper), findsNothing);
    await _layoutTap(tester, find.text('重试'));
    expect(_sheet(tester).page.sourceText, contains('江南小記'));
    await _layoutTap(tester, find.text('返回当前稿'));
    expect(_sheet(tester).page.sourceText, '一葉。');
    await tester.tap(find.text('含注示例'));
    await tester.pump();
    await _until(tester, () => engine.opened.length == 3, settle: false);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '应用版式'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(LayoutDetails), findsNothing);
    engine.last.complete();
    await _until(tester, () => engine.closed.contains(engine.trial));
    expect(engine.closed, [...engine.opened, engine.trial]);
    expect(engine.opened, hasLength(3));
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('窄屏打开模板，调整、命名保存、关闭和重新选用', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 740);
    addTearDown(tester.view.reset);
    late Reader reader;
    late BookFonts fonts;
    await tester.runAsync(() async {
      reader = Reader(await startNativeEngine());
      fonts = await BookFonts.load();
      await reader.resetToExample();
    });
    addTearDown(reader.dispose);
    await tester.pumpWidget(_panel(reader, fonts));
    Future<void> tap(Finder finder) => _layoutTap(tester, finder);

    await tap(find.text('打开详细排版'));
    await tap(find.text('句读'));
    await tap(find.text('白文'));
    await tap(find.text('边距'));
    await tap(find.byTooltip('增大天头'));
    await tap(find.byTooltip('保存为模板…'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();
    expect(find.text('保存').hitTestable(), findsOneWidget);
    await tap(find.text('保存'));
    expect(find.text('请填写名称'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), ' 默认排版 ');
    await tap(find.text('保存'));
    expect(find.text('已有同名模板，请换个名称'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '自用白文');
    await tap(find.text('保存'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tap(find.text('取消'));
    expect(reader.options.vermilion, isTrue);
    await tap(find.text('打开详细排版'));
    await _showSaved(tester, '自用白文');
    await tap(find.text('自用白文'));
    await tap(find.text('应用'));
    await _until(tester, () => !reader.busy);
    expect(reader.busy, isFalse);
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.options.topMargin, 70);
    expect(reader.options.hideFishtails, isFalse);
    expect(reader.options.singleFrame, isFalse);
    expect(
      reader.page!.glyphs.where((g) => g.text == '，').first.hidden,
      isTrue,
    );
    await tap(find.text('打开详细排版'));
    await _showSaved(tester, '自用白文');
    await tap(find.byTooltip('删除模板「自用白文」'));
    await tap(find.text('取消').last);
    expect(reader.templates, contains('自用白文'));
    await tap(find.byTooltip('删除模板「自用白文」'));
    await tap(find.text('删除'));
    expect(reader.templates, isEmpty);
    await tap(find.text('取消'));
    expect(reader.options.punctuation, Punctuation.plain);
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('375 窄屏、矮窗和放大文字下长模板名不挤掉操作区', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    late Reader reader;
    late BookFonts fonts;
    await tester.runAsync(() async {
      reader = Reader(await startNativeEngine());
      fonts = await BookFonts.load();
      await reader.resetToExample();
    });
    addTearDown(reader.dispose);
    reader.saveTemplates({
      for (var i = 0; i < 12; i++) '校本長題${'藏書' * 9}$i': bodyTemplates['宋刻疏朗']!,
    });
    tester.view.physicalSize = const Size(375, 740);
    await tester.pumpWidget(_panel(reader, fonts));
    await _layoutTap(tester, find.text('打开详细排版'));
    await _showSaved(tester, reader.templates.keys.first);
    await _layoutTap(tester, find.text(reader.templates.keys.first));
    for (final (size, scale) in [
      (const Size(375, 740), 2.0),
      (const Size(900, 385), 1.6),
      (const Size(570, 340), 1.6),
      (const Size(320, 600), 1.3),
    ]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.text('应用').hitTestable(), findsOneWidget);
      expect(find.text('取消').hitTestable(), findsOneWidget);
      expect(_sheet(tester).page.face, BodyFace.serif);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('书耳、框栏、题记、字号与卷首尾以实际书页试排，模板和书稿保存后可恢复', (tester) async {
    final reader = await _details(tester, const Size(1350, 900));
    final before = reader.page;
    Future<void> tap(String value) =>
        _layoutTap(tester, find.text(value).first);
    Future<void> enter(String value) async {
      await tester.enterText(find.byType(TextFormField), value);
      await tap('确认');
    }

    LayoutOptions options() => _sheet(tester).options;
    await tap('版框');
    await tap('朱丝');
    expect(options().hasFrame, isFalse);
    expect(_sheet(tester).page.frame!.rules, hasLength(10));
    expect(_sheet(tester).page.frame!.fish, isEmpty);
    await tap('界栏');
    expect(options().frameless, isTrue);
    await tap('版框');
    await tap('四周单边');
    expect(_sheet(tester).page.frame!.rules, hasLength(4));
    await tap('界栏');
    await tap('书耳');
    await enter('聽雨');
    await tap('墨地');
    expect(
      _sheet(tester).page.decorations
          .where((g) => g.color == 0xffffff)
          .map((g) => g.text)
          .join(),
      '聽雨',
    );
    await tap('版心与鱼尾');
    await tap('完整');
    await tap('细黑口');
    await tap('单鱼尾');
    await tap('花鱼尾');
    expect(_sheet(tester).page.frame!.fish, hasLength(1));
    await tap('题记');
    await tap('自定');
    await enter('詞選');
    await tap('123');
    await _layoutTap(tester, find.byTooltip('增大起始叶码'));
    await tap('版心落款 · 无');
    await enter('校');
    await tap('叶码上方');
    expect(
      _sheet(tester).page.decorations.map((g) => g.text).join(),
      endsWith('校2'),
    );
    await tap('放大版心');
    expect(find.text('250%'), findsOneWidget);
    await tap('字体与字号');
    await tap('跟随正文');
    await _layoutTap(tester, find.byTooltip('增大篇题'));
    await tap('与正文字体相同');
    await tap('一點明體');
    expect(_sheet(tester).page.glossFace, BodyFace.ming);
    await tap('卷首与卷尾');
    await tap('内封');
    expect(_sheet(tester).page.insert, '卷首内封');
    await tap('卷尾');
    await tap('自动卷尾题');
    await tap('空一行');
    await tap('印文 · 无');
    await enter('驗');
    await tap('白文');
    expect(_sheet(tester).page.insert, '卷尾题');
    await tap('双边牌记');
    await tap('另起一叶');
    expect(_sheet(tester).page.insert, '卷末牌记');
    final chosen = options();
    expect(reader.page, same(before));
    await tap('保存为模板…');
    await tester.enterText(find.byType(TextFormField), '自用校本');
    await tap('保存');
    final stored = Preferences.fromJson(
      Preferences(templates: reader.templates).toJson(),
    );
    expect(stored.templates['自用校本']!.applyTo(chosen).toJson(), chosen.toJson());
    await tap('应用版式');
    await _until(tester, () => !reader.busy);
    expect(reader.options.matches(chosen), isTrue);
    await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('moye-design-');
      try {
        await reader.saveManuscript(Rect.zero, directory: tmp);
        await reader.resetStyle();
        expect(reader.options.design.isEmpty, isTrue);
        await reader.openFile((await tmp.list().single).path);
        expect(reader.failed, isFalse, reason: reader.message);
        expect(reader.options.matches(chosen), isTrue);
        expect(reader.page!.insert, '卷首内封');
      } finally {
        await tmp.delete(recursive: true);
      }
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('窄窗版心和卷尾试排可滚动，取消不改书稿', (tester) async {
    final reader = await _details(tester, const Size(360, 720));
    final old = reader.options;
    Future<void> tap(String value) =>
        _layoutTap(tester, find.text(value).first);
    await tap('版心');
    await tap('无版心');
    expect(_sheet(tester).page.links, isEmpty);
    await tap('半边');
    await tap('白鱼尾');
    await tap('题记');
    await tap('壹貳參');
    await tap('卷首尾');
    await tap('书名页');
    await tap('卷尾');
    await tap('单边牌记');
    expect(_sheet(tester).page.insert, '卷末牌记');
    await tap('取消');
    expect(reader.options, same(old));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('详细排版翻阅本稿副本、切换两种校样，取消只保留主动保存的模板', (tester) async {
    final reader = await _details(tester, const Size(1280, 900));
    final original = reader.page;
    final originalBook = reader.publication;
    final originalOptions = reader.options;
    Future<void> tap(String text) => _layoutTap(tester, find.text(text).first);
    expect(_sheet(tester).page.sourceText, contains('星移月落'));
    expect(
      tester.getSize(find.byType(InteractiveViewer)).height,
      greaterThan(570),
    );
    await _layoutTap(tester, find.byTooltip('下一张样页'));
    expect(_sheet(tester).page.index, 1);
    await _layoutTap(tester, find.byTooltip('放大样页'));
    expect(find.text('125%'), findsOneWidget);
    await tap('125%');
    await tap('刻本行格');
    await _layoutTap(tester, find.byTooltip('减小半叶行数'));
    await tap('左右双边');
    await tap('版心与鱼尾');
    await tap('粗黑口');
    await tap('行格与版框');
    await tap('满行校样');
    expect(find.text('实排半叶 10 行 · 每行 20 字'), findsOneWidget);
    expect(_sheet(tester).page.glyphs, hasLength(200));
    await tap('含注示例');
    expect(
      _sheet(tester).page.glyphs.map((g) => g.lane),
      contains('gloss_left'),
    );
    await tap('返回当前稿');
    expect(_sheet(tester).page.sourceText, contains('星移月落'));
    await tap('版心与鱼尾');
    await tap('完整');
    await tap('无鱼尾');
    await tap('行格与版框');
    await tap('无框无界');
    expect(_sheet(tester).options.frameless, isTrue);
    expect(find.text('黑口'), findsNothing);
    expect(find.text('左右双边'), findsNothing);
    await tap('版心与鱼尾');
    expect(find.text('双鱼尾'), findsNothing);
    expect(find.text('完整'), findsOneWidget);
    await tap('保存为模板…');
    await tester.enterText(find.byType(TextFormField), '十行黑口');
    await tap('保存');
    final saved = reader.templates['十行黑口']!.layout;
    expect(saved.frameless, isTrue);
    expect(saved.gridRows, 20);
    expect(saved.columns, 10);
    expect(saved.blackMouth && saved.sideDouble && saved.hideFishtails, isTrue);
    expect(saved.halfRail, isFalse);
    await tap('恢复默认');
    expect(_sheet(tester).options.toJson(), const LayoutOptions().toJson());
    await tap('取消');
    expect(reader.page, same(original));
    expect(reader.publication, same(originalBook));
    expect(reader.options, same(originalOptions));
    await tap('打开详细排版');
    await tap('默认排版');
    await tap('十行黑口');
    expect(_sheet(tester).options.gridRows, 20);
    expect(_sheet(tester).options.frameless, isTrue);
    await tap('行格与版框');
    await tap('无框无界');
    expect(
      _sheet(tester).options.toJson(),
      saved.copyWith(frameless: false).toJson(),
    );
    await _layoutTap(tester, find.bySemanticsLabel('选择正文模板'));
    await _layoutTap(tester, find.byTooltip('删除模板「十行黑口」'));
    await tap('删除');
    expect(reader.templates, isEmpty);
    await tap('应用版式');
    await _until(tester, () => !reader.busy);
    expect(reader.options.traditional, isFalse);
    expect(reader.options.gridRows, 20);
    expect(reader.page!.sourceText, contains('星移月落'));
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('窄屏样页与参数同屏，分组修改、恢复原版、保存和应用不串写', (tester) async {
    final reader = await _details(tester, const Size(390, 844));
    final original = reader.page;
    Future<void> tap(String label) =>
        _layoutTap(tester, find.text(label).first);
    final leaf = tester.getRect(find.byType(InteractiveViewer));
    expect(leaf.height, greaterThan(310));
    expect(leaf.bottom, lessThan(tester.getTopLeft(find.text('详细排版')).dy));
    await _layoutTap(tester, _sample('宋刻疏朗'));
    expect(_sheet(tester).page.face, BodyFace.serif);
    await tap('打开时的正文版式');
    expect(_sheet(tester).page.face, original!.face);
    await tap('边距');
    await _layoutTap(tester, find.byTooltip('增大天头'));
    await tap('字体');
    await _layoutTap(tester, find.byTooltip('减小正文字号'));
    await _layoutTap(tester, find.byTooltip('切换排版分类'));
    await _layoutTap(
      tester,
      find.ancestor(
        of: find.text('句读与标记'),
        matching: find.byWidgetPredicate((w) => w is CheckedPopupMenuItem),
      ),
    );
    await tap('白文');
    await tap('纸样');
    await tap('烟青笺');
    expect(_sheet(tester).page.paper, BodyPaper.yanqing);
    await tap('封面');
    await tap('藏青绫');
    expect(_sheet(tester).page.part, BookPart.cover);
    expect(_sheet(tester).page.cover!.texture, CoverScheme.cangqing);
    await tap('编辑题签');
    await tester.enterText(find.byType(TextFormField).first, '重訂冬夜');
    await tap('应用题签');
    await tap('自动封面');
    expect(_sheet(tester).page.part, BookPart.body);
    expect(_sheet(tester).page.paper, BodyPaper.yanqing);
    await tap('自动封面');
    expect(_sheet(tester).page.part, BookPart.cover);
    await tap('行格');
    expect(_sheet(tester).page.part, BookPart.body);
    await tap('无框无界');
    expect(_sheet(tester).options.frameless, isTrue);
    await tap('实时预览');
    expect(
      tester.getSize(find.byType(InteractiveViewer)).height,
      greaterThan(leaf.height),
    );
    await tap('继续调整');
    await _layoutTap(tester, find.byTooltip('保存为模板…'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 310);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '烟青白文');
    await tap('保存');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(reader.templates['烟青白文']!.paper, BodyPaper.yanqing);
    final loaded = Preferences.fromJson(
      Preferences(templates: reader.templates).toJson(),
    );
    expect(loaded.templates['烟青白文']!.layout.frameless, isTrue);
    expect(reader.templates['烟青白文']!.toJson(), isNot(contains('scheme')));
    expect(reader.page, same(original));
    expect(reader.publication.title, isNull);
    final proof = _sheet(tester);
    await tap('应用');
    await _until(tester, () => !reader.busy);
    expect(reader.options.topMargin, 70);
    expect(reader.options.frameless, isTrue);
    expect(reader.options.fontSize, 29);
    expect(reader.options.punctuation, Punctuation.plain);
    expect(reader.options.toJson(), proof.options.toJson());
    expect(reader.page!.paper, proof.page.paper);
    expect(reader.publication.title, '重訂冬夜');
    expect(reader.publication.style.scheme, CoverScheme.cangqing);
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('详细排版在 360 宽、矮窗和大字下可切组，预览与操作区不溢出', (tester) async {
    final reader = await _details(tester, const Size(360, 700));
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _layoutTap(tester, find.text('行格'));
    await _layoutTap(tester, find.text('刻本行格'));
    expect(_sheet(tester).options.gridRows, 20);
    for (final (size, scale) in [
      (const Size(360, 700), 1.0),
      (const Size(360, 600), 2.0),
      (const Size(390, 360), 1.3),
      (const Size(570, 340), 1.6),
      (const Size(900, 385), 1.6),
      (const Size(1024, 520), 1.5),
    ]) {
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('取消').hitTestable(), findsOneWidget);
      expect(find.textContaining('应用').hitTestable(), findsOneWidget);
      expect(
        tester.getSize(find.byType(InteractiveViewer)).height,
        greaterThan(50),
      );
      final increase = find.byTooltip('增大每行字数');
      if (increase.evaluate().isEmpty) {
        await tester.drag(find.byType(ListView).last, const Offset(0, 320));
        await tester.pumpAndSettle();
      }
      await _layoutTap(tester, increase);
      expect(tester.takeException(), isNull);
    }
    expect(_sheet(tester).options.gridRows, 26);
    await _layoutTap(tester, find.text('取消'));
    expect(reader.options.gridRows, 0);
    await tester.runAsync(reader.shutdown);
  });
}
