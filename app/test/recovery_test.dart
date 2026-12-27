import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moye/main.dart';
import 'package:moye/src/book.dart';
import 'package:moye/src/engine.dart';
import 'package:moye/src/example.dart';
import 'package:moye/src/fonts.dart';
import 'package:moye/src/reader.dart';
import 'package:moye/src/recovery_dialog.dart';
import 'package:moye/src/workspace.dart';

import 'native.dart';
import 'workspace_test.dart' show openGroup, settleReader;

// Delay only the first automatic write receipt, not the interactive bridge.
class _HeldSave extends Fake implements Engine {
  _HeldSave(this.native);
  final Engine native;
  final published = Completer<void>();
  final release = Completer<void>();
  final manual = Completer<void>();
  int writes = 0;

  @override
  Future<OpenBook> open(Manuscript draft, LayoutOptions options) =>
      native.open(draft, options);

  @override
  Future<PageResult> page(
    int session,
    int index, {
    BookPart part = BookPart.body,
    BookOptions book = const BookOptions(),
    bool deferTargets = true,
  }) => native.page(
    session,
    index,
    part: part,
    book: book,
    deferTargets: deferTargets,
  );

  @override
  Future<void> saveManuscript(
    int session,
    String path,
    BookOptions book, {
    Manuscript? draft,
    List<SourceSpan>? suspectColumns,
    String? collationNotes,
  }) async {
    await native.saveManuscript(
      session,
      path,
      book,
      draft: draft,
      suspectColumns: suspectColumns,
      collationNotes: collationNotes,
    );
    if (!File(path).parent.uri.pathSegments.contains('.recovery')) {
      manual.complete();
    } else if (++writes == 1) {
      published.complete();
      await release.future;
    }
  }

  @override
  Future<void> close(int session) => native.close(session);

  @override
  Future<void> shutdown() => native.shutdown();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory store;
  late File preferences;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('moye-recovery-');
    preferences = File.fromUri(root.uri.resolve('private/preferences.json'));
    store = Directory.fromUri(preferences.parent.uri.resolve('.recovery'));
    addTearDown(() => root.delete(recursive: true));
  });

  Future<Reader> start([Engine? engine]) async {
    final reader = Reader(engine ?? await startNativeEngine());
    addTearDown(() async {
      await reader.shutdown();
      reader.dispose();
    });
    await reader.initialize(preferencesFile: preferences);
    return reader;
  }

  Future<List<File>> snapshots() async {
    if (!await store.exists()) return [];
    final files = await store
        .list()
        .where((f) => f.path.endsWith('.moye'))
        .cast<File>()
        .toList();
    return files..sort((a, b) => a.path.compareTo(b.path));
  }

  const first = (start: (block: 0, byte: 0), end: (block: 0, byte: 3));
  const draft = Manuscript(title: '同名', text: '甲乙\n下段');
  const revised = Manuscript(title: '同名', text: '丙丁');

  test('手编稿校改、评点、行款、图版和题签从真实书稿恢复，未保存提示与另存独立', () async {
    final engine = await startNativeEngine();
    final reader = await start(engine);
    expect(reader.autoSaveEnabled, isTrue);
    await reader.openDraft(draft, collationNotes: '甲，旧作元。');
    await reader.view(BookPart.body);
    await reader.replace(reader.page!, first, '元');
    await reader.annotate(
      reader.page!,
      const BookAnnotation(
        first,
        AnnotationKind.brow,
        AnnotationInk.black,
        '校',
      ),
    );
    const flow = (
      start: StartRule.auto,
      layer: ReadingLayer.canon,
      keepNext: false,
    );
    await reader.setFlow(reader.page!, first, flow);
    await reader.setPlate(
      reader.page!,
      first,
      columns: 2,
      caption: '卷首',
      image: Uint8List.sublistView(
        await rootBundle.load('assets/papers/xuan.png'),
      ),
    );
    await reader.configure(reader.options.copyWith(columns: 7));
    await reader.setSlip(title: '重校本', author: '');
    await reader.flushRecovery();
    expect(reader.unsavedCount, 1);
    expect(reader.canUndo, isTrue);
    expect(await snapshots(), isNotEmpty);
    // Lose the in-memory sessions without asking Reader to save on shutdown.
    await engine.shutdown();

    final next = await start();
    expect(next.queue, isEmpty);
    final item = next.recoveryDrafts.single;
    expect(await next.recoverDraft(item), isTrue, reason: next.message);
    expect(next.selected!.path, isNull);
    expect(next.draft!.text, '元乙\n下段');
    expect(next.collationNotes, '甲，旧作元。');
    expect(next.options.columns, 7);
    expect(next.publication.title, '重校本');
    expect(next.page!.plates.single.spec.caption, '卷首');
    expect(next.page!.annotations.glyphs.single.text, '校');
    expect(next.canUndo, isFalse);
    await next.view(BookPart.body);
    expect((await next.flowChoice(next.page!, first)).choice, flow);
    await next.replace(next.page!, first, '乙');
    await next.undo();
    expect(next.unsavedCount, 1);
    expect(await next.recoverDraft(item), isFalse);
    await next.saveManuscript(Rect.zero, directory: root);
    expect(next.unsavedCount, 0);
    expect(await snapshots(), isEmpty);
    expect(await root.list().where((f) => f.path.endsWith('.moye')).length, 1);
  });

  test('同名稿各自保存；全文重编继承草稿，明确放弃只清除本次打开的一份', () async {
    final reader = await start();
    await reader.openDraft(draft);
    await reader.flushRecovery();
    final a = reader.recoveryDrafts.single.number;
    await reader.openDraft(revised, replace: true);
    await reader.openDraft(draft);
    await reader.shutdown();
    final next = await start();
    expect(next.recoveryDrafts, hasLength(2));
    final older = next.recoveryDrafts.singleWhere((item) => item.number == a);
    expect(await next.recoverDraft(older), isTrue);
    expect(next.draft!.text, revised.text);
    expect(next.queue, hasLength(1));
    expect(await next.discardRecoveryOnExit(), isTrue);
    await next.shutdown();
    final last = await start();
    expect(await last.recoverDraft(last.recoveryDrafts.single), isTrue);
    expect(last.draft!.text, draft.text);
    await last.closeEntry(last.selected!);
    expect(await snapshots(), isEmpty);
  });

  test('导入后无修改不存，撤销清理；版式和改字可恢复，导出和手存失败不清稿', () async {
    final file = await File.fromUri(root.uri.resolve('原件.txt'))
        .writeAsString('甲乙。');
    final reader = await start();
    await reader.openFile(file.path);
    await reader.view(BookPart.body);
    await reader.flushRecovery();
    expect(await snapshots(), isEmpty);
    await reader.replace(reader.page!, first, '丙');
    await reader.flushRecovery();
    expect(await snapshots(), hasLength(1));
    await reader.undo();
    await reader.flushRecovery();
    expect(await snapshots(), isEmpty);
    await reader.configure(reader.options.copyWith(columns: 6));
    await reader.flushRecovery();
    expect(await snapshots(), hasLength(1));
    await reader.replace(reader.page!, first, '丁');
    await reader.chooseOutput(root);
    await reader.export(await BookFonts.load(), BookFormat.html, Rect.zero);
    expect(reader.failed, isFalse, reason: reader.message);
    expect(reader.unsavedCount, 1);
    expect(await snapshots(), hasLength(2));
    await reader.saveManuscript(
      Rect.zero,
      directory: Directory.fromUri(root.uri.resolve('none/')),
    );
    expect(reader.failed, isTrue);
    expect(reader.unsavedCount, 1);
    await reader.shutdown();
    await file.rename('${file.path}.moved');
    final next = await start();
    expect(await next.recoverDraft(next.recoveryDrafts.single), isTrue);
    expect(next.draft, isNull);
    expect(next.page!.sourceText, startsWith('丁乙'));
    expect(next.options.columns, 6);
    expect(next.unsavedCount, 1);
    expect(await File('${file.path}.moved').readAsString(), '甲乙。');
    await next.resetToExample();
    expect(await snapshots(), isEmpty);
  });

  test('草稿目录写入失败仍保留上次快照；损坏回退，回退后再写仍保留有效旧版', () async {
    final reader = await start();
    await reader.openDraft(draft);
    await reader.flushRecovery();
    final saved = (await snapshots()).single;
    final original = await saved.readAsBytes();
    await reader.openDraft(revised, replace: true);
    final moved = await store.rename('${store.path}-held');
    final obstacle = await File(store.path).writeAsString('不能写入');
    await reader.flushRecovery();
    expect(reader.message, contains('自动保存'));
    expect(reader.recoveryWarning, contains('失败'));
    expect(reader.unsavedCount, 1);
    await obstacle.delete();
    await moved.rename(store.path);
    expect(await saved.readAsBytes(), original);
    await reader.flushRecovery();
    expect(reader.recoveryWarning, isNull);
    await reader.shutdown();
    expect(await snapshots(), hasLength(2));
    await (await snapshots()).last.writeAsString('损坏');
    final next = await start();
    expect(await next.recoverDraft(next.recoveryDrafts.single), isTrue);
    expect(next.message, contains('已恢复上一份'));
    expect(next.draft!.text, draft.text);
    await next.openDraft(revised, replace: true);
    await next.shutdown();
    expect(await snapshots(), hasLength(2));
    expect(await saved.readAsBytes(), original);
    for (final file in await snapshots()) {
      await file.writeAsString('损坏');
    }
    final last = await start();
    await last.openDraft(draft);
    final active = last.selected;
    final item = last.recoveryDrafts.single;
    expect(await last.recoverDraft(item), isFalse);
    expect(last.failed, isTrue);
    expect(last.selected, same(active));
    expect(await snapshots(), hasLength(2));
    expect(await last.clearRecoveryDraft(item), isTrue);
    expect(await snapshots(), isEmpty);
  });

  test('清理失败应阻止放弃退出，修复后可再清理，不删除无关文件', () async {
    final reader = await start();
    await reader.openDraft(draft);
    await reader.flushRecovery();
    final saved = (await snapshots()).single;
    final other = await saved.rename('${saved.path}.other');
    final obstruction = await Directory(saved.path).create();
    expect(await reader.discardRecoveryOnExit(), isFalse);
    expect(reader.message, contains('清除本机草稿失败'));
    expect(reader.unsavedCount, 1);
    await obstruction.delete();
    await other.copy(saved.path);
    expect(await reader.discardRecoveryOnExit(), isTrue);
    await reader.shutdown();
    expect(await snapshots(), isEmpty);
    expect(await other.exists(), isTrue);
  });

  test('示例、试排、保版不存；关闭开关跨启动保留已有草稿，重新开启才保存当前修改', () async {
    final reader = await start();
    await reader.configure(reader.options.copyWith(columns: 8));
    await reader.openDraft(example);
    final trial = await reader.previewLayout();
    await trial.configure(trial.options.copyWith(columns: 7));
    await trial.shutdown();
    final edition = await writeTestEdition(
      File.fromUri(root.uri.resolve('原版.pdf')),
    );
    await reader.openFile(edition.path);
    expect(reader.edition, isNotNull);
    await reader.setSlip(title: '重印', author: null);
    await reader.flushRecovery();
    expect(await snapshots(), isEmpty);
    await reader.openDraft(draft);
    await reader.flushRecovery();
    expect(await reader.setAutoSaveEnabled(false), isTrue);
    await reader.openDraft(revised);
    await reader.shutdown();
    final next = await start();
    expect(next.autoSaveEnabled, isFalse);
    final item = next.recoveryDrafts.single;
    await next.openDraft(revised);
    await next.flushRecovery();
    expect(await snapshots(), hasLength(1));
    expect(await next.clearRecoveryDraft(item), isTrue);
    expect(await next.setAutoSaveEnabled(true), isTrue);
    await next.shutdown();
    final last = await start();
    expect(last.autoSaveEnabled, isTrue);
    expect(await last.recoverDraft(last.recoveryDrafts.single), isTrue);
    expect(last.draft!.text, revised.text);
  });

  for (final action in ['手存', '移除', '放弃退出']) {
    test('延迟的自动保存回执不会在$action后留下旧稿', () async {
      final gate = _HeldSave(await startNativeEngine());
      final reader = await start(gate);
      addTearDown(() {
        if (!gate.release.isCompleted) gate.release.complete();
      });
      await reader.openDraft(draft);
      final writing = reader.flushRecovery();
      await gate.published.future.timeout(const Duration(seconds: 5));
      final entry = reader.selected!;
      if (action == '移除') await reader.openDraft(example);
      final ending = switch (action) {
        '手存' => reader.saveManuscript(Rect.zero, directory: root),
        '移除' => reader.closeEntry(entry),
        _ => reader.discardRecoveryOnExit(),
      };
      if (action == '手存') {
        await gate.manual.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(Duration.zero);
      }
      expect(reader.busy, isTrue);
      gate.release.complete();
      await writing;
      await ending;
      expect(reader.failed, isFalse, reason: reader.message);
      await reader.shutdown();
      expect(await snapshots(), isEmpty);
      expect((await start()).recoveryDrafts, isEmpty);
    });
  }

  test('连续重编防抖；上一写入未返回时切稿，后续写入串行且不漏稿', () async {
    final gate = _HeldSave(await startNativeEngine());
    final reader = await start(gate);
    addTearDown(() {
      if (!gate.release.isCompleted) gate.release.complete();
    });
    await reader.openDraft(draft);
    await reader.openDraft(revised, replace: true);
    expect(gate.writes, 0);
    await gate.published.future.timeout(const Duration(seconds: 6));
    await reader.openDraft(draft, replace: true);
    await reader.openDraft(revised);
    final flushing = reader.flushRecovery();
    expect(gate.writes, 1);
    gate.release.complete();
    await flushing;
    expect(gate.writes, 3);
    await reader.flushRecovery();
    expect(gate.writes, 3);
    final next = await start();
    for (final item in next.recoveryDrafts) {
      expect(await next.recoverDraft(item), isTrue);
    }
    expect(
      next.queue.map((e) => e.draft!.text),
      unorderedEquals([draft.text, revised.text]),
    );
  });

  testWidgets('真实菜单可恢复手编稿，全文重编仍确认，放弃退出才清除本次草稿', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1150, 780);
    addTearDown(tester.view.reset);
    late Reader reader;
    late BookFonts fonts;
    await tester.runAsync(() async {
      fonts = await BookFonts.load();
      final previous = await start();
      await previous.openDraft(draft);
      await previous.shutdown();
      final engine = await startNativeEngine();
      addTearDown(engine.shutdown);
      reader = Reader(engine);
      await reader.initialize(preferencesFile: preferences);
    });
    await tester.pumpWidget(
      MoyeApp(
        home: Workspace(reader: reader, fonts: fonts),
      ),
    );
    await settleReader(tester, reader);
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await settleReader(tester, reader);
    }

    await openGroup(tester, '设置与帮助');
    await tap('自动保存设置');
    expect(find.text('在本机自动保存'), findsOneWidget);
    await tap('关闭');
    tester.view.physicalSize = const Size(360, 660);
    await settleReader(tester, reader);
    await openGroup(tester, '文稿管理');
    await tap('恢复草稿');
    await tap('恢复');
    expect(reader.selected!.path, isNull);
    expect(reader.draft!.text, draft.text);
    await openGroup(tester, '文稿管理');
    await tap('编辑文稿');
    expect(find.text('重新编辑全文？'), findsOneWidget);
    await tap('取消');
    final context = tester.element(find.byType(Workspace));
    final firstExit = Workspace.confirmExit(context, reader);
    await tester.pumpAndSettle();
    await tap('返回工作台');
    expect(await firstExit, isFalse);
    expect(reader.recoveryDrafts, hasLength(1));
    final nextExit = Workspace.confirmExit(context, reader);
    await tester.pumpAndSettle();
    await tap('放弃修改并退出');
    expect(await nextExit, isTrue);
    expect(reader.recoveryDrafts, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    reader.dispose();
    await tester.pump();
  });

  testWidgets('窄窗启动可稍后、取消清除、选择恢复；正常保存后不再弹出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(340, 590);
    addTearDown(tester.view.reset);
    late Reader reader;
    await tester.runAsync(() async {
      final previous = await start();
      await previous.openDraft(draft);
      await previous.shutdown();
      reader = await start();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showRecoveryDialog(context, reader, startup: true),
              child: const Text('启动'),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settleReader(tester, reader);
    }

    await tap('启动');
    expect(find.textContaining('未加密'), findsOneWidget);
    await tap('稍后');
    expect(reader.queue, isEmpty);
    await tap('启动');
    await tap('清除');
    await tap('取消');
    await tap('恢复');
    expect(reader.unsavedCount, 1);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.runAsync(
      () => reader.saveManuscript(Rect.zero, directory: root),
    );
    await tap('启动');
    expect(find.byType(AlertDialog), findsNothing);
  });
}
