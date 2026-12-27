import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moye/src/book.dart';
import 'package:moye/src/reader.dart';

import 'native.dart';
import 'proof_test.dart' show at, button, open;
import 'workspace_test.dart' show openGroup, settleReader;

SourceSpan span(int block, int start, [int length = 3]) => (
  start: (block: block, byte: start),
  end: (block: block, byte: start + length),
);

Future<void> showList(WidgetTester tester, Reader reader) async {
  await openGroup(tester, '书签与批注');
  await tester.tap(find.text('批注'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await settleReader(tester, reader);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('全书评点按原文列出五类朱墨，跳到远处同名原字后仍可就地改批', (tester) async {
    final reader = await open(
      tester,
      const Size(1230, 820),
      manuscript: Manuscript(title: '評本', text: '聽雨${'山水' * 90}\n㓆聽雨夜'),
      columns: 2,
    );
    await showList(tester, reader);
    expect(find.textContaining('本稿还没有评点'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    final target = span(1, 3, 6);
    await tester.runAsync(() async {
      await reader.annotate(
        reader.page!,
        BookAnnotation(
          span(0, 0),
          AnnotationKind.circle,
          AnnotationInk.vermilion,
          '',
        ),
      );
      await reader.locateProof(target.start);
      for (final mark in [
        BookAnnotation(span(1, 0), AnnotationKind.dot, AnnotationInk.black, ''),
        BookAnnotation(
          target,
          AnnotationKind.sideline,
          AnnotationInk.vermilion,
          '',
        ),
        BookAnnotation(
          target,
          AnnotationKind.brow,
          AnnotationInk.black,
          '此处有声',
        ),
        BookAnnotation(
          target,
          AnnotationKind.summary,
          AnnotationInk.vermilion,
          '全篇总评',
        ),
      ]) {
        await reader.annotate(reader.page!, mark);
      }
      await reader.showAnnotations(false);
      await reader.goTo(0);
    });
    await settleReader(tester, reader);
    await showList(tester, reader);
    expect(find.text('全书评点 · 5 条'), findsOneWidget);
    for (final label in ['朱 · 圈', '墨 · 点', '朱 · 旁线', '墨 · 眉批', '朱 · 总评']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('㓆〔聽雨〕夜'), findsNWidgets(3));
    expect(find.text('全篇总评'), findsOneWidget);
    await button(tester, reader, '此处有声');
    expect(reader.page!.index, greaterThan(0));
    expect(reader.proofTarget, target.start);
    expect(reader.page!.annotationsVisible, isFalse);
    await button(tester, reader, '校对与批注');
    final page = reader.page!;
    final glyph = page.glyphs.singleWhere((g) => g.source == target.start);
    await tester.tapAt(at(tester, page, glyph));
    await tester.pumpAndSettle();
    await button(tester, reader, '眉批');
    expect(find.text('此处有声'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '夜雨');
    await button(tester, reader, '确认');
    await showList(tester, reader);
    expect(find.text('夜雨'), findsOneWidget);
    expect(find.text('此处有声'), findsNothing);
    await button(tester, reader, '全篇总评');
    expect(reader.proofTarget, target.start);
    expect(reader.page!.annotationsVisible, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(reader.shutdown);
  });

  testWidgets('窄窗按组读取，隐藏注文保留提示且不跳到相邻经文', (tester) async {
    final reader = await open(
      tester,
      const Size(340, 640),
      manuscript: Manuscript(title: '分層', text: '${'經' * 40}\n注解\n後文'),
    );
    final gloss = span(1, 0);
    await tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        await reader.annotate(
          reader.page!,
          BookAnnotation(
            span(0, 3 * i),
            AnnotationKind.circle,
            AnnotationInk.black,
            '',
          ),
        );
      }
      await reader.setFlow(reader.page!, gloss, (
        start: StartRule.auto,
        layer: ReadingLayer.gloss,
        keepNext: false,
      ));
      await reader.annotate(
        reader.page!,
        BookAnnotation(
          gloss,
          AnnotationKind.summary,
          AnnotationInk.black,
          '注文之评',
        ),
      );
      await reader.setCanonOnly(true);
    });
    await settleReader(tester, reader);
    final original = reader.page;
    await showList(tester, reader);
    expect(find.text('1–40 / 41'), findsOneWidget);
    await tester.tap(find.byTooltip('下一组评点'));
    await settleReader(tester, reader);
    expect(find.text('41–41 / 41'), findsOneWidget);
    await button(tester, reader, '个人夹签');
    expect(find.text('41–41 / 41').hitTestable(), findsNothing);
    await button(tester, reader, '批注');
    expect(find.text('41–41 / 41').hitTestable(), findsOneWidget);
    expect(find.textContaining('原文已隐藏'), findsOneWidget);
    await button(tester, reader, '注文之评');
    expect(reader.page, same(original));
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(find.byTooltip('上一组评点'));
    await settleReader(tester, reader);
    expect(find.text('1–40 / 41'), findsOneWidget);
    await tester.runAsync(() => reader.setCanonOnly(false));
    await settleReader(tester, reader);
    expect(find.text('1–40 / 41'), findsOneWidget);
    await tester.tap(find.byTooltip('下一组评点'));
    await settleReader(tester, reader);
    await button(tester, reader, '注文之评');
    expect(reader.proofTarget, gloss.start);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(reader.shutdown);
  });

  test('单栏段批独占一页，隐藏时跟随末页原字，重开三种批语均可按原文定位', () async {
    final root = await Directory.systemTemp.createTemp('moye-flow-ink-');
    addTearDown(() => root.delete(recursive: true));
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.dispose);
    const text = '柳陰【舊注】。\n末段';
    await reader.openDraft(const Manuscript(title: '評本', text: text));
    await reader.configure(const LayoutOptions(columns: 1));
    await reader.view(BookPart.body);
    final target = span(0, 3);
    final items = {
      AnnotationKind.side: '有神',
      AnnotationKind.inline: '舟行之輕',
      AnnotationKind.paragraph: '轉折',
    };
    for (final entry in items.entries) {
      await reader.annotate(
        reader.page!,
        BookAnnotation(target, entry.key, AnnotationInk.black, entry.value),
      );
    }
    await reader.goTo(1);
    expect(reader.page!.glyphs, isEmpty);
    expect(reader.page!.reservedSource, target.start);
    expect(reader.page!.annotations.glyphs.map((g) => g.text).join(), '轉折');
    await reader.goTo(2);
    await reader.showAnnotations(false);
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.page!.index, 1);
    expect(reader.page!.sourceText, '末段');
    await reader.saveManuscript(Rect.zero, directory: root);
    await reader.openFile(root.listSync().single.path);
    await reader.view(BookPart.body);
    expect(reader.draft!.text, text);
    expect(reader.page!.annotationsVisible, isFalse);
    expect(reader.page!.annotations.glyphs, isEmpty);
    expect(
      reader.page!.glyphs
          .where((g) => g.lane != 'main')
          .map((g) => g.text)
          .join(),
      '【舊注】',
    );
    final opened = reader.book!;
    final list = await reader.annotationList(opened, 0, 10);
    expect(list.items, hasLength(3));
    for (final entry in list.items) {
      final note = entry.annotation;
      expect(note.text, items[note.kind]);
      expect(note.ink, AnnotationInk.black);
      expect(entry.selected, '陰');
      await reader.locateAnnotation(opened, note.range);
      expect(reader.proofTarget, target.start);
    }
    await reader.goTo(1);
    await reader.showAnnotations(true);
    expect(reader.page!.index, 2);
    expect(reader.page!.sourceText, '末段');
    await reader.shutdown();
  });

  test('段批独占面后才排卷尾，隐藏评点和调整卷首后仍在原卷试排', () async {
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    await reader.openDraft(
      const Manuscript(title: '小集', text: '# 卷一\n甲\n# 卷二\n乙'),
    );
    final design = const PrintDesign()
        .set(DesignKey.ending, Ending.bookVolume)
        .set(DesignKey.colophon, Colophon.single);
    await reader.configure(LayoutOptions(columns: 1, design: design));
    await reader.locateProof((block: 3, byte: 0));
    await reader.annotate(
      reader.page!,
      BookAnnotation(
        span(3, 0),
        AnnotationKind.paragraph,
        AnnotationInk.black,
        '轉折',
      ),
    );
    final textPage = reader.page!.index;
    await reader.goTo(textPage + 1);
    expect(reader.page!.annotations.glyphs.map((g) => g.text).join(), '轉折');
    await reader.goTo(textPage + 2);
    expect(reader.page!.insert, '卷尾题');
    await reader.goTo(textPage + 3);
    expect(reader.page!.insert, '卷末牌记');
    expect(reader.canAddRibbon, isFalse);
    await reader.showAnnotations(false);
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.page!.annotationsVisible, isFalse);
    expect(reader.originBlock, 2);
    final trial = await reader.previewLayout();
    addTearDown(trial.dispose);
    await trial.previewVolume(trial.options, tail: true);
    expect(trial.page!.insert, '卷尾题');
    await trial.previewVolume(
      trial.options.copyWith(
        design: design.set(DesignKey.opener, Opener.inner),
      ),
      tail: true,
      plaque: true,
    );
    expect(trial.page!.insert, '卷末牌记');
    expect(trial.originBlock, 2);
    await trial.previewVolume(trial.options, tail: false);
    expect(trial.page!.insert, '卷首内封');
    expect(trial.originBlock, 2);
  });

  test('逐位标在零上的评点，改排十字后只标一处并能从清单定位', () async {
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    await reader.openDraft(const Manuscript(title: '里程', text: '路長10里。'));
    await reader.view(BookPart.body);
    final zero = span(0, 7, 1);
    await reader.annotate(
      reader.page!,
      BookAnnotation(zero, AnnotationKind.circle, AnnotationInk.black, ''),
    );
    await reader.configure(reader.options.withDigits(Digits.han));
    final leaf = reader.page!;
    expect(leaf.glyphs[2].printed, '十');
    expect(leaf.annotations.marks.single.y, leaf.glyphs[2].hitRect.center.dy);
    await reader.locateAnnotation(reader.book!, zero);
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.proofTarget, leaf.glyphs[2].source);
    expect(reader.originAnchor, zero.start);
    expect(reader.page!.originalText(zero), '0');
  });

  test('变长校改后按当前原字取跨页评点，重开、移除与撤销不依赖旧页码', () async {
    final root = await Directory.systemTemp.createTemp('moye-list-');
    addTearDown(() => root.delete(recursive: true));
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.dispose);
    final selected = '聽雨' * 16;
    await reader.openDraft(Manuscript(title: '評本', text: '春$selected秋'));
    await reader.view(BookPart.body);
    final mark = BookAnnotation(
      span(0, 3, utf8.encode(selected).length),
      AnnotationKind.brow,
      AnnotationInk.black,
      '綿綿',
    );
    await reader.annotate(reader.page!, mark);
    final old = reader.book!;
    await reader.replace(reader.page!, span(0, 0), '𠮷㓆春');
    await reader.configure(reader.options.copyWith(columns: 1, gridRows: 10));
    await reader.showAnnotations(false);
    expect(reader.failed, isFalse, reason: reader.message);
    final original = reader.page;
    await reader.locateAnnotation(old, mark.range);
    expect(reader.failed, isTrue);
    expect(reader.page, same(original));
    await reader.saveManuscript(Rect.zero, directory: root);
    await reader.openFile(root.listSync().single.path);
    await reader.view(BookPart.body);
    final opened = reader.book!;
    final entry = (await reader.annotationList(opened, 0, 10)).items.single;
    expect(entry.before, '𠮷㓆春');
    expect(entry.selected, selected);
    expect(entry.after, '秋');
    final range = entry.annotation.range;
    expect(range.start, (block: 0, byte: 10));
    expect(reader.page!.glyphs.last.endByte, lessThan(range.end.byte));
    await reader.goTo(1);
    await reader.locateAnnotation(opened, range);
    expect(reader.proofTarget, range.start);
    expect(reader.page!.index, 0);
    expect(reader.page!.annotationsVisible, isFalse);
    expect(reader.unsavedCount, 0);
    expect(reader.canUndo, isFalse);
    await reader.annotate(
      reader.page!,
      BookAnnotation(span(0, 10), mark.kind, mark.ink, ''),
      remove: true,
    );
    expect((await reader.annotationList(reader.book!, 0, 10)).total, 0);
    await reader.undo();
    final restored = await reader.annotationList(reader.book!, 0, 10);
    expect(restored.items.single.annotation.range, range);
    expect(restored.items.single.annotation.text, mark.text);
    await reader.shutdown();
  });

  test('导入稿切换白文后，单独批过的标点不借相邻字定位', () async {
    final root = await Directory.systemTemp.createTemp('moye-list-txt-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/句读.txt');
    await file.writeAsString('首段\n風，雨');
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.dispose);
    await reader.openFile(file.path);
    expect(reader.draft, isNull);
    await reader.configure(
      const LayoutOptions(punctuation: Punctuation.original),
    );
    await reader.view(BookPart.body);
    final stop = span(1, 3);
    await reader.annotate(
      reader.page!,
      BookAnnotation(stop, AnnotationKind.dot, AnnotationInk.vermilion, ''),
    );
    await reader.configure(
      const LayoutOptions(columns: 1, punctuation: Punctuation.plain),
    );
    await reader.goTo(0);
    final page = reader.page;
    final item = (await reader.annotationList(reader.book!, 0, 1)).items.single;
    expect(item.selected, '，');
    await reader.locateAnnotation(reader.book!, item.annotation.range);
    expect(reader.message, contains('看不到评点原字'));
    expect(reader.page, same(page));
    expect(reader.proofTarget, isNull);
    await reader.shutdown();
  });
}
