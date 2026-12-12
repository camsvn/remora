import 'package:flutter/material.dart';

import '../state/remote_actions.dart';
import '../tv/protocol.dart';
import 'header.dart';
import 'remote_key.dart';
import 'theme.dart';

/// The app row (`.rail`): brand tiles, a ring on the open app, and **+**.
/// Tap opens an app; a long press on an added app offers to remove it.
class AppRail extends StatelessWidget {
  const AppRail({
    super.key,
    required this.actions,
    required this.opening,
    required this.onAdd,
    required this.onRemove,
    this.compact = false,
  });

  final RemoteActions actions;
  final Opening opening;
  final VoidCallback onAdd;
  final ValueChanged<RowApp> onRemove;
  final bool compact;

  void _toast(BuildContext context, String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _launch(BuildContext context, RowApp app) async {
    final id = app.appId;
    if (id == null) return;
    Haptic.tap.play();
    opening.start(app);
    final err = await actions.launch(id);
    if (err != null && context.mounted) {
      opening.clear();
      _toast(context, err);
    }
  }

  void _longPress(BuildContext context, RowApp app) {
    if (app.appId == null) return;
    Haptic.heavy.play();
    if (!app.added) {
      _toast(context, "Built-in apps can't be removed");
      return;
    }
    onRemove(app);
  }

  @override
  Widget build(BuildContext context) {
    final size = compact ? 42.0 : 50.0;
    return ListenableBuilder(
      listenable: actions,
      builder: (context, _) {
        final open = actions.view.open;
        final tiles = [
          for (final app in actions.apps)
            _Tile(
              key: ValueKey('app-${app.appId ?? app.name}'),
              app: app,
              size: size,
              compact: compact,
              open: app.appId != null && app.appId == open,
              onTap: () => _launch(context, app),
              onLongPress: () => _longPress(context, app),
            ),
          _AddTile(
            key: const ValueKey('app-add'),
            size: size,
            compact: compact,
            onTap: () {
              Haptic.tap.play();
              onAdd();
            },
          ),
        ];
        return Padding(
          padding: EdgeInsets.only(
            top: compact ? 8 : 12,
            bottom: compact ? 2 : 6,
          ),
          child: SizedBox(
            height: size + (compact ? 8 : 32),
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => const LinearGradient(
                colors: [Colors.white, Colors.white, Colors.transparent],
                stops: [0, .9, 1],
              ).createShader(r),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 2),
                itemCount: tiles.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (_, i) => tiles[i],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.app,
    required this.size,
    required this.compact,
    required this.open,
    required this.onTap,
    required this.onLongPress,
  });

  final RowApp app;
  final double size;
  final bool compact;
  final bool open;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final brand = Brand.of(app.appId);
    final icon = AnimatedContainer(
      key: open ? ValueKey('ring-${app.appId}') : null,
      duration: const Duration(milliseconds: 350),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color:
            brand?.bg ??
            (app.added ? RemoteColors.key : const Color(0xFF13235A)),
        borderRadius: BorderRadius.circular(compact ? 13 : 15),
        boxShadow: open
            ? const [
                BoxShadow(color: RemoteColors.night, spreadRadius: 2.5),
                BoxShadow(color: RemoteColors.ink, spreadRadius: 4.5),
              ]
            : null,
      ),
      child:
          brand?.glyph ??
          Text(
            app.name.isEmpty ? '?' : app.name[0].toUpperCase(),
            style: const TextStyle(
              color: RemoteColors.ink,
              fontSize: 19,
              fontWeight: FontWeight.w800,
            ),
          ),
    );
    return Semantics(
      button: true,
      label: app.name,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Opacity(
          opacity: app.appId == null ? .35 : 1,
          child: SizedBox(
            width: compact ? 42 : 54,
            child: Column(
              children: [
                icon,
                if (!compact) ...[
                  const SizedBox(height: 6),
                  Text(
                    brand?.short ?? app.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: open ? RemoteColors.ink : RemoteColors.dim,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({
    super.key,
    required this.size,
    required this.compact,
    required this.onTap,
  });

  final double size;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Add an app',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: compact ? 42 : 54,
          child: Column(
            children: [
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(compact ? 13 : 15),
                  border: Border.all(color: RemoteColors.line, width: 1.5),
                ),
                child: const Icon(Icons.add_rounded, color: RemoteColors.dim),
              ),
              if (!compact) ...[
                const SizedBox(height: 6),
                const Text(
                  'Add',
                  style: TextStyle(fontSize: 11, color: RemoteColors.dim),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
