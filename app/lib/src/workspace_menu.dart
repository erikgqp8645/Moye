part of 'workspace.dart';

class _MenuGroup {
  const _MenuGroup(this.label, this.icon, this.items) : action = null;
  const _MenuGroup.action(this.label, this.icon, this.action)
    : items = const {};

  final String label;
  final IconData icon;
  final _Command? action;
  final Map<_Command, String> items;
}

List<PopupMenuEntry<_Command>> _popupItems(Map<_Command, String> actions) => [
  for (final item in actions.entries)
    PopupMenuItem(value: item.key, child: Text(item.value)),
];

Future<_Command?> _showPageActions(
  BuildContext context,
  Map<_Command, String> actions,
) => showModalBottomSheet<_Command>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: 520),
  builder: (context) => SafeArea(
    top: false,
    child: ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        for (final item in actions.entries) ...[
          if (item.key == _Command.select &&
              actions.containsKey(_Command.delete))
            const ListTile(title: Text('删页', style: fieldLabel)),
          ListTile(
            title: Text(item.value),
            onTap: () => Navigator.pop(context, item.key),
          ),
        ],
      ],
    ),
  ),
);

class _MoreMenu extends StatefulWidget {
  const _MoreMenu({
    required this.groups,
    required this.compact,
    required this.enabled,
    required this.onSelected,
  });

  final List<_MenuGroup> groups;
  final bool compact;
  final bool enabled;
  final ValueChanged<_Command> onSelected;

  @override
  State<_MoreMenu> createState() => _MoreMenuState();
}

class _MoreMenuState extends State<_MoreMenu> {
  final _focus = FocusNode();
  final _first = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    _first.dispose();
    super.dispose();
  }

  Future<void> _openSheet() async {
    final groups = widget.groups;
    final onSelected = widget.onSelected;
    _MenuGroup? selected;
    final command = await showModalBottomSheet<_Command>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 520),
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          void back() => update(() => selected = null);
          return PopScope<_Command>(
            canPop: selected == null,
            onPopInvokedWithResult: (popped, _) {
              if (!popped && selected != null) back();
            },
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                key: ValueKey(selected?.label),
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: selected == null
                          ? null
                          : IconButton(
                              tooltip: '返回更多操作',
                              onPressed: back,
                              icon: const Icon(Icons.arrow_back),
                            ),
                      title: Text(
                        selected?.label ?? '更多操作',
                        style: fieldLabel.copyWith(fontSize: 18),
                      ),
                      trailing: IconButton(
                        tooltip: '关闭菜单',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                    const Divider(),
                    if (selected case final group?)
                      for (final item in group.items.entries)
                        ListTile(
                          title: Text(item.value),
                          onTap: () => Navigator.pop(context, item.key),
                        )
                    else
                      for (final group in groups)
                        ListTile(
                          leading: Icon(group.icon, color: pine),
                          title: Text(group.label),
                          trailing: group.action == null
                              ? const Icon(Icons.chevron_right)
                              : null,
                          onTap: () {
                            if (group.action case final command?) {
                              Navigator.pop(context, command);
                            } else {
                              update(() => selected = group);
                            }
                          },
                        ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (mounted && command != null) onSelected(command);
  }

  @override
  Widget build(BuildContext context) {
    Widget button(VoidCallback action) => IconButton(
      tooltip: '更多操作',
      focusNode: _focus,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(
        width: widget.compact ? 44 : 32,
        height: widget.compact ? 44 : 32,
      ),
      onPressed: widget.enabled ? action : null,
      icon: const Icon(Icons.more_horiz, color: pine),
    );
    if (widget.compact) return button(_openSheet);
    return MenuAnchor(
      childFocusNode: _focus,
      consumeOutsideTap: true,
      menuChildren: [
        for (final (index, group) in widget.groups.indexed)
          if (group.action case final command?)
            MenuItemButton(
              focusNode: index == 0 ? _first : null,
              leadingIcon: Icon(group.icon, size: 19, color: pine),
              shortcut: command == _Command.search
                  ? SingleActivator(
                      LogicalKeyboardKey.keyF,
                      meta: Platform.isMacOS,
                      control: !Platform.isMacOS,
                    )
                  : null,
              onPressed: () => widget.onSelected(command),
              child: Text(group.label),
            )
          else
            SubmenuButton(
              focusNode: index == 0 ? _first : null,
              leadingIcon: Icon(group.icon, size: 19, color: pine),
              menuChildren: [
                for (final item in group.items.entries)
                  MenuItemButton(
                    onPressed: () => widget.onSelected(item.key),
                    child: Text(item.value),
                  ),
              ],
              child: Text(group.label),
            ),
      ],
      builder: (context, menu, _) => CallbackShortcuts(
        bindings: {
          if (menu.isOpen) ...{
            const SingleActivator(LogicalKeyboardKey.arrowDown):
                _first.requestFocus,
            const SingleActivator(LogicalKeyboardKey.escape): menu.close,
          },
        },
        child: button(() => menu.isOpen ? menu.close() : menu.open()),
      ),
    );
  }
}

Future<void> _showLibrary(BuildContext context, Reader reader) =>
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: SizedBox(
          width: 660,
          height: 690,
          child: DefaultTabController(
            length: 2,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 18, right: 4),
                  child: Row(
                    children: [
                      const Expanded(child: Text('书签与批注', style: fieldLabel)),
                      if (reader.collationNotes case final notes?)
                        TextButton(
                          onPressed: () => showNotes(context, notes),
                          child: const Text('查看校记…'),
                        ),
                      IconButton(
                        tooltip: '返回书页',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                const TabBar(
                  tabs: [
                    Tab(text: '个人夹签'),
                    Tab(text: '批注'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      RibbonPanel(
                        reader: reader,
                        onJump: () => Navigator.pop(context),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: AnnotationList(
                          reader: reader,
                          onLocated: () => Navigator.pop(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

Future<void> _aboutMoye(BuildContext context) {
  final version = appBuildNumber == null
      ? appBuildName
      : '$appBuildName（构建 $appBuildNumber）';
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      icon: Image.asset('assets/book/InkLeaf.png', height: 48),
      title: const Text('关于墨叶'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (version != null) Text(version, style: fieldLabel),
          TextButton(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: '墨叶',
              applicationVersion: version,
            ),
            child: const Text('字体及开源许可'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
