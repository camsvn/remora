import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../state/remote_controller.dart';
import '../state/store.dart';
import '../tv/discovery.dart';
import 'app_sheet.dart' show SheetButton, recessedField;
import 'copy.dart';
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';
import 'tv_picker.dart' show displayName;

final _ipv4 = RegExp(
  r'^((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$',
);

enum _Mode { list, add, remove }

/// The TVs sheet, frosted like the other sheets: every saved TV and any new
/// one on this Wi-Fi with how each is doing; switch, add by address, or
/// remove. It searches the Wi-Fi when it opens.
class TvSheet extends StatefulWidget {
  const TvSheet({
    super.key,
    required this.actions,
    required this.onClose,
    this.adding = false,
  });

  final RemoteActions actions;
  final VoidCallback onClose;

  /// Opens straight on the add-by-address form.
  final bool adding;

  @override
  State<TvSheet> createState() => _TvSheetState();
}

class _TvSheetState extends State<TvSheet> {
  final _ip = TextEditingController();
  late _Mode _mode = widget.adding ? _Mode.add : _Mode.list;
  bool _editing = false;
  bool _scanning = false;
  bool _scanned = false;
  bool _busy = false;
  SavedTv? _removing;
  String? _result;
  bool _error = false;

  RemoteActions get a => widget.actions;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  @override
  void dispose() {
    _ip.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    await a.rescan();
    if (mounted) {
      setState(() {
        _scanning = false;
        _scanned = true;
      });
    }
  }

  static bool _same(SavedTv k, DiscoveredTv d) =>
      k.mac != null ? d.info.mac == k.mac : d.ip == k.ip;

  void _go(Future<void> Function() act) {
    Haptic.tap.play();
    widget.onClose();
    act();
  }

  void _to(_Mode m, {SavedTv? removing}) => setState(() {
    _mode = m;
    _removing = removing;
    _result = null;
    _error = false;
  });

  Future<void> _add() async {
    final ip = _ip.text.trim();
    if (_busy) return;
    if (!_ipv4.hasMatch(ip)) {
      setState(() {
        _result = 'Enter an address like 192.168.1.20';
        _error = true;
      });
      return;
    }
    Haptic.heavy.play();
    setState(() {
      _busy = true;
      _result = 'Asking the TV at $ip…';
      _error = false;
    });
    final ok = await a.addByIp(ip);
    if (!mounted) return;
    _busy = false;
    if (ok) {
      widget.onClose();
    } else {
      setState(() {
        _result = 'No Samsung TV answered at $ip';
        _error = true;
      });
    }
  }

  Future<void> _remove(SavedTv t) async {
    if (_busy) return;
    Haptic.heavy.play();
    _busy = true;
    await a.forget(t);
    if (!mounted) return;
    _busy = false;
    _editing = a.knownTvs.isNotEmpty && _editing;
    _to(_Mode.list);
  }

  (String, Color) _currentStatus(RemoteView v) {
    if (v.check?.running ?? false) return ('Checking…', RemoteColors.amber);
    return switch (v.state) {
      RemoteState.on => ('Connected', RemoteColors.live),
      RemoteState.start => ('Connecting…', RemoteColors.amber),
      RemoteState.waking ||
      RemoteState.pairing => (CardCopy.of(v.state)!.short, RemoteColors.amber),
      RemoteState.unreachable when v.answers => (
        "Answers at ${v.ip}, but won't connect",
        RemoteColors.power,
      ),
      RemoteState.unreachable => (
        'Not answering at ${v.ip}',
        RemoteColors.power,
      ),
      _ => (CardCopy.of(v.state)!.short, RemoteColors.neutral),
    };
  }

  (String, Color) _liveStatus(DiscoveredTv d) => d.info.powerOn
      ? ('On this Wi-Fi at ${d.ip}', RemoteColors.live)
      : ('In standby at ${d.ip}', RemoteColors.amber);

  List<Widget> _rows() {
    final v = a.view;
    final current = a.tv;
    final known = a.knownTvs;
    final fresh = [
      for (final d in a.discovered)
        if (!known.any((k) => _same(k, d))) d,
    ];
    return [
      for (final k in known)
        if (k.id == current?.id && !_editing)
          _TvRow(
            key: ValueKey('tv-${k.id}'),
            name: k.name,
            status: _currentStatus(v),
            trailing: const _Current(),
            onTap: () => _go(v.state == RemoteState.on ? () async {} : a.check),
          )
        else
          _knownRow(k),
      if (!_editing)
        for (final d in fresh)
          _TvRow(
            key: ValueKey('new-${d.ip}'),
            name: d.info.name,
            status: _liveStatus(d),
            trailing: const _Pill('Use'),
            onTap: () => _go(() => a.choose(d)),
          ),
    ];
  }

  Widget _knownRow(SavedTv k) {
    final live = a.discovered.where((d) => _same(k, d)).firstOrNull;
    final status = k.id == a.tv?.id
        ? _currentStatus(a.view)
        : live != null
        ? _liveStatus(live)
        : _scanning || !_scanned
        ? ('Searching…', RemoteColors.amber)
        : ('Not on this Wi-Fi now', RemoteColors.neutral);
    return _TvRow(
      key: ValueKey('tv-${k.id}'),
      name: k.name,
      status: status,
      trailing: _editing
          ? const _Pill('Remove', danger: true)
          : const _Pill('Use'),
      onTap: _editing
          ? () => _to(_Mode.remove, removing: k)
          : () => _go(
              live != null ? () => a.choose(live) : () => a.selectSaved(k),
            ),
      onLongPress: () => _to(_Mode.remove, removing: k),
    );
  }

  String? _listLine(List<Widget> rows) {
    if (a.view.state == RemoteState.noWifi) {
      return "This phone isn't on Wi-Fi. Join the same Wi-Fi as the TV.";
    }
    if (_editing) return 'Removing a TV also forgets its pairing.';
    if (_scanning) return 'Searching this Wi-Fi…';
    if (rows.isEmpty) {
      return 'No TVs yet. Turn the TV on and check this phone is on the same '
          'Wi-Fi, or add the TV by its address.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * .75;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: FrostedSheet(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: switch (_mode) {
              _Mode.list => _list(),
              _Mode.add => _addForm(),
              _Mode.remove => _removeForm(_removing!),
            },
          ),
        ),
      ),
    );
  }

  Widget _title(String text, {Widget? action}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            text,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
        ),
        const Spacer(),
        ?action,
      ],
    ),
  );

  Widget _line(String text, {Color color = RemoteColors.dim}) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, height: 1.4, color: color),
    ),
  );

  List<Widget> _list() {
    final rows = _rows();
    final line = _listLine(rows);
    return [
      const Center(child: SheetGrab()),
      _title(
        'TVs',
        action: a.knownTvs.isEmpty
            ? null
            : _Pill(
                _editing ? 'Done' : 'Edit',
                key: const ValueKey('tv-edit'),
                onTap: () => setState(() => _editing = !_editing),
              ),
      ),
      if (line != null) _line(line),
      if (rows.isNotEmpty)
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              children: [
                for (final (i, r) in rows.indexed) ...[
                  if (i > 0) const SizedBox(height: 8),
                  r,
                ],
              ],
            ),
          ),
        ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: SheetButton(
              label: _scanning ? 'Searching…' : 'Search again',
              onTap: _scan,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SheetButton(
              label: 'Add by address',
              onTap: () => _to(_Mode.add),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      SheetButton(label: 'Close', onTap: widget.onClose),
    ];
  }

  List<Widget> _addForm() => [
    const Center(child: SheetGrab()),
    _title('Add a TV'),
    _line(
      _result ??
          "Enter the TV's IP address. On the TV: Settings › General › "
              'Network › Network Status shows it.',
      color: _result == null
          ? RemoteColors.dim
          : _error
          ? RemoteColors.power
          : RemoteColors.dim,
    ),
    TextField(
      key: const ValueKey('tv-ip'),
      controller: _ip,
      autofocus: true,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _add(),
      style: const TextStyle(fontSize: 16, color: RemoteColors.ink),
      decoration: recessedField('e.g. 192.168.1.20'),
    ),
    const SizedBox(height: 10),
    Row(
      children: [
        Expanded(
          child: SheetButton(
            label: 'Cancel',
            onTap: () => widget.adding ? widget.onClose() : _to(_Mode.list),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SheetButton(
            label: 'Check and add',
            primary: true,
            onTap: _add,
          ),
        ),
      ],
    ),
  ];

  List<Widget> _removeForm(SavedTv t) => [
    const Center(child: SheetGrab()),
    _title('Remove ${displayName(t.name)}?'),
    _line(
      'The app forgets this TV and its pairing. To use it again, add it and '
      'press Allow on the TV.',
      color: RemoteColors.ink,
    ),
    Row(
      children: [
        Expanded(
          child: SheetButton(label: 'Cancel', onTap: () => _to(_Mode.list)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SheetButton(
            label: 'Remove',
            primary: true,
            onTap: () => _remove(t),
          ),
        ),
      ],
    ),
  ];
}

/// A TV in the sheet: a glass row with its name, how it's doing, and what a
/// tap does.
class _TvRow extends StatelessWidget {
  const _TvRow({
    super.key,
    required this.name,
    required this.status,
    required this.trailing,
    required this.onTap,
    this.onLongPress,
  });

  final String name;
  final (String, Color) status;
  final Widget trailing;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: GlassSurface(
        radius: 16,
        shadow: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0x14FFFFFF),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.tv_rounded,
                  size: 20,
                  color: RemoteColors.ink,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      displayName(name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: status.$2,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            status.$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: RemoteColors.dim,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing,
            ],
          ),
        ),
      ),
    ),
  );
}

class _Current extends StatelessWidget {
  const _Current();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 6),
    child: Icon(
      Icons.check_rounded,
      size: 22,
      color: RemoteColors.live,
      semanticLabel: 'Current TV',
    ),
  );
}

/// A small pill: ink-filled for "Use", glass for the rest.
class _Pill extends StatelessWidget {
  const _Pill(this.label, {super.key, this.onTap, this.danger = false});
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final filled = label == 'Use';
    final text = Text(
      label,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: filled
            ? RemoteColors.night
            : danger
            ? RemoteColors.power
            : RemoteColors.ink,
      ),
    );
    final pill = SizedBox(
      height: 32,
      child: filled
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: RemoteColors.ink,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Center(child: text),
              ),
            )
          : GlassSurface(
              radius: 16,
              shadow: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Center(child: text),
              ),
            ),
    );
    if (onTap == null) return pill;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          Haptic.tick.play();
          onTap!();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: pill,
        ),
      ),
    );
  }
}
