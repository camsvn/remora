import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../tv/discovery.dart';
import 'theme.dart';
import 'tv_picker.dart';

final _ipv4 = RegExp(
  r'^((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$',
);

/// Pick or add a TV, re-pair, and see the app version.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.actions,
    required this.appVersion,
  });

  final RemoteActions actions;
  final String appVersion;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _scanning = false;

  RemoteActions get a => widget.actions;

  Future<void> _scan() async {
    setState(() => _scanning = true);
    await a.rescan();
    if (mounted) setState(() => _scanning = false);
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _pairAgain() async {
    await a.pairAgain();
    if (mounted) _say('Press any button on the remote, then Allow on the TV');
  }

  Future<void> _addByIp() async {
    final added = await showDialog<bool>(
      context: context,
      builder: (_) => _AddByIpDialog(actions: a),
    );
    if (added == true && mounted) _say('TV added');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        backgroundColor: RemoteColors.bg,
      ),
      body: ListenableBuilder(
        listenable: a,
        builder: (context, _) {
          final selected = a.tv;
          // Known TVs first, then newly discovered ones not already known.
          final known = a.knownTvs;
          final fresh = a.discovered
              .where((d) => !known.any((k) => _same(k.mac, k.ip, d)))
              .toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
            children: [
              const _Heading('TV'),
              if (known.isEmpty && fresh.isEmpty)
                const Text(
                  'No TV yet. Make sure the TV is on and this phone is on the same Wi-Fi.',
                  style: TextStyle(color: RemoteColors.dim),
                ),
              for (final k in known)
                TvTile(
                  name: k.name,
                  ip: k.ip,
                  selected: selected?.id == k.id,
                  onTap: () {
                    final live = a.discovered
                        .where((d) => _same(k.mac, k.ip, d))
                        .firstOrNull;
                    live != null ? a.choose(live) : a.addByIp(k.ip);
                  },
                ),
              for (final d in fresh)
                TvTile(name: d.info.name, ip: d.ip, onTap: () => a.choose(d)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _scanning ? null : _scan,
                    icon: _scanning
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: const Text('Scan again'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _addByIp,
                    icon: const Icon(Icons.add),
                    label: const Text('Add by IP'),
                  ),
                ],
              ),
              const _Heading('Pairing'),
              const Text(
                'If the TV stops responding or asks again, pair this phone again. '
                'The TV will show an Allow prompt on the next button press.',
                style: TextStyle(color: RemoteColors.dim),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _pairAgain,
                  icon: const Icon(Icons.link),
                  label: const Text('Pair again'),
                ),
              ),
              const _Heading('Turning the TV on'),
              const Text(
                'The power button can switch the TV on only if, on the TV, '
                'Settings › General › Network › Expert Settings › Power On with Mobile is on.',
                style: TextStyle(color: RemoteColors.dim),
              ),
              const SizedBox(height: 28),
              Text(
                'Version ${widget.appVersion}',
                style: const TextStyle(color: RemoteColors.dim),
              ),
            ],
          );
        },
      ),
    );
  }

  bool _same(String? mac, String ip, DiscoveredTv d) =>
      mac != null ? d.info.mac == mac : d.ip == ip;
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 6),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        color: RemoteColors.dim,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 1,
      ),
    ),
  );
}

class _AddByIpDialog extends StatefulWidget {
  const _AddByIpDialog({required this.actions});
  final RemoteActions actions;

  @override
  State<_AddByIpDialog> createState() => _AddByIpDialogState();
}

class _AddByIpDialogState extends State<_AddByIpDialog> {
  final _ip = TextEditingController();
  String? _error;
  bool _busy = false;

  Future<void> _add() async {
    final ip = _ip.text.trim();
    if (!_ipv4.hasMatch(ip)) {
      setState(() => _error = 'Enter an address like 192.168.1.20');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.actions.addByIp(ip);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _busy = false;
        _error = 'No Samsung TV answered at that address';
      });
    }
  }

  @override
  void dispose() {
    _ip.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add TV by IP'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ip,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              hintText: '192.168.1.20',
              errorText: _error,
            ),
            onSubmitted: (_) => _add(),
          ),
          const SizedBox(height: 8),
          const Text(
            'On the TV: Settings › General › Network › Network Status shows its IP address.',
            style: TextStyle(color: RemoteColors.dim, fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _busy ? null : _add, child: const Text('Add')),
      ],
    );
  }
}
