import 'package:flutter/material.dart';

import 'glass.dart';
import 'theme.dart';

enum DockTab { keyboard, keypad, more }

/// The bottom tabs (`.dock`): a 48 dp glass pill holding Keyboard, Keypad and
/// More, each an icon beside its label, with a lighter pill sliding under the
/// open one. Tapping the open tab closes it.
class Dock extends StatelessWidget {
  const Dock({super.key, required this.current, required this.onTap});

  final DockTab? current;
  final ValueChanged<DockTab> onTap;

  static const height = 48.0;

  static const _tabs = [
    (DockTab.keyboard, Icons.keyboard_outlined, 'Keyboard'),
    (DockTab.keypad, Icons.tag_rounded, 'Keypad'),
    (DockTab.more, Icons.more_horiz_rounded, 'More'),
  ];

  @override
  Widget build(BuildContext context) {
    final cur = current;
    return SizedBox(
      height: height,
      child: GlassSurface(
        radius: height / 2,
        child: LayoutBuilder(
          builder: (context, c) {
            final w = (c.maxWidth - 6) / _tabs.length;
            return Stack(
              children: [
                AnimatedPositioned(
                  key: const ValueKey('dock-ind'),
                  duration: const Duration(milliseconds: 400),
                  curve: Curves.easeOutBack,
                  left: 3 + (cur?.index ?? 1) * w,
                  top: 3,
                  bottom: 3,
                  width: w,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 250),
                    opacity: cur == null ? 0 : 1,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(21),
                        gradient: const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x38FFFFFF), Color(0x12FFFFFF)],
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x55000000),
                            blurRadius: 12,
                            offset: Offset(0, 4),
                          ),
                        ],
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
                            // Shrinks rather than overflows when the
                            // phone's text is large.
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    children: [
                                      Icon(
                                        icon,
                                        size: 18,
                                        color: cur == tab
                                            ? RemoteColors.ink
                                            : RemoteColors.dim,
                                      ),
                                      const SizedBox(width: 7),
                                      Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 13,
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
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
