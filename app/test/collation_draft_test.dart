import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moye/src/book.dart';
import 'package:moye/src/collation.dart';
import 'package:moye/src/collation_dialog.dart';
import 'package:moye/src/reader.dart';

import 'collation_test.dart' show witness;
import 'proof_test.dart' show button, open;
import 'workspace_test.dart' show openGroup, settleReader;

const _base = Manuscript(title: '甲稿', text: '# 溪記\n山清水遠，舟初過橋。');
const _other = Manuscript(title: '乙稿', text: '# 溪記\n山青水遠，舟過橋。');
const _paths = MethodChannel('plugins.flutter.io/path_provider');

Future<Reader> _compare(
  WidgetTester tester, {
  bool compact = false,
  Manuscript other = _other,
}) async {
  final reader = await open(
    tester,
    compact ? const Size(390, 844) : const Size(1120, 820),
    manuscript: _base,
  );
  final base = reader.selected!;
  await tester.runAsync(() async {
    await reader.openDraft(other);
    await reader.select(base);
  });
  await settleReader(tester, reader);
  if (compact) {
    await tester.tap(find.text('对照'));
    await settleReader(tester, reader);
    await tester.tap(find.text('版本'));
  } else {
    await openGroup(tester, '校勘工具');
    await tester.tap(find.text('两种底本对勘…'));
  }
  await tester.pumpAndSettle();
  expect(find.byType(Dialog), findsNothing);
  await tester.tap(
    find.descendant(of: find.byType(CollationPanel), matching: find.text('乙稿')),
  );
  await settleReader(tester, reader);
  expect(find.textContaining('第 1 / 2 处'), findsOneWidget);
  return reader;
}

Future<void> _close(WidgetTester tester, Reader reader) async {
  await tester.pumpWidget(const SizedBox.shrink());
  expect(reader.confirmCollation, isNull);
  await tester.runAsync(reader.shutdown);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('moye-collation-draft-');
    messenger.setMockMethodCallHandler(_paths, (call) async {
      expectSync(call.method, 'getApplicationSupportDirectory');
      return root.path;
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(_paths, null);
      await root.delete(recursive: true);
    });
  });

  test('以有序原字与段落结构识别暂存，不存底本，异本、反向和损坏均不能部分套用', () async {
    final a = witness('晨起\n山清水遠，舟初過橋。');
    final b = witness('晨起\n山青水遠，舟過橋。');
    final book = await Collation.compare(a, b);
    book.differences.first
      ..choice = Reading.right
      ..note = '据乙改青𠀀';
    final file = CollationDraft.file(root, book);
    await CollationDraft(book, 1, true).save(file);
    final raw = await file.readAsString();
    expect(raw, contains('据乙改青𠀀'));
    for (final text in ['晨起', '山清', '山青', a.title, a.author, root.path]) {
      expect(raw, isNot(contains(text)));
    }
    final stored = await CollationDraft.read(file);
    final heading = witness('晨起\n山清水遠，舟初過橋。');
    heading.blocks[0] = (level: 1, text: '晨起');
    for (final changed in [
      await Collation.compare(b, a),
      await Collation.compare(witness('暮起\n山清水遠，舟初過橋。'), b),
      await Collation.compare(a, witness('晨起\n山晴水遠，舟過橋。')),
      await Collation.compare(heading, b),
      await Collation.compare(witness('晨起山清水遠，舟初過橋。'), b),
    ]) {
      changed.differences.first.note = '保留原按';
      expect(CollationDraft.file(root, changed).path, isNot(file.path));
      expect(() => stored.apply(changed), throwsFormatException);
      expect(changed.differences.first.note, '保留原按');
      expect(changed.differences.first.choice, isNull);
    }
    final same = await Collation.compare(a, b);
    stored.apply(same);
    expect(same.differences.first.choice, Reading.right);
    expect(same.differences.last.choice, isNull);
    same.differences.last.note = '文' * 241;
    await expectLater(
      CollationDraft(same, 0, false).save(file),
      throwsFormatException,
    );
    expect(await file.readAsString(), raw);
    await file.writeAsString(raw.replaceFirst('据乙', '据甲'));
    await expectLater(CollationDraft.read(file), throwsFormatException);
    final unrelated = await File.fromUri(root.uri.resolve('preferences.json'))
        .writeAsString('{}');
    await CollationDraft.clearAll(root);
    expect(await file.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
  });

  testWidgets('更多操作暂存后退出，重建工作台后同名改稿不匹配，窄屏版本续校并排印副本', (tester) async {
    var reader = await _compare(tester);
    Future<void> tap(String text) => button(tester, reader, text);

    await tap('取乙');
    await tester.enterText(find.byType(TextFormField), '据乙改青');
    await tester.tap(find.byTooltip('下一处'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '此字待核');
    await tap('在副本末尾排入校记');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap('暂存后退出');
    expect(find.byType(CollationPanel), findsNothing);
    await _close(tester, reader);

    reader = await _compare(
      tester,
      other: const Manuscript(title: '乙稿', text: '# 溪記\n山晴水遠，舟過橋。'),
    );
    await tap('恢复进度');
    expect(find.textContaining('没有匹配的暂存'), findsOneWidget);
    expect(find.text('下一待定 · 余 2 处'), findsOneWidget);
    await _close(tester, reader);

    reader = await _compare(tester, compact: true);
    await tap('暂存进度');
    await tap('取消');
    await tap('恢复进度');
    expect(find.textContaining('第 2 / 2 处'), findsOneWidget);
    expect(find.text('下一待定 · 余 1 处'), findsOneWidget);
    expect(find.text('此字待核'), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    await tap('取甲');
    await tester.ensureVisible(find.text('排印校订副本'));
    await tester.pumpAndSettle();
    await tap('排印校订副本');
    expect(reader.queue, hasLength(3));
    expect(reader.draft!.text, startsWith('# 溪記\n山青水遠，舟初過橋。\n# 校記\n'));
    expect(reader.collationNotes, contains('按：据乙改青'));
    expect(reader.collationNotes, contains('按：此字待核'));
    expect(reader.queue.first.draft, same(_base));
    await _close(tester, reader);
  });

  testWidgets('恢复与清除可取消，同一异文刷新按语，损坏及写入失败都保留本次对勘', (tester) async {
    final reader = await _compare(tester);
    final panel = tester.state<CollationPanelState>(
      find.byType(CollationPanel),
    );
    Future<void> tap(String text) => button(tester, reader, text);

    await tap('取乙');
    await tester.enterText(find.byType(TextFormField), '旧按');
    await tap('暂存进度');
    expect(find.textContaining('已暂存进度'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '新按');
    await tap('取甲');
    await tap('恢复进度');
    await tap('取消');
    expect(find.text('新按'), findsOneWidget);
    expect(panel.result!.differences.first.choice, Reading.left);
    await tap('恢复进度');
    await tap('确认恢复');
    expect(find.text('旧按'), findsOneWidget);
    expect(panel.result!.differences.first.choice, Reading.right);
    await tap('清除暂存');
    await tap('取消');
    final file = CollationDraft.file(
      await CollationDraft.library(),
      panel.result!,
    );
    await tester.runAsync(() async {
      final data = jsonDecode(await file.readAsString()) as Json;
      (data['decisions'] as List).last = ['unknown', ''];
      await file.writeAsString(jsonEncode(data));
    });
    await tester.enterText(find.byType(TextFormField), '勿丢');
    await tap('取甲');
    await tap('恢复进度');
    expect(find.textContaining('暂存损坏'), findsOneWidget);
    expect(find.text('勿丢'), findsOneWidget);
    expect(panel.result!.differences.first.choice, Reading.left);
    await tap('清除暂存');
    await tap('确认清除');
    expect(await tester.runAsync(file.exists), isFalse);
    expect(find.text('勿丢'), findsOneWidget);
    await tester.runAsync(() => Directory(file.path).create());
    await tap('另选乙本');
    await tap('暂存后退出');
    expect(find.textContaining('无法暂存进度'), findsOneWidget);
    expect(find.text('勿丢'), findsOneWidget);
    await tap('另选乙本');
    await tap('继续对勘');
    expect(find.text('勿丢'), findsOneWidget);
    await tap('另选乙本');
    await tap('放弃');
    expect(find.text('打开本地乙本…'), findsOneWidget);
    await _close(tester, reader);
  });

  testWidgets('只改附校记选项也可暂存后换稿，清除全部需确认且不动当前甲本', (tester) async {
    final reader = await _compare(tester);
    Future<void> tap(String text) => button(tester, reader, text);
    await tap('在副本末尾排入校记');
    await tap('另选乙本');
    await tap('暂存后退出');
    await tap('清除全部对勘暂存…');
    await tap('取消');
    await tap('乙稿');
    await tap('恢复进度');
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isTrue,
    );
    await tap('另选乙本');
    await tap('清除全部对勘暂存…');
    await tap('全部清除');
    await tap('乙稿');
    await tap('恢复进度');
    expect(find.textContaining('没有匹配的暂存'), findsOneWidget);
    expect(reader.selected!.draft, same(_base));
    await _close(tester, reader);
  });

  testWidgets('暂存时拦住重复退出，销毁后迟到的目录结果不触发写入或弹窗', (tester) async {
    final reader = await _compare(tester, compact: true);
    final waiting = Completer<String>();
    messenger.setMockMethodCallHandler(_paths, (_) => waiting.future);
    await tester.tap(find.text('取乙'));
    await tester.pump();
    await tester.tap(find.text('暂存进度'));
    await tester.pump();
    expect(await reader.confirmCollation!(), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    waiting.complete(root.path);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(await tester.runAsync(() => root.list().isEmpty), isTrue);
    await tester.runAsync(reader.shutdown);
  });
}
