import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moye/src/book.dart';
import 'package:moye/src/proofreading.dart';
import 'package:moye/src/reader.dart';
import 'package:moye/src/text_search.dart';

import 'native.dart';
import 'proof_test.dart' show open;
import 'workspace_test.dart' show openGroup, settleReader;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('白文疑点按原字单处改成纵中横，夹批跟随改字与撤销，不混入底本夹注', () async {
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    const original = '乾隆2S年，，重刊【舊注】。乾隆2S年。';
    await reader.openDraft(const Manuscript(title: '校本', text: original));
    await reader.configure(
      const LayoutOptions(
        traditional: false,
        punctuation: Punctuation.plain,
        typesetting: Typesetting(digits: Digits.horizontal),
      ),
    );
    await reader.view(BookPart.body);
    final first = (await reader.proofread(reader.book!)).items.first;
    expect(first.hit.text, 'S');
    await reader.annotate(
      reader.page!,
      BookAnnotation(
        first.hit.range,
        AnnotationKind.inline,
        AnnotationInk.black,
        '待校',
      ),
    );
    expect(reader.failed, isFalse, reason: reader.message);
    final opened = reader.book!;
    final issues = (await reader.proofread(opened)).items;
    expect(issues.map((item) => item.hit.text), ['S', '，，', 'S']);
    final hit = await reader.locateSuspect(opened, issues.first);
    await reader.replaceMatch(hit, '5');
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.draft!.text, original.replaceFirst('S', '5'));
    final page = reader.page!;
    final pair = page.glyphs
        .where((g) => g.figure == Digits.horizontal)
        .toList();
    expect(pair.map((g) => g.text).join(), '25');
    expect(pair.first.y, pair.last.y);
    expect(reader.proofTarget, pair.last.source);
    expect(page.annotations.glyphs.map((g) => g.text).join(), '待校');
    expect(page.annotations.glyphs.first.y, greaterThan(pair.last.y));
    expect(
      page.glyphs.where((g) => g.lane != 'main').map((g) => g.text).join(),
      '【舊注】',
    );
    final remaining = (await reader.proofread(reader.book!)).items;
    expect(remaining.map((item) => item.hit.text), ['，，', 'S']);
    final hidden = await reader.locateSuspect(reader.book!, remaining.first);
    expect(hidden.printed, isEmpty);
    expect(reader.proofTarget, hidden.hit.range.start);
    await reader.showAnnotations(false);
    expect(reader.page!.annotations.glyphs, isEmpty);
    final comment = (await reader.annotationList(
      reader.book!,
      0,
      40,
    )).items.single;
    expect(comment.selected, '5');
    await reader.locateAnnotation(reader.book!, comment.annotation.range);
    expect(reader.proofTarget, pair.last.source);
    await reader.showAnnotations(true);
    await reader.undo();
    expect(reader.draft!.text, original);
    expect(reader.page!.annotations.glyphs.map((g) => g.text).join(), '待校');
    expect(
      (await reader.annotationList(reader.book!, 0, 40)).items.single.selected,
      'S',
    );
  });

  test('白文仍以原字校改一处，远页按需定位；重排、校改、换稿都拒绝旧锚点', () async {
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    final dir = await Directory.systemTemp.createTemp('moye-proofread-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File.fromUri(dir.uri.resolve('小集.txt'));
    final raw = '${'山' * 1000}㓆雨,風來。雨,風來。';
    await file.writeAsString(raw);
    await reader.openFile(file.path);
    await reader.configure(
      const LayoutOptions(
        punctuation: Punctuation.plain,
        columns: 1,
        gridRows: 10,
        smart: false,
      ),
    );
    final opened = reader.book!;
    final before = reader.progress;
    final batch = await reader.proofread(opened);
    expect(reader.progress, before);
    expect(batch.items, hasLength(2));
    expect(batch.items.first.page, isNull);
    final first = await reader.locateSuspect(opened, batch.items.first);
    expect(first.page.index, greaterThan(50));
    expect(first.printed, isEmpty);
    expect(first.issue, isNull);
    expect(reader.proofTarget, first.hit.range.start);
    await reader.replaceMatch(first, '，');
    expect(reader.failed, isFalse, reason: reader.message);
    expect((await reader.proofread(reader.book!)).items, hasLength(1));
    await reader.undo();
    final beforeReflow = reader.book!;
    final restored = await reader.locateSuspect(
      beforeReflow,
      (await reader.proofread(beforeReflow)).items.first,
    );
    await reader.configure(const LayoutOptions(columns: 10));
    expect(() => reader.replaceMatch(restored, '，'), throwsA(staleSearch));
    await expectLater(reader.proofread(beforeReflow), throwsA(staleSearch));
    final active = reader.book!;
    final other = (await reader.proofread(active)).items.last;
    final second = await reader.locateSuspect(active, other);
    await reader.replaceMatch(second, '，');
    expect(reader.failed, isFalse, reason: reader.message);
    expect(
      (await reader.proofread(reader.book!)).items.single.hit.range,
      first.hit.range,
    );
    await expectLater(
      reader.locateSuspect(active, other),
      throwsA(staleSearch),
    );
    await reader.undo();
    expect((await reader.proofread(reader.book!)).items, hasLength(2));
    expect(await file.readAsString(), raw);
    final old = reader.book!;
    await reader.openDraft(const Manuscript(title: '同文', text: '雨,風來。'));
    await expectLater(reader.proofread(old), throwsA(staleSearch));
    final edition = await writeTestEdition(
      File.fromUri(dir.uri.resolve('成书.pdf')),
    );
    await reader.openFile(edition.path);
    await expectLater(
      reader.proofread(reader.book!),
      throwsA(isA<MoyeError>()),
    );
  });

  for (final size in [const Size(1200, 850), const Size(375, 760)]) {
    testWidgets('校勘工具逐处筛选、忽略、核对并确认，可撤销和重查 $size', (tester) async {
      const original = '春雨,見山。舟行，，雨復作。乾隆2S年。眉批云：「此處當作溪。';
      final reader = await open(
        tester,
        size,
        manuscript: const Manuscript(title: '小記', text: original),
      );
      Future<void> tap(String text) async {
        final target = find.text(text).hitTestable();
        if (target.evaluate().isEmpty) {
          await tester.ensureVisible(find.text(text).last);
          await tester.pumpAndSettle();
        }
        await tester.tap(target.last);
        await settleReader(tester, reader);
      }

      await openGroup(tester, '校勘工具');
      await tap('符号与数字检查…');
      expect(find.text('4 处待确认'), findsOneWidget);
      expect(reader.proofTarget, (block: 0, byte: 6));
      await tap('忽略');
      expect(find.text('3 处待确认'), findsOneWidget);
      await tap('仅看待确认');
      expect(find.text('已忽略'), findsOneWidget);
      await tap('仅看待确认');
      await tap('下一处');
      expect(find.text('字母 S 可能是数字 5，请核对底本。'), findsOneWidget);
      if (size.width < 900) {
        await tap('查看正文');
        await tap('返回符号与数字检查');
      }
      final suggestion = find.descendant(
        of: find.byType(ProofreadingPanel),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(suggestion).controller!.text, '5');
      await tester.enterText(suggestion, '6');
      await tester.pump();
      if (size.width < 900) {
        tester.view.viewInsets = const FakeViewPadding(bottom: 310);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(suggestion).controller!.text, '6');
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
      }
      await tap('确认修正');
      await tap('取消');
      expect(reader.draft!.text, original);
      expect(reader.canUndo, isFalse);
      await tap('确认修正');
      await tap('只改本处');
      expect(reader.draft!.text, original.replaceFirst('S', '6'));
      expect(find.text('2 处待确认'), findsOneWidget);
      await tap('撤销修正');
      expect(reader.draft!.text, original);
      expect(find.text('3 处待确认'), findsOneWidget);
      await tap('重新检查');
      expect(find.text('4 处待确认'), findsOneWidget);
      await tap('全部类型');
      await tap('重复标点');
      expect(
        find.descendant(
          of: find.byType(ProofreadingPanel),
          matching: find.text('1 / 1'),
        ),
        findsOneWidget,
      );
      await tap('确认修正');
      await tap('只改本处');
      expect(reader.draft!.text, original.replaceFirst('，，', '，'));
      expect(find.text('当前筛选下没有疑点。'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(reader.shutdown);
    });
  }
}
