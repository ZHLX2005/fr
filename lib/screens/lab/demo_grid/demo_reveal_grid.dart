// demo 网格：2 列固定网格 + 共享 RevealItem 入场动画。

import 'package:flutter/material.dart';

import '../../../../lab/lab_container.dart';
import '../lab_panel/const_lab_panel.dart';
import '../lab_perf_log.dart';
import '../reveal_item.dart';
import 'demo_card.dart';

class DemoScrollRevealGrid extends StatefulWidget {
  const DemoScrollRevealGrid({
    super.key,
    required this.demos,
    required this.controller,
    required this.onDemoTap,
    required this.physics,
  });

  final List<MapEntry<String, DemoPage>> demos;
  final ScrollController controller;
  final ValueChanged<DemoPage> onDemoTap;
  final ScrollPhysics physics;

  @override
  State<DemoScrollRevealGrid> createState() => _DemoScrollRevealGridState();
}

class _DemoScrollRevealGridState extends State<DemoScrollRevealGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: kLabRevealDuration,
    );
    labPerfLog('grid reveal start itemCount=${widget.demos.length}');
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final crossAxisCount = labGridCrossAxisCountFor(constraints.maxWidth);
        // 底部缓冲按**屏幕**高度算（不是网格视口高度）：滚到最底时最后一排的
        // 下边缘停在屏幕 2/3 处，下方留 1/3 屏空白（最后一排不贴屏幕底边，
        // 单手拇指够得着）。
        final bottomPadding =
            MediaQuery.sizeOf(context).height * kLabGridBottomBufferRatio;
        return GridView.builder(
          controller: widget.controller,
          physics: widget.physics,
          padding: EdgeInsets.fromLTRB(
            kLabGridPadding,
            kLabGridPadding,
            kLabGridPadding,
            bottomPadding,
          ),
          // 列数按可用宽度分档（手机 3 / 折叠屏 4 / 平板 6）；
          // 卡高用 mainAxisExtent 固定，不随列宽变形。
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisExtent: kLabGridCardHeight,
            mainAxisSpacing: kLabGridSpacing,
            crossAxisSpacing: kLabGridSpacing,
          ),
          itemCount: widget.demos.length,
          itemBuilder: (context, index) {
            final demo = widget.demos[index].value;
            return RevealItem(
              index: index,
              controller: _controller,
              child: DemoCard(
                title: demo.title,
                demoSlug: widget.demos[index].key,
                onTap: () => widget.onDemoTap(demo),
              ),
            );
          },
        );
      },
    );
  }
}

// RevealItem 已提升为共享组件（../reveal_item.dart），游戏中心同用。
