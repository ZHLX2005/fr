// 左右滑外壳的调参面板：底部弹层里实时改视觉 / 手感。
//
// 只属于 UI 原型台，不进 core 容器。参数最终定稿后，把胜出的值写回
// SwipeRevealStyle 的调用点（或默认值），而不是让业务页面常驻一套调参 UI。

import 'package:flutter/material.dart';

import '../../../../core/theme/app_theme.dart';
import '../../../../core/ui/global/sheet/main.dart';
import '../../../../core/ui/global/swipe_shell/main.dart';
import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';
import '../../ui_lab_app.dart';

const List<(String, Curve)> _settleCurves = [
  ('easeOutCubic', Curves.easeOutCubic),
  ('easeOutQuart', Curves.easeOutQuart),
  ('easeOutBack', Curves.easeOutBack),
  ('easeOutExpo', Curves.easeOutExpo),
];

class SwipeShellTuningPanel extends StatefulWidget {
  const SwipeShellTuningPanel({
    super.key,
    required this.style,
    required this.controller,
    required this.onStyleChanged,
    this.resetStyle = const SwipeRevealStyle(),
  });

  final SwipeRevealStyle style;
  final SwipeRevealShellController controller;
  final ValueChanged<SwipeRevealStyle> onStyleChanged;

  /// 「重置」回到的起点；沙箱传入自己的初始 style。
  final SwipeRevealStyle resetStyle;

  @override
  State<SwipeShellTuningPanel> createState() => _SwipeShellTuningPanelState();
}

class _SwipeShellTuningPanelState extends State<SwipeShellTuningPanel> {
  late SwipeRevealStyle _style = widget.style;

  void _update(SwipeRevealStyle next) {
    setState(() => _style = next);
    widget.onStyleChanged(next);
  }

  void _reset() => _update(widget.resetStyle);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scope = UiLabScope.maybeOf(context);
    return BaseSheetScaffold(
      title: '滑动外壳调参',
      subtitle: Text(
        '默认值 = 沙箱起点；容器默认保留 AI 外壳第 12 轮的手感。',
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      trailing: TextButton(onPressed: _reset, child: const Text('重置')),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.xl,
        ),
        children: [
          _StatusCard(controller: widget.controller),
          const SizedBox(height: AppSpacing.md),
          _SliderRow(
            label: '侧栏正常宽度',
            value: _style.maxSideWidth,
            min: 240,
            max: 520,
            divisions: 14,
            display: '${_style.maxSideWidth.round()}px',
            onChanged: (value) =>
                _update(_style.copyWith(maxSideWidth: value)),
          ),
          _SliderRow(
            label: '主卡最小露出',
            value: _style.mainPeekWidth,
            min: 0,
            max: 160,
            divisions: 16,
            display: '${_style.mainPeekWidth.round()}px',
            onChanged: (value) =>
                _update(_style.copyWith(mainPeekWidth: value)),
          ),
          _SliderRow(
            label: '主卡圆角',
            value: _style.mainRadius,
            min: 0,
            max: 64,
            display: '${_style.mainRadius.round()}px',
            onChanged: (value) => _update(_style.copyWith(mainRadius: value)),
          ),
          _SliderRow(
            label: '展开态主卡变浅',
            value: _style.mainVeilAlpha,
            min: 0,
            max: 0.4,
            display: _style.mainVeilAlpha.toStringAsFixed(2),
            onChanged: (value) =>
                _update(_style.copyWith(mainVeilAlpha: value)),
          ),
          _SliderRow(
            label: '侧栏入场收缩',
            value: _style.sideInset,
            min: 0,
            max: 32,
            display: '${_style.sideInset.round()}px',
            onChanged: (value) => _update(_style.copyWith(sideInset: value)),
          ),
          _SliderRow(
            label: '侧栏最低不透明度',
            value: _style.sideMinOpacity,
            min: 0,
            max: 0.8,
            display: _style.sideMinOpacity.toStringAsFixed(2),
            onChanged: (value) =>
                _update(_style.copyWith(sideMinOpacity: value)),
          ),
          _SliderRow(
            label: '主卡投影强度',
            value: _style.shadowAlpha,
            min: 0,
            max: 0.3,
            display: _style.shadowAlpha.toStringAsFixed(2),
            onChanged: (value) => _update(_style.copyWith(shadowAlpha: value)),
          ),
          _SliderRow(
            label: '归位时长',
            value: _style.duration.inMilliseconds.toDouble(),
            min: 120,
            max: 600,
            divisions: 24,
            display: '${_style.duration.inMilliseconds}ms',
            onChanged: (value) => _update(
              _style.copyWith(duration: Duration(milliseconds: value.round())),
            ),
          ),
          _SliderRow(
            label: '甩动阈值',
            value: _style.flingVelocity,
            min: 100,
            max: 1200,
            divisions: 22,
            display: '${_style.flingVelocity.round()}dp/s',
            onChanged: (value) =>
                _update(_style.copyWith(flingVelocity: value)),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '归位曲线',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xxs,
            children: [
              for (final entry in _settleCurves)
                ChoiceChip(
                  label: Text(entry.$1),
                  selected: _style.curve == entry.$2,
                  onSelected: (_) => _update(_style.copyWith(curve: entry.$2)),
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('拖动越界阻尼'),
            subtitle: const Text('拖过 0 / 1 后按阻尼移动，松手再归位'),
            value: _style.maxOverscroll > 0,
            onChanged: (enabled) =>
                _update(_style.copyWith(maxOverscroll: enabled ? 0.06 : 0)),
          ),
          if (scope != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              '主题（影响整台原型）',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xxs,
              children: [
                for (final mode in AppThemeMode.values)
                  ChoiceChip(
                    label: Text(AppTheme.getThemeDisplayName(mode)),
                    selected: scope.themeMode == mode,
                    onSelected: (_) => scope.onThemeModeChanged(mode),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text(
            '拖完主卡后回到原型页看效果；需要对比就把同一组参数记在提交说明里。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.controller});

  final SwipeRevealShellController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final open = controller.isOpen;
        return Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    open
                        ? Icons.unfold_more_rounded
                        : Icons.unfold_less_rounded,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text(
                    open ? '当前：展开' : '当前：收起',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'progress ${controller.progress.toStringAsFixed(2)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: controller.open,
                      child: const Text('展开'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: controller.close,
                      child: const Text('收起'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: controller.toggle,
                      child: const Text('切换'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
    this.divisions,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;
  final int? divisions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: theme.textTheme.bodySmall),
            ),
            Text(
              display,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}