import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ui/global/nav/main.dart';
import '../../ui/global/notification/main.dart';
import '../assistant_shell_scope.dart';
import 'realtime_call_provider.dart';
import 'realtime_call_session.dart';
import 'realtime_call_settings_page.dart';

/// 「实时通话」页：火山引擎豆包实时语音 3.0（Seeduplex 全双工）直连通话。
///
/// 交互参照官方 Seeduplex Web Demo 的通话页：
///  - 顶部：状态气泡（正在听… / 正在思考… / 正在回复… / 麦克风已关）、时长、音色
///  - 中部：QA 展示（用户 ASR 文本 + 模型回复文本，流式刷新）
///  - 底部：麦克风开关 / 强制判停 / 打断 / 挂断（未通话时是大号「开始通话」按钮）
class RealtimeCallPage extends StatefulWidget {
  /// true = 作为 AI 外壳正文主卡的一页（顶栏由外壳提供）。
  final bool embedded;

  const RealtimeCallPage({super.key, this.embedded = false});

  @override
  State<RealtimeCallPage> createState() => _RealtimeCallPageState();
}

class _RealtimeCallPageState extends State<RealtimeCallPage> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scheduleScrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if ((target - _scroll.offset).abs() > 24) {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _openSettings(BuildContext context) {
    final scope = AssistantShellScope.maybeOf(context);
    if (scope != null) {
      scope.openEntry(kRealtimeCallSettingsId);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const RealtimeCallSettingsPage()),
    );
  }

  void _startCall(BuildContext context, RealtimeCallProvider provider) {
    final error = provider.config.validate();
    if (error != null) {
      AppNotification.show(context, error, type: AppNotificationType.warning);
      if (provider.config.apiKey.trim().isEmpty) {
        _openSettings(context);
      }
      return;
    }
    unawaited(provider.startCall());
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<RealtimeCallProvider>();
    final session = provider.session;
    final turns = session?.turns ?? const <RealtimeCallTurn>[];

    if (turns.isNotEmpty) _scheduleScrollToBottom();

    final body = SafeArea(
      top: false,
      child: Column(
        children: [
          // 还没有对话时由空态的居中头像/状态承担展示；出现轮次后再显示紧凑顶栏。
          if (session != null && turns.isNotEmpty)
            _buildHeader(context, provider, session),
          if (session != null && session.errorMessage != null)
            _buildErrorBanner(context, session.errorMessage!),
          if (session != null && session.exitIntentHint)
            _buildExitHintBanner(context),
          Expanded(
            child: turns.isEmpty
                ? _buildEmptyArea(context, provider, session)
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    itemCount: turns.length,
                    itemBuilder: (context, index) {
                      final turn = turns[index];
                      return _TurnView(
                        turn: turn,
                        phase: session?.phase ?? RealtimeCallPhase.none,
                        statusLabel: session?.statusLabel ?? '',
                      );
                    },
                  ),
          ),
          _buildControlPanel(context, provider, session),
        ],
      ),
    );

    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppNavBar.standard(title: '实时通话'),
      body: body,
    );
  }

  // ── 顶部状态 ────────────────────────────────────────────────────────────

  Widget _buildHeader(
    BuildContext context,
    RealtimeCallProvider provider,
    RealtimeCallSession session,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = session.isActive;
    final inVoicePhase = active &&
        (session.phase == RealtimeCallPhase.listening ||
            session.phase == RealtimeCallPhase.speaking);
    final subtitle = StringBuffer(_formatDuration(session.elapsed));
    final voiceLabel = provider.config.voiceLabel;
    if (voiceLabel.isNotEmpty) subtitle.write(' · $voiceLabel');
    if (session.totalTokens > 0) subtitle.write(' · ${session.totalTokens} tokens');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
      child: Row(
        children: [
          _CallAvatar(
            size: 52,
            active: active,
            speaking: active && session.phase == RealtimeCallPhase.speaking,
            listening: active && session.phase == RealtimeCallPhase.listening,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.statusLabel,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle.toString(),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (inVoicePhase && session.phase == RealtimeCallPhase.listening)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: session.micLevel.clamp(0.0, 1.0),
                        minHeight: 3,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: '实时通话设置',
            icon: const Icon(Icons.tune_rounded),
            color: scheme.onSurfaceVariant,
            onPressed: () => _openSettings(context),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context, String message) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: scheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExitHintBanner(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.logout_rounded, size: 18, color: scheme.onSecondaryContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '检测到退出意图，可以点击「挂断」结束通话',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSecondaryContainer,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  // ── 空状态 / 引导 ────────────────────────────────────────────────────────

  Widget _buildEmptyArea(
    BuildContext context,
    RealtimeCallProvider provider,
    RealtimeCallSession? session,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final config = provider.config;
    final status = session?.status ?? RealtimeCallStatus.idle;
    final connecting = status == RealtimeCallStatus.connecting ||
        status == RealtimeCallStatus.closing;
    final active = session?.isActive ?? false;
    final String title;
    if (connecting) {
      title = session!.statusLabel;
    } else if (active) {
      title = session!.statusLabel;
    } else if (status == RealtimeCallStatus.ended) {
      title = session!.statusLabel;
    } else {
      title = '实时通话';
    }
    final String subtitle;
    if (connecting) {
      subtitle = '正在和火山引擎建立全双工会话';
    } else if (active) {
      subtitle = session!.micMuted
          ? '麦克风已静音，点下方麦克风按钮恢复'
          : '像打电话一样直接开口说话，随时可以打断';
    } else {
      subtitle = '火山引擎 Seeduplex 全双工 · 像打电话一样自然';
    }
    final needsSetup = !config.canCall && !provider.isLoading;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CallAvatar(
              size: 92,
              active: active,
              speaking:
                  active && session != null && session.phase == RealtimeCallPhase.speaking,
              listening:
                  active && session != null && session.phase == RealtimeCallPhase.listening,
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.graphic_eq_rounded, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '音色：${config.voiceLabel}',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            if (needsSetup) ...[
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(Icons.key_off_rounded, size: 18, color: scheme.error),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '还没有配置火山引擎 API Key',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '在设置里填入控制台「API Key 管理」的 Key，音色、语速、系统提示词也都在那里配置。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        onPressed: () => _openSettings(context),
                        icon: const Icon(Icons.settings_outlined, size: 18),
                        label: const Text('去设置'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── 底部控制区 ──────────────────────────────────────────────────────────

  Widget _buildControlPanel(
    BuildContext context,
    RealtimeCallProvider provider,
    RealtimeCallSession? session,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = session?.status ?? RealtimeCallStatus.idle;
    final inCall = session?.isActive ?? false;
    final busy = status == RealtimeCallStatus.connecting ||
        status == RealtimeCallStatus.closing;

    Widget content;
    if (busy) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(height: 8),
          Text(
            status == RealtimeCallStatus.connecting ? '正在接通…' : '正在挂断…',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    } else if (inCall) {
      content = Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RoundControl(
            icon: session!.micMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
            label: session.micMuted ? '已静音' : '麦克风',
            tooltip: session.micMuted ? '打开麦克风' : '关闭麦克风',
            background: session.micMuted
                ? scheme.errorContainer
                : scheme.surfaceContainerHighest,
            foreground: session.micMuted
                ? scheme.onErrorContainer
                : scheme.onSurface,
            onTap: provider.toggleMute,
          ),
          _RoundControl(
            icon: Icons.timer_outlined,
            label: '强制判停',
            tooltip: '强制判停：模型迟迟不回复时使用',
            background: scheme.surfaceContainerHighest,
            foreground: scheme.onSurface,
            onTap: provider.forceCommit,
          ),
          _RoundControl(
            icon: Icons.front_hand_outlined,
            label: '打断',
            tooltip: '打断当前播报',
            background: scheme.surfaceContainerHighest,
            foreground: scheme.onSurface,
            onTap: provider.interrupt,
          ),
          _RoundControl(
            icon: Icons.call_end_rounded,
            label: '挂断',
            tooltip: '挂断通话',
            background: scheme.error,
            foreground: scheme.onError,
            onTap: () => unawaited(provider.hangUp()),
          ),
        ],
      );
    } else {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: scheme.primary,
            shape: const CircleBorder(),
            elevation: 2,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _startCall(context, provider),
              child: SizedBox(
                width: 64,
                height: 64,
                child: Icon(
                  Icons.phone_in_talk_rounded,
                  size: 28,
                  color: scheme.onPrimary,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            status == RealtimeCallStatus.ended ? '再次通话' : '开始通话',
            style: theme.textTheme.labelLarge,
          ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          top: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          content,
          const SizedBox(height: 8),
          Text(
            '内容均由人工智能模型生成，不代表平台立场',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

// ── 子组件 ──────────────────────────────────────────────────────────────

String _formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

class _CallAvatar extends StatefulWidget {
  const _CallAvatar({
    required this.size,
    required this.active,
    required this.speaking,
    required this.listening,
  });

  final double size;
  final bool active;
  final bool speaking;
  final bool listening;

  @override
  State<_CallAvatar> createState() => _CallAvatarState();
}

class _CallAvatarState extends State<_CallAvatar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _CallAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final shouldAnimate =
        widget.active && (widget.speaking || widget.listening);
    if (shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat(reverse: true);
    } else {
      if (_controller.isAnimating) _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final glowAlpha = widget.speaking
            ? 0.16 + 0.20 * t
            : (widget.listening ? 0.10 + 0.12 * t : 0.10);
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.primaryContainer.withValues(alpha: 0.55),
            boxShadow: [
              BoxShadow(
                color: scheme.primary.withValues(alpha: glowAlpha),
                blurRadius: widget.size * (0.20 + 0.16 * t),
                spreadRadius: widget.size * 0.03 * t,
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Container(
            width: widget.size * 0.74,
            height: widget.size * 0.74,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: scheme.primary,
            ),
            child: Icon(
              Icons.graphic_eq_rounded,
              size: widget.size * 0.38,
              color: scheme.onPrimary,
            ),
          ),
        );
      },
    );
  }
}

class _RoundControl extends StatelessWidget {
  const _RoundControl({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: tooltip,
          child: Material(
            color: background,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                width: 54,
                height: 54,
                child: Icon(icon, color: foreground, size: 24),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ],
    );
  }
}

class _TurnView extends StatelessWidget {
  const _TurnView({
    required this.turn,
    required this.phase,
    required this.statusLabel,
  });

  final RealtimeCallTurn turn;
  final RealtimeCallPhase phase;
  final String statusLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final live = !turn.done;
    final userPlaceholder = turn.userText.isEmpty && live;
    final showAssistant = turn.assistantText.isNotEmpty ||
        (live &&
            (phase == RealtimeCallPhase.thinking ||
                phase == RealtimeCallPhase.speaking));
    final assistantPlaceholder = turn.assistantText.isEmpty && showAssistant;
    final String userText;
    if (turn.userText.isNotEmpty) {
      userText = turn.userText;
    } else if (userPlaceholder) {
      userText = phase == RealtimeCallPhase.listening ? '正在听…' : '…';
    } else {
      userText = '（未识别到文本）';
    }
    final String assistantText;
    if (turn.assistantText.isNotEmpty) {
      assistantText = turn.assistantText;
    } else if (assistantPlaceholder) {
      assistantText =
          phase == RealtimeCallPhase.speaking ? '正在回复…' : '正在思考…';
    } else {
      assistantText = '';
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _BubbleRow(
            label: '你',
            labelColor: scheme.primary,
            text: userText,
            muted: turn.userText.isEmpty,
          ),
          if (showAssistant && assistantText.isNotEmpty) ...[
            const SizedBox(height: 8),
            _BubbleRow(
              label: 'AI',
              labelColor: scheme.tertiary,
              text: assistantText,
              muted: assistantPlaceholder,
            ),
          ],
          if (turn.usageSummary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 36, top: 4),
              child: Text(
                turn.usageSummary,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BubbleRow extends StatelessWidget {
  const _BubbleRow({
    required this.label,
    required this.labelColor,
    required this.text,
    required this.muted,
  });

  final String label;
  final Color labelColor;
  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          margin: const EdgeInsets.only(top: 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: labelColor.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: labelColor,
              fontWeight: FontWeight.w700,
              fontSize: 11,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(4),
                topRight: Radius.circular(14),
                bottomLeft: Radius.circular(14),
                bottomRight: Radius.circular(14),
              ),
            ),
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.45,
                color: muted ? scheme.onSurfaceVariant : scheme.onSurface,
                fontStyle: muted ? FontStyle.italic : FontStyle.normal,
              ),
            ),
          ),
        ),
      ],
    );
  }
}