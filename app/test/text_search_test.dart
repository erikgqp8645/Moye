import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moye/main.dart';
import 'package:moye/src/book.dart';
import 'package:moye/src/reader.dart';
import 'package:moye/src/search_dialog.dart';
import 'package:moye/src/text_search.dart';

import 'native.dart';
import 'proof_test.dart' show at, button, open;
import 'workspace_test.dart' show openPageActions, settleReader;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('查找从菜单、⌘F 和 Ctrl+F 直达，结束选栏和选字，不抢改字输入框', (tester) async {
    final reader = await open(
      tester,
      const Size(1140, 800),
      manuscript: const Manuscript(title: '小集', text: '元稹。春日。'),
    );
    Future<void> key(LogicalKeyboardKey modifier) async {
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      await settleReader(tester, reader);
    }

    Future<void> close() async {
      expect(find.text('查找原文'), findsOneWidget);
      await tester.tap(find.byTooltip('返回书页'));
      await settleReader(tester, reader);
    }

    await openPageActions(tester);
    await button(tester, reader, '选列删除');
    expect(find.text('取消选列'), findsOneWidget);
    await key(LogicalKeyboardKey.metaLeft);
    expect(find.text('取消选列'), findsNothing);
    await close();
    await button(tester, reader, '校对与批注');
    await tester.tapAt(at(tester, reader.page!, reader.page!.glyphs.first));
    await tester.pumpAndSettle();
    await button(tester, reader, '改字');
    await tester.enterText(find.byType(TextField), '未提交');
    await key(LogicalKeyboardKey.controlLeft);
    expect(find.text('查找原文'), findsNothing);
    expect(find.text('未提交'), findsOneWidget);
    await button(tester, reader, '取消');
    await key(LogicalKeyboardKey.controlLeft);
    await close();
    expect(find.text('完成校对'), findsNothing);
    tester.view.physicalSize = const Size(390, 780);
    await settleReader(tester, reader);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await button(tester, reader, '查找与替换');
    await tester.enterText(find.byType(TextField).first, '春日');
    await tester.pump();
    await button(tester, reader, '下一处');
    await close();
    expect(reader.proofTarget, (block: 0, byte: 9));
    expect(reader.draft!.text, '元稹。春日。');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(reader.shutdown);
  });

  test('全稿按原字查找超过对勘容量的书，不排中间页，换宽字素仍用原字节定位', () async {
    final engine = await startNativeEngine();
    addTearDown(engine.shutdown);
    final opened = await engine.open(
      Manuscript(title: '長卷', text: '${'山' * 1400000}\n㓆髙峯神\u{e0100}。'),
      const LayoutOptions(),
    );
    final initial = await engine.progress(opened.session);
    expect(await engine.findText(opened.session, '𠗣高峰神'), isNull);
    final hit = (await engine.findText(
      opened.session,
      '𠗣高峰神',
      scripts: true,
      variants: true,
    ))!;
    expect(hit.text, '㓆髙峯神\u{e0100}');
    expect(hit.range, (start: (block: 1, byte: 0), end: (block: 1, byte: 16)));
    expect(hit.after, '。');
    expect(await engine.progress(opened.session), initial);
    expect(
      await engine.findText(opened.session, '神', from: hit.range.end),
      isNull,
    );
    await expectLater(
      engine.findText(opened.session, '  '),
      throwsA(isA<MoyeError>().having((e) => e.code, 'code', 'invalid_query')),
    );
  });

  test('未排末卷同名、跨页短语与白文原字可改一处，重排后旧定位及切稿拒绝套改', () async {
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    final dir = await Directory.systemTemp.createTemp('moye-find-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File.fromUri(dir.uri.resolve('山水.txt'));
    final raw = '${'山' * 609}元積川。元積，东风。';
    await file.writeAsString(raw);
    await reader.openFile(file.path);
    await reader.configure(
      const LayoutOptions(
        columns: 1,
        gridRows: 10,
        smart: false,
        punctuation: Punctuation.plain,
      ),
    );
    await reader.saveManuscript(Rect.zero, directory: dir);
    expect(reader.failed, isFalse, reason: reader.message);
    final opened = reader.book!;
    expect(reader.progress.total, isNull);
    final first = (await reader.findText(opened, '元積'))!;
    expect(first.page.index, greaterThan(50));
    expect(first.page.glyphs.last.text, '元');
    expect(reader.proofTarget, first.hit.range.start);
    expect(first.issue, isNull);
    expect(reader.selected!.unsaved, isFalse);
    await reader.replaceMatch(first, '元稹字微之');
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.selected!.unsaved, isTrue);
    expect(() => reader.replaceMatch(first, '甲'), throwsA(staleSearch));
    final next = (await reader.findText(
      reader.book!,
      '元積，东风',
      from: reader.book!.undoCorrection!.range.end,
    ))!;
    expect(next.printed, '元積東風');
    expect(next.hit.before, endsWith('元稹字微之川。'));
    await reader.replaceMatch(next, '元稹，春风');
    expect(reader.failed, isFalse, reason: reader.message);
    expect(await reader.findText(reader.book!, '元積'), isNull);
    await reader.undo();
    await reader.undo();
    expect(reader.selected!.unsaved, isFalse);
    final last = (await reader.findText(reader.book!, '元積', backwards: true))!;
    expect(last.hit.before, endsWith('元積川。'));
    final previous = (await reader.findText(
      reader.book!,
      '元積',
      backwards: true,
      from: last.hit.range.start,
    ))!;
    expect(previous.hit.range, first.hit.range);
    await reader.openDraft(const Manuscript(title: '另一稿', text: '元積'));
    expect(() => reader.replaceMatch(previous, '甲'), throwsA(staleSearch));
    expect(reader.draft!.text, '元積');
    expect(await file.readAsString(), raw);
  });

  test('带图书稿命中正文而非图版，隐藏注文不跳邻段，注号与隐藏结构只读', () async {
    final reader = Reader(await startNativeEngine());
    addTearDown(reader.shutdown);
    await reader.openDraft(
      const Manuscript(title: '校注', text: '甲[1]。【水流】\n[1] 釋文。\n末卷'),
    );
    await reader.configure(const LayoutOptions(punctuation: Punctuation.plain));
    for (final query in ['[1]', '【水', '。']) {
      final hit = (await reader.findText(reader.book!, query))!;
      expect(hit.issue, isNotNull, reason: query);
      expect(() => reader.replaceMatch(hit, '誤'), throwsA(isA<MoyeError>()));
    }
    expect(reader.canUndo, isFalse);
    final note = (await reader.findText(reader.book!, '釋文'))!;
    await reader.setFlow(note.page, note.hit.range, (
      start: StartRule.auto,
      layer: ReadingLayer.gloss,
      keepNext: false,
    ));
    await reader.setCanonOnly(true);
    expect(await reader.findText(reader.book!, '釋文'), isNull);
    final end = (await reader.findText(reader.book!, '末卷'))!;
    final image = await rootBundle.load('assets/papers/xuan.png');
    await reader.setPlate(
      end.page,
      end.hit.range,
      columns: 0,
      caption: '舆图',
      image: Uint8List.sublistView(image),
    );
    expect(reader.failed, isFalse, reason: reader.message);
    final found = (await reader.findText(reader.book!, '末卷'))!;
    expect(reader.page!.standalonePlate, isFalse);
    expect(found.page.index, greaterThan(0));
    expect(reader.proofTarget, found.hit.range.start);
    await reader.setCanonOnly(false);
    expect(await reader.findText(reader.book!, '釋文'), isNotNull);
  });

  testWidgets('窄窗简繁与异体单独开启，确认前不改，替换后续查并撤销', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    late Reader reader;
    const original = '讀髙峯漢。再讀髙峯漢。';
    await tester.runAsync(() async {
      reader = Reader(await startNativeEngine());
      await reader.openDraft(const Manuscript(title: '試', text: original));
    });
    addTearDown(reader.dispose);
    await tester.pumpWidget(
      MoyeApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openTextSearch(context, reader),
              child: const Text('查稿'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).hitTestable());
      await settleReader(tester, reader);
    }

    await tap('查稿');
    await tester.enterText(find.byType(TextField).first, '高峰汉');
    await tester.pump();
    await tap('下一处');
    expect(find.text('未找到匹配原文。'), findsOneWidget);
    await tap('简繁通查');
    await tap('下一处');
    expect(find.text('未找到匹配原文。'), findsOneWidget);
    await tap('含异体');
    await tap('下一处');
    expect(reader.proofTarget, (block: 0, byte: 3));
    expect(find.text(original, findRichText: true), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '高峰汉集');
    await tester.pump();
    await tap('替换此处');
    await tap('取消');
    expect(reader.draft!.text, original);
    await tap('替换此处');
    await tap('确认替换');
    expect(reader.draft!.text, '讀高峰汉集。再讀髙峯漢。');
    expect(reader.proofTarget, (block: 0, byte: 24));
    await tap('撤销替换');
    expect(reader.draft!.text, original);
    expect(reader.proofTarget, (block: 0, byte: 3));
    await tester.tap(find.byTooltip('返回书页'));
    await tester.pumpAndSettle();
    expect(reader.proofTarget, (block: 0, byte: 3));
  });
}
