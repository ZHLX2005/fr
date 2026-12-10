// 左右滑外壳原型用的假数据。
//
// 刻意覆盖三种手势竞争：
// - chat：长列表（测拖动期冻结与惯性滚动）
// - chips：横向胶囊条（测内层横向识别器优先）
// - dismissible：左滑删除行（测方向闸门，收起态左滑不接管）
//
// 全部本地常量，不联网、不读存储。

import 'package:flutter/material.dart';

enum FakeColumnKind { chat, chips, dismissible, empty, guide }

enum FakeColumnTone { primary, secondary, tertiary, error, neutral }

class FakeColumn {
  const FakeColumn({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tone,
    required this.kind,
    this.messages = const [],
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final FakeColumnTone tone;
  final FakeColumnKind kind;
  final List<FakeMessage> messages;
}

class FakeMessage {
  const FakeMessage({
    required this.author,
    required this.text,
    required this.time,
    this.mine = false,
  });

  final String author;
  final String text;
  final String time;
  final bool mine;
}

Color fakeToneColor(ColorScheme scheme, FakeColumnTone tone) {
  return switch (tone) {
    FakeColumnTone.primary => scheme.primary,
    FakeColumnTone.secondary => scheme.secondary,
    FakeColumnTone.tertiary => scheme.tertiary,
    FakeColumnTone.error => scheme.error,
    FakeColumnTone.neutral => scheme.onSurfaceVariant,
  };
}

List<FakeMessage> _agentMessages() {
  return List<FakeMessage>.generate(
    48,
    (i) => FakeMessage(
      author: i.isEven ? '你' : '小豆子',
      text: i.isEven
          ? '第 ${i + 1} 条：这是一条用于测试纵向滚动的假数据。'
              '拖动主卡时列表应该被冻结，松手后继续滚动。'
          : '收到。右滑拉出侧栏，左滑收起；只认横向占优的手势。'
              '如果你正在上下滑，这次横拖不应该接管。',
      time: '10:${(i % 60).toString().padLeft(2, '0')}',
      mine: i.isEven,
    ),
  );
}

final List<FakeColumn> kFakeColumns = [
  FakeColumn(
    id: 'chat',
    title: '对话',
    subtitle: '长列表 · 测冻结与惯性',
    icon: Icons.forum_outlined,
    tone: FakeColumnTone.primary,
    kind: FakeColumnKind.chat,
    messages: _agentMessages(),
  ),
  FakeColumn(
    id: 'chips',
    title: '灵感',
    subtitle: '横向胶囊 · 测内层优先',
    icon: Icons.auto_awesome_outlined,
    tone: FakeColumnTone.secondary,
    kind: FakeColumnKind.chips,
    messages: const [
      FakeMessage(author: '小豆子', text: '把首页的卡片层级压平，只保留一个强调色。', time: '09:12'),
      FakeMessage(author: '小豆子', text: '侧栏展开时，主卡左缘圆角再大一点会更像卡片堆叠。', time: '09:18'),
      FakeMessage(author: '你', text: '先记下来，等原型台里调完再定。', time: '09:21', mine: true),
      FakeMessage(author: '小豆子', text: '输入框贴底，别给底栏留占位。', time: '09:26'),
      FakeMessage(author: '小豆子', text: '空态用描边图标，不要用实心色块。', time: '09:31'),
    ],
  ),
  FakeColumn(
    id: 'inbox',
    title: '收件箱',
    subtitle: '左滑删除 · 测方向闸门',
    icon: Icons.inbox_outlined,
    tone: FakeColumnTone.tertiary,
    kind: FakeColumnKind.dismissible,
    messages: const [
      FakeMessage(author: '系统', text: 'APK 下载完成', time: '08:02'),
      FakeMessage(author: '系统', text: '昨晚的崩溃日志已归档', time: '08:10'),
      FakeMessage(author: '小豆子', text: 'AI 图库扫描了 12 张图片', time: '08:30'),
      FakeMessage(author: '系统', text: '网络从 Wi-Fi 切到蜂窝', time: '09:05'),
      FakeMessage(author: '小豆子', text: '课程表已同步到桌面小组件', time: '09:40'),
    ],
  ),
  FakeColumn(
    id: 'empty',
    title: '空栏目',
    subtitle: '空状态 · 测卡片内排版',
    icon: Icons.inbox_outlined,
    tone: FakeColumnTone.neutral,
    kind: FakeColumnKind.empty,
  ),
  FakeColumn(
    id: 'guide',
    title: '说明',
    subtitle: '这个原型验证什么',
    icon: Icons.menu_book_outlined,
    tone: FakeColumnTone.neutral,
    kind: FakeColumnKind.guide,
  ),
];