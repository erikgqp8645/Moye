import 'package:material_ui/material_ui.dart';

import 'reader.dart';
import 'templates.dart';

Future<bool> deleteTemplate(
  BuildContext context,
  Reader reader,
  String name,
) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('删除模板？'),
      content: Text('「$name」将从我的模板中移除，已应用的书页不变。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (yes != true || !context.mounted) return false;
  reader.saveTemplates({...reader.templates}..remove(name));
  return true;
}

Future<String?> saveTemplate(
  BuildContext context,
  Reader reader,
  BodyTemplate draft,
) async {
  final form = GlobalKey<FormState>();
  var name = '';
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('保存为我的模板'),
      scrollable: true,
      content: Form(
        key: form,
        child: TextFormField(
          autofocus: true,
          maxLength: 24,
          decoration: const InputDecoration(labelText: '模板名称'),
          onChanged: (value) => name = value.trim(),
          validator: (_) {
            if (name.isEmpty) return '请填写名称';
            if (name == '当前版式' ||
                templateSamples.containsKey(name) ||
                reader.templates.containsKey(name)) {
              return '已有同名模板，请换个名称';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(context, name);
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
  if (result == null || !context.mounted) return null;
  reader.saveTemplates({result: draft, ...reader.templates});
  return result;
}
