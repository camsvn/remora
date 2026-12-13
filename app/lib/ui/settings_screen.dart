import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import 'app_sheet.dart' show SheetButton;
import 'glass.dart';
import 'remote_key.dart';
import 'theme.dart';
import 'tv_picker.dart' show displayName;

/// What Settings hands back to the remote when it closes.
enum SettingsResult {
  /// Open the TVs sheet.
  manageTvs,
}

/// The current TV, pairing, turning the TV on, and the app version, in the
/// remote's glass. TVs themselves are switched, added and removed in the TVs
/// sheet, which "Switch, add or remove TVs" goes back to.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.actions,
    required this.appVersion,
  });

  final RemoteActions actions;
  final String appVersion;

  Future<void> _pairAgain(BuildContext context) async {
    Haptic.tap.play();
    await actions.pairAgain();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Press any button on the remote, then Allow on the TV'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListenableBuilder(
              listenable: actions,
              builder: (context, _) {
                final tv = actions.tv;
                return Column(
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Row(
                        children: [
                          BackButton(color: RemoteColors.ink),
                          SizedBox(width: 4),
                          Text(
                            'Settings',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                        children: [
                          const _Heading('TV'),
                          _Panel(
                            children: [
                              Row(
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
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          tv == null
                                              ? 'No TV yet'
                                              : displayName(tv.name),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        if (tv != null)
                                          Text(
                                            tv.ip,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: RemoteColors.dim,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              SheetButton(
                                label: 'Switch, add or remove TVs',
                                onTap: () =>
                                    Navigator.of(context)
                                        .pop(SettingsResult.manageTvs),
                              ),
                            ],
                          ),
                          const _Heading('Pairing'),
                          _Panel(
                            children: [
                              const _Body(
                                'If the TV stops responding or asks again, pair '
                                'this phone again. The TV shows an Allow prompt on '
                                'the next button press.',
                              ),
                              const SizedBox(height: 14),
                              SheetButton(
                                label: 'Pair again',
                                onTap: () => _pairAgain(context),
                              ),
                            ],
                          ),
                          const _Heading('Turning the TV on'),
                          const _Panel(
                            children: [
                              _Body(
                                'The power button can switch the TV on only if, on '
                                'the TV, Settings › General › Network › Expert '
                                'Settings › Power On with Mobile is on.',
                              ),
                            ],
                          ),
                          const SizedBox(height: 28),
                          Center(
                            child: Text(
                              'Remora $appVersion',
                              style: const TextStyle(color: RemoteColors.dim),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 22, 4, 8),
    child: Text(
      text,
      style: const TextStyle(
        color: RemoteColors.dim,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

/// A glass panel holding one setting.
class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => GlassSurface(
    radius: 20,
    shadow: false,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

class _Body extends StatelessWidget {
  const _Body(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 13.5,
      height: 1.5,
      color: RemoteColors.dim,
    ),
  );
}
