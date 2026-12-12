import 'package:flutter/material.dart';

import 'theme.dart';

enum DockTab { keyboard, keypad, more }

/// The bottom tabs (`.dock`): Keyboard, Keypad and More, with a sliding
/// marker under the open one. Tapping the open tab closes it.
class Dock extends StatelessWidget {
  const Dock({
    super.key,
    required this.current,
    required this.onTap,
    this.compact = false,
  });

  final DockTab? current;
  final ValueChanged<DockTab> onTap;
  final bool compact;

  static const _tabs = [
    (DockTab.keyboard, Icons.keyboard_outlined, 'Keyboard'),
    (DockTab.keypad, Icons.dialpad_rounded, 'Keypad'),
    (DockTab.more, Icons.more_horiz_rounded, 'More'),
  ];

  @override
  Widget build(BuildContext context) {
    final cur = current;
    return SizedBox(
      height: compact ? 50 : 58,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth / _tabs.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                left: (cur?.index ?? 1) * w + w / 2 - 14,
                top: 0,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: cur == null ? 0 : 1,
                  child: Container(
                    width: 28,
                    height: 3,
                    decoration: BoxDecoration(
                      color: RemoteColors.ink,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (final (tab, icon, label) in _tabs)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: cur == tab,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onTap(tab),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                icon,
                                size: 21,
                                color: cur == tab
                                    ? RemoteColors.ink
                                    : RemoteColors.dim,
                              ),
                              if (!compact) const SizedBox(height: 3),
                              Text(
                                label,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: cur == tab
                                      ? RemoteColors.ink
                                      : RemoteColors.dim,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
