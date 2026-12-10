// 全屏原型预览：占满窗口，底部一条可隐藏的调试工具栏。
//
// - 自适应：原型直接铺满窗口，逻辑尺寸 = 当前可用尺寸（测响应式布局）。
// - 比例：原型按固定宽高比排版，缩放到可用区域的最大尺寸；可自定义比例。
// - 缩放：在「适应」基础上再放大 / 缩小，放大超出窗口的部分裁掉，方便看细节。
// - 隐藏工具栏：把整块窗口让给原型；右下角留一个小按钮恢复。
//
// 原型页拿到的 MediaQuery.size 永远是「逻辑尺寸」（比例模式 = 844 高 × 比例宽），
// 不是浏览器窗口尺寸。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_tokens/spacing.dart';
import 'ui_lab_prototype.dart';

/// 预览比例预设。
enum UiLabStagePreset {
  adaptive('自适应', null),
  phone('手机', 390 / 844),
  nineSixteen('9:16', 9 / 16),
  threeFour('3:4', 3 / 4),
  square('1:1', 1),
  sixteenNine('16:9', 16 / 9),
  custom('自定义', null);

  const UiLabStagePreset(this.label, this.ratio);

  final String label;

  /// 宽 / 高；adaptive 与 custom 为 null（custom 用当前滑杆值）。
  final double? ratio;
}

/// 打开一个原型的全屏预览路由。
class UiLabPreviewShell extends StatefulWidget {
  const UiLabPreviewShell({super.key, required this.prototype});

  final UiLabPrototype prototype;

  @override
  State<UiLabPreviewShell> createState() => _UiLabPreviewShellState();
}

class _UiLabPreviewShellState extends State<UiLabPreviewShell> {
  // Flutter 主要调手机：默认手机比例（390×844），按可用高度放到最大。
  // 自适应留给「响应式铺满」的专项检查；比例 / 缩放都在底部工具栏。
  UiLabStagePreset _preset = UiLabStagePreset.phone;
  double _customRatio = 390 / 844;
  double _scale = 1.0;
  bool _showChrome = true;

  double? get _effectiveRatio => switch (_preset) {
        UiLabStagePreset.adaptive => null,
        UiLabStagePreset.custom => _customRatio,
        _ => _preset.ratio,
      };

  void _selectPreset(UiLabStagePreset preset) {
    setState(() {
      _preset = preset;
      final ratio = preset.ratio;
      if (ratio != null) _customRatio = ratio;
    });
  }

  void _zoomBy(double delta) {
    setState(() => _scale = (_scale + delta).clamp(0.5, 1.5));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerHighest,
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: UiLabStage(
                  ratio: _effectiveRatio,
                  scale: _scale,
                  child: Builder(builder: widget.prototype.builder),
                ),
              ),
              if (_showChrome) _buildBar(context),
            ],
          ),
          if (!_showChrome)
            Positioned(
              right: 12,
              bottom: 12,
              child: SafeArea(
                child: Material(
                  color: scheme.surface,
                  elevation: 3,
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: '显示工具栏',
                    icon: const Icon(Icons.tune_rounded),
                    onPressed: () => setState(() => _showChrome = true),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBar(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ratioLabel = _preset == UiLabStagePreset.custom
        ? _customRatio.toStringAsFixed(2)
        : _preset.label;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
            ),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: 2,
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: '返回原型列表',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const _BarDivider(),
                PopupMenuButton<UiLabStagePreset>(
                  tooltip: '预览比例',
                  initialValue: _preset,
                  onSelected: _selectPreset,
                  itemBuilder: (context) => [
                    for (final preset in UiLabStagePreset.values)
                      PopupMenuItem<UiLabStagePreset>(
                        value: preset,
                        child: Text(
                          preset == UiLabStagePreset.custom
                              ? '自定义比例'
                              : preset.label,
                        ),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.aspect_ratio_rounded,
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '比例：$ratioLabel',
                          style: theme.textTheme.labelLarge,
                        ),
                        const Icon(Icons.arrow_drop_down_rounded),
                      ],
                    ),
                  ),
                ),
                if (_preset != UiLabStagePreset.adaptive) ...[
                  SizedBox(
                    width: 150,
                    child: Slider(
                      value: math.min(2.0, math.max(0.4, _customRatio)),
                      min: 0.4,
                      max: 2.0,
                      onChanged: (value) => setState(() {
                        _preset = UiLabStagePreset.custom;
                        _customRatio = value;
                      }),
                    ),
                  ),
                  Text(
                    _customRatio.toStringAsFixed(2),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const _BarDivider(),
                IconButton(
                  tooltip: '缩小',
                  icon: const Icon(Icons.remove_rounded),
                  onPressed: _scale > 0.5 ? () => _zoomBy(-0.1) : null,
                ),
                Text(
                  '${(_scale * 100).round()}%',
                  style: theme.textTheme.labelLarge,
                ),
                IconButton(
                  tooltip: '放大',
                  icon: const Icon(Icons.add_rounded),
                  onPressed: _scale < 1.5 ? () => _zoomBy(0.1) : null,
                ),
                TextButton(
                  onPressed: () => setState(() => _scale = 1.0),
                  child: const Text('适应'),
                ),
                const _BarDivider(),
                IconButton(
                  tooltip: '隐藏工具栏',
                  icon: const Icon(Icons.visibility_off_outlined),
                  onPressed: () => setState(() => _showChrome = false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 预览画布：自适应铺满，或按比例缩放到最大可用尺寸。
class UiLabStage extends StatelessWidget {
  const UiLabStage({
    super.key,
    required this.ratio,
    required this.scale,
    required this.child,
  });

  /// 宽 / 高；null = 自适应铺满。
  final double? ratio;

  /// 在「适应」基础上的缩放倍数（1 = 恰好放进可用区域）。
  final double scale;

  final Widget child;

  /// 比例模式的逻辑高度基准；宽度 = 高度 × 比例。
  static const double _referenceHeight = 844;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = Size(
          constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : _referenceHeight,
          constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : _referenceHeight,
        );

        final ratio = this.ratio;
        if (ratio == null) {
          // 自适应：逻辑尺寸跟随窗口，直接测响应式布局。
          return SizedBox.expand(
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: available,
                padding: EdgeInsets.zero,
                viewInsets: EdgeInsets.zero,
              ),
              child: child,
            ),
          );
        }

        final logical = Size(_referenceHeight * ratio, _referenceHeight);
        final fit = math.min(
          available.width / logical.width,
          available.height / logical.height,
        );
        final effective = math.max(0.05, fit * scale);
        final frameSize = Size(
          logical.width * effective,
          logical.height * effective,
        );
        // 手机屏幕边界：圆角 + 阴影，把滑动外壳的主卡在屏幕边缘裁掉，
        // 而不是让它溢出到画布外。半径按缩放后的短边取，避免小窗里显得过大。
        final screenRadius =
            math.min(frameSize.width, frameSize.height) * 0.06;

        return ClipRect(
          child: ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: Center(
              child: Container(
                width: frameSize.width,
                height: frameSize.height,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(screenRadius),
                  border: Border.all(color: scheme.outlineVariant),
                  boxShadow: [
                    BoxShadow(
                      color: scheme.shadow.withValues(alpha: 0.18),
                      blurRadius: screenRadius,
                      offset: Offset(0, screenRadius * 0.5),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(screenRadius),
                  clipBehavior: Clip.antiAlias,
                  // 双保险：圆角裁 + 矩形裁。手机比例之外的任何内容
                  // （被推出屏幕的主卡、滑入中的侧栏、阴影）都不显示。
                  child: ClipRect(
                    child: FittedBox(
                      fit: BoxFit.fill,
                      clipBehavior: Clip.hardEdge,
                      child: SizedBox(
                        width: logical.width,
                        height: logical.height,
                        child: MediaQuery(
                          data: MediaQuery.of(context).copyWith(
                            size: logical,
                            padding: EdgeInsets.zero,
                            viewInsets: EdgeInsets.zero,
                          ),
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BarDivider extends StatelessWidget {
  const _BarDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 22,
      margin: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
      color: Theme.of(context)
          .colorScheme
          .outlineVariant
          .withValues(alpha: 0.6),
    );
  }
}