import 'package:flutter/material.dart';

import '../tv/discovery.dart';
import 'theme.dart';

String displayName(String tvName) =>
    tvName.replaceFirst(RegExp(r'^\[TV\]\s*'), '');

/// Shown on the remote when several TVs answered and none is chosen yet.
class TvPicker extends StatelessWidget {
  const TvPicker({super.key, required this.choices, required this.onChoose});

  final List<DiscoveredTv> choices;
  final ValueChanged<DiscoveredTv> onChoose;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: RemoteColors.body,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Which TV is this remote for?',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            for (final t in choices)
              TvTile(name: t.info.name, ip: t.ip, onTap: () => onChoose(t)),
          ],
        ),
      ),
    );
  }
}

class TvTile extends StatelessWidget {
  const TvTile({
    super.key,
    required this.name,
    required this.ip,
    required this.onTap,
    this.selected = false,
  });

  final String name;
  final String ip;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.tv, color: RemoteColors.dim),
      title: Text(displayName(name)),
      subtitle: Text(ip, style: const TextStyle(color: RemoteColors.dim)),
      trailing: selected
          ? const Icon(Icons.check, color: RemoteColors.accent)
          : null,
      onTap: onTap,
    );
  }
}
