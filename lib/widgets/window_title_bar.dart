import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:window_manager/window_manager.dart';

/// 是否为桌面平台（Windows / macOS / Linux）
bool get isDesktopPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// 是否使用应用内自绘标题栏与窗口控制按钮。
///
/// Windows 下隐藏原生标题栏，由 [WindowTitleBar] 提供最小化 / 最大化 / 关闭按钮；
/// macOS 与 Linux 保留系统原生标题栏与窗口按钮。
bool get usesCustomTitleBar => !kIsWeb && Platform.isWindows;

/// 桌面端窗口外壳：在内容区域上方渲染自绘标题栏（仅 [usesCustomTitleBar] 为 true 时）。
class DesktopWindowFrame extends StatefulWidget {
  final Widget child;

  const DesktopWindowFrame({super.key, required this.child});

  @override
  State<DesktopWindowFrame> createState() => _DesktopWindowFrameState();
}

class _DesktopWindowFrameState extends State<DesktopWindowFrame> with WindowListener {
  bool _isMaximized = false;
  bool _isFullScreen = false;

  @override
  void initState() {
    super.initState();
    if (usesCustomTitleBar) {
      windowManager.addListener(this);
      _syncWindowState();
    }
  }

  @override
  void dispose() {
    if (usesCustomTitleBar) {
      windowManager.removeListener(this);
    }
    super.dispose();
  }

  Future<void> _syncWindowState() async {
    try {
      final maximized = await windowManager.isMaximized();
      final fullScreen = await windowManager.isFullScreen();
      if (!mounted) return;
      setState(() {
        _isMaximized = maximized;
        _isFullScreen = fullScreen;
      });
    } catch (_) {
      // 忽略窗口状态同步失败
    }
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _isMaximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _isMaximized = false);
  }

  @override
  void onWindowRestore() {
    _syncWindowState();
  }

  @override
  void onWindowEnterFullScreen() {
    if (mounted) setState(() => _isFullScreen = true);
  }

  @override
  void onWindowLeaveFullScreen() {
    if (mounted) setState(() => _isFullScreen = false);
    _syncWindowState();
  }

  @override
  Widget build(BuildContext context) {
    if (!usesCustomTitleBar || _isFullScreen) {
      return widget.child;
    }

    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: Column(
        children: [
          WindowTitleBar(isMaximized: _isMaximized),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}

/// 自绘窗口标题栏（拖拽移动 / 双击最大化 / 最小化 / 最大化 / 关闭）。
class WindowTitleBar extends StatelessWidget {
  final bool isMaximized;

  const WindowTitleBar({super.key, required this.isMaximized});

  Future<void> _toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: theme.dividerColor, width: 0.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: DragToMoveArea(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onDoubleTap: _toggleMaximize,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Image.asset(
                          'assets/icon/app_icon.png',
                          width: 18,
                          height: 18,
                          errorBuilder: (_, __, ___) => const SizedBox(width: 18, height: 18),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'EchoTV',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          _WindowControlButton(
            icon: LucideIcons.minus,
            tooltip: '最小化',
            onTap: () => windowManager.minimize(),
          ),
          _WindowControlButton(
            icon: isMaximized ? LucideIcons.copy : LucideIcons.square,
            tooltip: isMaximized ? '还原' : '最大化',
            onTap: _toggleMaximize,
          ),
          _WindowControlButton(
            icon: LucideIcons.x,
            tooltip: '关闭',
            isClose: true,
            // 触发 onWindowClose，由主应用根据「关闭后进入后台托盘」设置决定隐藏或退出
            onTap: () => windowManager.close(),
          ),
        ],
      ),
    );
  }
}

class _WindowControlButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isClose;

  const _WindowControlButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isClose = false,
  });

  @override
  State<_WindowControlButton> createState() => _WindowControlButtonState();
}

class _WindowControlButtonState extends State<_WindowControlButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    Color background = Colors.transparent;
    Color foreground = theme.colorScheme.onSurface.withValues(alpha: 0.75);

    if (_hovered) {
      if (widget.isClose) {
        background = const Color(0xFFE81123);
        foreground = Colors.white;
      } else {
        background = isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06);
        foreground = theme.colorScheme.onSurface;
      }
    }

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 46,
            height: 40,
            alignment: Alignment.center,
            color: background,
            child: Icon(widget.icon, size: 16, color: foreground),
          ),
        ),
      ),
    );
  }
}
