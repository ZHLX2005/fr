// Layer 5: 左右滑外壳基础设施。
//
// 一个容器 = 下层侧栏 + 上层主卡：
// - 右滑拉出侧栏、左滑推回，拖动 1:1 跟手
// - 方向闸门 + 横向占优闸门，不抢内容自己的滚动 / 横滑
// - 拖动期冻结主卡，松手按速度或位置归位
//
// 业务（侧栏内容、选中页、回退栈）由宿主的 sideBuilder / mainBuilder 提供；
// 容器不碰 Navigator。视觉参数见 SwipeRevealStyle。
//
// 当前消费方：
// - lib/screens/ai/ai_container.dart（AI 助手外壳，正式业务）
// - lib/dev/ui_lab/prototypes/swipe_shell/（浏览器原型台，调参与对比）

export 'swipe_reveal_shell.dart';
export 'swipe_reveal_style.dart';