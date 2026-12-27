import 'package:material_ui/material_ui.dart';

import 'reader.dart';

Future<void> showRecoveryDialog(
  BuildContext context,
  Reader reader, {
  bool startup = false,
}) async {
  if (startup && !reader.recoveryDrafts.any((d) => !reader.recoveryInUse(d))) {
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _RecoveryDialog(reader, startup),
  );
}

class _RecoveryDialog extends StatefulWidget {
  const _RecoveryDialog(this.reader, this.startup);
  final Reader reader;
  final bool startup;

  @override
  State<_RecoveryDialog> createState() => _RecoveryDialogState();
}

class _RecoveryDialogState extends State<_RecoveryDialog> {
  Reader get reader => widget.reader;
  bool _working = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!widget.startup) {
      _working = true;
      reader.flushRecovery().then((_) {
        if (mounted) setState(() => _working = false);
      });
    }
  }

  Future<void> _run(
    Future<bool> Function() action, {
    bool recover = false,
  }) async {
    setState(() => _working = true);
    final ok = await action();
    if (!mounted) return;
    if (ok && recover) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _working = false;
      _error = ok
          ? null
          : (recover ? reader.message : reader.recoveryWarning) ??
                '暂时无法操作，请稍后再试。';
    });
  }

  Future<void> _clear(RecoveryDraft draft) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('清除本机草稿？'),
        content: Text(
          '将永久删除《${draft.title}》（${draft.number}）的自动保存副本，不影响原件和已另存的书稿。'
          '${reader.recoveryInUse(draft) ? '当前修改仍在工作台。开启自动保存时，继续修改会再生成草稿。' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认清除'),
          ),
        ],
      ),
    );
    if (mounted && yes == true) {
      await _run(() => reader.clearRecoveryDraft(draft));
    }
  }

  @override
  Widget build(BuildContext context) {
    final drafts = reader.recoveryDrafts;
    final theme = Theme.of(context);
    final hint = theme.textTheme.bodySmall;
    final warning = _error ?? reader.recoveryWarning;
    return PopScope(
      canPop: !_working,
      child: AlertDialog(
        scrollable: true,
        title: Text(widget.startup ? '发现本机草稿' : '自动保存与恢复'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('在本机自动保存'),
                subtitle: const Text('草稿未加密，关闭不会删除已有副本。'),
                value: reader.autoSaveEnabled,
                onChanged: _working || !reader.recoveryAvailable
                    ? null
                    : (value) => _run(() => reader.setAutoSaveEnabled(value)),
              ),
              Text('恢复只将所选稿件加入队列，不覆盖原件。请另存书稿，自动保存不能代替手动保存。', style: hint),
              if (warning != null || !reader.recoveryAvailable)
                Text(
                  warning ?? '本机草稿目录不可用，请手动保存书稿。',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              if (_working) const LinearProgressIndicator(),
              if (!_working && drafts.isEmpty && reader.recoveryAvailable)
                const Text('暂无本机草稿。'),
              for (final draft in drafts) ...[
                const Divider(),
                Text(draft.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(
                  '${draft.modified.toString().split('.').first} · ${draft.number}',
                  style: hint,
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _working ? null : () => _clear(draft),
                      child: const Text('清除'),
                    ),
                    if (reader.recoveryInUse(draft))
                      const Text('已在工作台')
                    else
                      FilledButton(
                        onPressed: _working
                            ? null
                            : () => _run(
                                () => reader.recoverDraft(draft),
                                recover: true,
                              ),
                        child: const Text('恢复'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _working ? null : () => Navigator.pop(context),
            child: Text(widget.startup ? '稍后' : '关闭'),
          ),
        ],
      ),
    );
  }
}
