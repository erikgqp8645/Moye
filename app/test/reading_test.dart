import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moye/src/book.dart';
import 'package:moye/src/preferences.dart';
import 'package:moye/src/reader.dart';

import 'native.dart';
import 'proof_test.dart' show open;
import 'workspace_test.dart' show openGroup, settleReader;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('本机阅读记录', () {
    late Reader reader;
    late Directory root;
    late Directory records;

    Future<void> start() async {
      reader = Reader(await startNativeEngine());
      await reader.initialize(
        preferencesFile: File.fromUri(
          root.uri.resolve('private/preferences.json'),
        ),
      );
    }

    Future<void> stop() async {
      await reader.shutdown();
      reader.dispose();
    }

    Future<File> write(String path, String text) async {
      final file = File.fromUri(root.uri.resolve(path));
      await file.parent.create(recursive: true);
      return file.writeAsString(text);
    }

    Future<File> save(String directory) async {
      final folder = await Directory.fromUri(root.uri.resolve(directory))
          .create();
      await reader.saveManuscript(Rect.zero, directory: folder);
      expect(reader.failed, isFalse, reason: reader.message);
      return (await folder.list().single) as File;
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('moye-reading-');
      records = Directory.fromUri(root.uri.resolve('private/reading/'));
      await start();
    });
    tearDown(() async {
      await stop();
      await root.delete(recursive: true);
    });

    test('同名稿互不串签，记录活动正文而非邻页、试排、目录或示例；重启按原字重排', () async {
      expect(reader.canUseRibbons, isFalse);
      final text = List.generate(120, (i) => '溪山第$i段㓆。').join('\n');
      final a = await write('甲/选集.txt', text);
      final b = await write('乙/选集.txt', text);
      await reader.openPaths([a.path, b.path]);
      expect(reader.part, BookPart.cover);
      expect(reader.localReading, isTrue, reason: reader.message);
      await reader.configure(const LayoutOptions(columns: 2));
      await reader.goTo(1);
      final spread = (await reader.readSpread())!;
      final other = spread.partner(reader.page!)!;
      expect(reader.activateLeaf(spread, other), isTrue);
      final at = other.glyphs.first.source;
      reader.setPreview(
        pages: PreviewPages.single,
        binding: PreviewBinding.thread,
      );
      reader.setPreview(pages: PreviewPages.double);
      await reader.readSpread();
      expect(reader.page, same(other));
      await reader.addRibbon(other, at, RibbonKind.question, '查底本');
      expect(reader.unsavedCount, 1);
      await reader.select(reader.queue.last);
      expect(reader.ribbons, isEmpty);
      expect(reader.part, BookPart.cover);
      await reader.goTo(6);
      expect(reader.failed, isFalse, reason: reader.message);
      final second = reader.page!.glyphs.first.source;
      await reader.select(reader.queue.first);
      expect(reader.ribbons.single.note, '查底本');
      await reader.configure(
        const LayoutOptions(columns: 5, traditional: false),
      );
      final trial = await reader.previewLayout();
      expect(trial.canUseRibbons, isFalse);
      await trial.goTo(7);
      await trial.shutdown();
      trial.dispose();
      await reader.loadOutline();
      await stop();
      await start();
      await reader.openPaths([a.path, b.path]);
      expect(reader.preview, (
        pages: PreviewPages.double,
        binding: PreviewBinding.thread,
      ));
      expect(reader.part, BookPart.body, reason: reader.message);
      expect(reader.proofTarget, at);
      expect(reader.page!.glyphs.any((g) => g.source == at), isTrue);
      expect(reader.unsavedCount, 0);
      await reader.editRibbon(reader.ribbons.single, RibbonKind.focus, '重点复核');
      await reader.select(reader.queue.last);
      expect(reader.proofTarget, second);
      expect(reader.ribbons, isEmpty);
      await reader.closeEntry(reader.queue.first);
      await reader.openFile(a.path);
      expect(reader.ribbons.single.kind, RibbonKind.focus);
      expect(reader.ribbons.single.note, '重点复核');
      await reader.clearReading();
      await reader.closeEntry(reader.selected!);
      await reader.openFile(a.path);
      expect(reader.part, BookPart.cover);
      await reader.jumpRibbon(reader.ribbons.single);
      expect(reader.proofTarget, at);
      await reader.deleteRibbon(reader.ribbons.single);
      await reader.resetToExample();
      await reader.openFile(a.path);
      expect(reader.ribbons, isEmpty);
      expect(reader.proofTarget, at);
      expect(await a.readAsString(), text);
      await reader.resetToExample();
      await a.writeAsString(text.replaceFirst('溪', '山'));
      await reader.openFile(a.path);
      expect(reader.part, BookPart.cover);
    });

    test('变长查找替换、撤销及意外恢复不混淆原稿夹签、评点和另存副本', () async {
      final file = await write('小集.txt', '元積聽雨。');
      await reader.openFile(file.path);
      final target = (await reader.findText(reader.book!, '聽雨'))!;
      await reader.addRibbon(
        target.page,
        target.hit.range.start,
        RibbonKind.focus,
        '核名',
      );
      expect(reader.unsavedCount, 0);
      await reader.flushRecovery();
      expect(reader.recoveryDrafts, isEmpty);
      await reader.annotate(
        target.page,
        BookAnnotation(
          target.hit.range,
          AnnotationKind.brow,
          AnnotationInk.vermilion,
          '夜雨',
        ),
      );
      Future<void> replace() async {
        final found = (await reader.findText(reader.book!, '元積'))!;
        await reader.replaceMatch(found, '元稹字微之');
        expect(reader.failed, isFalse, reason: reader.message);
      }

      Future<void> check(int byte) async {
        final note = (await reader.annotationList(
          reader.book!,
          0,
          40,
        )).items.single;
        expect(note.annotation.range.start, (block: 0, byte: byte));
        await reader.jumpRibbon(reader.ribbons.single);
        expect(reader.failed, isFalse, reason: reader.message);
        expect(reader.proofTarget, note.annotation.range.start);
      }

      await replace();
      await check(15);
      await reader.undo();
      await check(6);
      await replace();
      await check(15);
      await stop();
      await start();
      expect(await reader.recoverDraft(reader.recoveryDrafts.single), isTrue);
      expect(reader.ribbons, isEmpty);
      expect(reader.localReading, isFalse);
      expect(reader.canUndo, isFalse);
      expect(
        (await reader.annotationList(
          reader.book!,
          0,
          40,
        )).items.single.annotation.range.start.byte,
        15,
      );
      await reader.view(BookPart.body);
      await reader.addRibbon(
        reader.page!,
        reader.ribbonTarget!,
        RibbonKind.proof,
        '恢复稿',
      );
      final copy = await save('另存');
      expect(reader.recoveryDrafts, isEmpty);
      await reader.openFile(file.path);
      expect(reader.ribbons.single.note, '核名');
      await reader.jumpRibbon(reader.ribbons.single);
      expect(reader.proofTarget, (block: 0, byte: 6));
      expect((await reader.annotationList(reader.book!, 0, 40)).total, 0);
      await reader.openFile(copy.path);
      expect(reader.ribbons.single.note, '恢复稿');
    });

    test('变长校改和删栏按 UTF-8 移位，另存的本机记录独立；命中删改不猜邻处', () async {
      await reader.openDraft(Manuscript(title: '长段', text: '㓆${'山' * 280}'));
      await reader.configure(const LayoutOptions(columns: 2));
      final original = await save('原书');
      await reader.resetToExample();
      await reader.openFile(original.path);
      expect(reader.part, BookPart.cover);
      const target = (block: 0, byte: 303);
      await reader.locateProof(target);
      await reader.addRibbon(reader.page!, target, RibbonKind.proof, '不印的私人批记');
      expect(reader.selected!.unsaved, isFalse);
      final mark = reader.ribbons.single;
      await reader.goTo(0);
      await reader.replace(reader.page!, (
        start: (block: 0, byte: 0),
        end: (block: 0, byte: 3),
      ), '新𠀀增');
      expect(reader.failed, isFalse, reason: reader.message);
      await reader.jumpRibbon(mark);
      expect(reader.proofTarget, (block: 0, byte: 310));
      await reader.goTo(0);
      final cut = reader.page!.glyphs.lastWhere((g) => g.column == 0).endByte;
      await reader.remove(0);
      expect(reader.failed, isFalse, reason: reader.message);
      await reader.jumpRibbon(mark);
      final moved = (block: 0, byte: 310 - cut);
      expect(reader.proofTarget, moved, reason: reader.message);
      final copy = await save('校本');
      expect(await copy.readAsString(), isNot(contains(mark.note)));
      await reader.undo();
      await reader.jumpRibbon(mark);
      expect(reader.proofTarget, (block: 0, byte: 310));
      await reader.undo();
      await reader.jumpRibbon(mark);
      expect(reader.proofTarget, target);
      final column = reader.page!.glyphs
          .firstWhere((g) => g.source == target)
          .column;
      await reader.remove(column);
      final current = reader.visiblePage;
      await reader.jumpRibbon(mark);
      expect(reader.failed, isTrue);
      expect(reader.message, contains('无法核实'));
      expect(reader.visiblePage, same(current));
      await reader.restore();
      await reader.jumpRibbon(mark);
      expect(reader.proofTarget, target);
      await reader.resetToExample();
      await reader.openFile(copy.path);
      expect(reader.proofTarget, moved, reason: reader.message);
      await reader.goTo(0);
      await reader.jumpRibbon(reader.ribbons.single);
      expect(reader.proofTarget, moved);
      await reader.clearReading(includeRibbons: true);
      await reader.openFile(original.path);
      expect(reader.ribbons.single.note, mark.note);
      expect(reader.proofTarget, target);
    });

    test('整段删除用打开时的段号辨认重复文字；隐藏段不跳到下一段', () async {
      await reader.openDraft(
        const Manuscript(title: '重文', text: '序\n山川\n山川\n山川\n尾'),
      );
      await reader.view(BookPart.body);
      const at = (block: 2, byte: 0);
      await reader.addRibbon(reader.page!, at, RibbonKind.focus, '');
      final mark = reader.ribbons.single;
      await reader.remove(0);
      await reader.jumpRibbon(mark);
      expect(reader.proofTarget, (block: 1, byte: 0), reason: reader.message);
      await reader.remove(1);
      await reader.jumpRibbon(mark);
      expect(reader.failed, isTrue);
      await reader.restore();
      await reader.setFlow(
        reader.page!,
        (start: at, end: (block: 2, byte: 3)),
        (start: StartRule.auto, layer: ReadingLayer.gloss, keepNext: false),
      );
      await reader.setCanonOnly(true);
      final before = reader.visiblePage;
      await reader.jumpRibbon(mark);
      expect(reader.message, contains('经注疏合读'));
      expect(reader.visiblePage, same(before));
      await reader.setCanonOnly(false);
      await reader.jumpRibbon(mark);
      expect(reader.proofTarget, at);
    });

    test('手编稿删段保存后继续读写，重排拆开夹签摘文仍按原字核实', () async {
      await reader.openDraft(Manuscript(title: '散记', text: '序\n${'㓆' * 180}'));
      await reader.configure(const LayoutOptions(columns: 3));
      await reader.view(BookPart.body);
      await reader.remove(0);
      final copy = await save('散记');
      expect(reader.localReading, isTrue);
      await reader.goTo(1);
      final first = reader.page!.glyphs.where((g) => g.column == 0);
      final at = first.elementAt(first.length - 3).source;
      await reader.locateProof(at);
      await reader.addRibbon(reader.page!, at, RibbonKind.focus, '与原本对照');
      expect(reader.ribbons.single.excerpt, '㓆' * 16);
      final draft = reader.selected!;
      await reader.openFile(copy.path);
      expect(reader.proofTarget, at);
      final saved = reader.selected!;
      await reader.configure(
        const LayoutOptions(columns: 1, traditional: false),
      );
      await reader.goTo(0);
      await reader.jumpRibbon(reader.ribbons.single);
      expect(reader.proofTarget, at, reason: reader.message);
      expect(
        reader.page!.glyphs.where((g) => !g.source.before(at)),
        hasLength(3),
      );
      await reader.select(draft);
      await reader.clearReading(includeRibbons: true);
      await reader.closeEntry(saved);
      await reader.openFile(copy.path);
      expect(reader.ribbons.single.note, '与原本对照');
      expect(reader.proofTarget, at);
    });

    test('上下文不符不跳页，损坏的记录必须明确清除，保版原页不借用正文锚点', () async {
      final file = await write('原稿.txt', '正文起头\n第二段\n末段');
      await reader.openFile(file.path);
      await reader.view(BookPart.body);
      await reader.addRibbon(
        reader.page!,
        reader.ribbonTarget!,
        RibbonKind.focus,
        '核对',
      );
      await reader.resetToExample();
      final record = (await records.list().single) as File;
      final saved = jsonDecode(await record.readAsString()) as Json;
      expect(jsonEncode(saved), isNot(contains(file.path)));
      (saved['last'] as Json)['quote'] = '误';
      ((saved['marks'] as List).single as Json)['quote'] = '误';
      await record.writeAsString(jsonEncode(saved));
      await reader.openFile(file.path);
      expect(reader.part, BookPart.cover);
      expect(reader.message, contains('未能恢复阅读进度'));
      await reader.jumpRibbon(reader.ribbons.single);
      expect(reader.failed, isTrue);
      expect(reader.part, BookPart.cover);
      await reader.resetToExample();
      await record.writeAsString('{');
      await reader.openFile(file.path);
      expect(reader.damagedReading, isTrue);
      await reader.goTo(0);
      expect(await record.readAsString(), '{');
      await reader.clearReading(includeRibbons: true);
      expect(await record.exists(), isFalse);
      final edition = await writeTestEdition(
        File.fromUri(root.uri.resolve('成书.pdf')),
      );
      await reader.openFile(edition.path);
      expect(reader.edition, isNotNull);
      expect(reader.canUseRibbons, isFalse);
    });
  });

  testWidgets('窄窗大字可选择本页段落、编辑、跳转和删除个人夹签', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final reader = await open(
      tester,
      const Size(330, 660),
      manuscript: const Manuscript(title: '手稿', text: '甲段\n乙段'),
    );
    Future<void> tap(String label) async {
      final button = find.text(label).last;
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await settleReader(tester, reader);
    }

    await tester.tap(find.byTooltip('添加夹签'));
    await tester.pumpAndSettle();
    await tap('本页段落 · 甲段');
    await tap('乙段');
    await tap('存疑');
    await tester.enterText(find.byType(TextField), '核字');
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('保存')).dy, lessThan(380));
    await tap('保存');
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(reader.ribbons.single.excerpt, '乙段');
    await openGroup(tester, '书签与批注');
    await tap('编辑');
    await tap('重点');
    await tester.enterText(find.byType(TextField), '查原书');
    await tap('保存');
    expect(find.text('重点 · 乙段'), findsOneWidget);
    expect(reader.ribbons.single.note, '查原书');
    await tap('跳转');
    expect(reader.proofTarget, (block: 1, byte: 0));
    expect(find.byType(Dialog), findsNothing);
    await openGroup(tester, '书签与批注');
    await tap('删除');
    await tap('确认');
    expect(reader.ribbons, isEmpty);
    await tap('添加夹签');
    await tap('取消');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(reader.shutdown);
  });
}
