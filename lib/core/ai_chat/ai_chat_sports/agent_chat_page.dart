import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../../services/ai_chat/agent_chat_provider.dart';
import '../../../services/ai_chat/ai_chat_models.dart';
import '../../../services/message_strategy/data/data.dart';
import '../../../services/message_strategy/factory/factory.dart';
import '../../ui/global/dialog/main.dart';
import '../../ui/global/notification/main.dart';
import '../../ui/ai_chat/chat/chat_composer.dart';
import '../ai_chat_settings_page.dart';

/// Agent 聊天页面 - 事件记录 Agent
class AgentChatPage extends StatefulWidget {
  final String title;

  /// true = 只渲染对话主体（消息列表 + 输入框），不自带 Scaffold / AppBar，
  /// 供「AI 助手」外壳内嵌（顶栏由外壳统一提供，避免双头部）。
  final bool embedded;

  const AgentChatPage({
    super.key,
    this.title = 'Agent',
    this.embedded = false,
  });

  /// 清空聊天记录确认弹窗（自带 AppBar 的菜单与外壳顶栏「更多」共用）。
  static Future<void> showClearDialog(BuildContext context) {
    return BaseConfirmDialog.show(
      context: context,
      title: '清空聊天记录',
      message: '确定要清空所有聊天记录吗？',
      confirmLabel: '清空',
      onConfirm: () => context.read<AgentChatProvider>().clearMessages(),
    );
  }

  /// 打开 AI 聊天设置页（自带 AppBar 的按钮与外壳顶栏「更多」共用）。
  static void openSettings(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AIChatSettingsPage()),
    );
  }

  @override
  State<AgentChatPage> createState() => _AgentChatPageState();
}

class _AgentChatPageState extends State<AgentChatPage> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _inputController = TextEditingController();
  bool _isSending = false;

  @override
  void dispose() {
    _scrollController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _scrollToBottom() async {
    if (_scrollController.hasClients) {
      await Future.delayed(const Duration(milliseconds: 100));
      final position = _scrollController.position;
      if (position.maxScrollExtent.isFinite) {
        _scrollController.animateTo(
          position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    }
  }

  Future<void> _handleSend(String content) async {
    if (content.trim().isEmpty || _isSending) return;

    final agentProvider = context.read<AgentChatProvider>();

    // 检查是否配置了 API Key
    if (!agentProvider.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('请先配置 API Key'),
          action: SnackBarAction(
            label: '去设置',
            onPressed: _openSettings,
          ),
        ),
      );
      return;
    }

    setState(() {
      _isSending = true;
    });

    _inputController.clear();

    // 发送事件
    await agentProvider.sendEvent(content.trim());

    await _scrollToBottom();

    if (mounted) {
      setState(() {
        _isSending = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final body = Column(
      children: [
        Expanded(
          child: Consumer<AgentChatProvider>(
            builder: (context, agentProvider, child) {
              final messages = agentProvider.messages;

              if (messages.isEmpty) {
                return _buildEmptyState(agentProvider);
              }

              return ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                itemCount: messages.length + (agentProvider.isLoading ? 1 : 0),
                itemBuilder: (context, index) {
                  // 如果正在加载，显示加载指示器
                  if (agentProvider.isLoading && index == messages.length) {
                    return const _LoadingIndicator();
                  }

                  final message = messages[index];
                  return _MessageBubble(
                    message: message,
                    isMe: message.role == 'user',
                  );
                },
              );
            },
          ),
        ),
        _buildInputArea(),
      ],
    );

    // 内嵌模式：外壳已有顶栏与背景，这里只交出主体。
    if (widget.embedded) return body;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: theme.colorScheme.secondaryContainer,
              child: Icon(
                Icons.assistant,
                size: 18,
                color: theme.colorScheme.secondary,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.title, style: const TextStyle(fontSize: 16)),
                  Consumer<AgentChatProvider>(
                    builder: (context, provider, _) {
                      if (provider.isLoading) {
                        return const Text(
                          '处理中...',
                          style: TextStyle(fontSize: 12, color: Colors.blue),
                        );
                      }
                      return Text(
                        provider.isConfigured ? '已连接' : '未配置',
                        style: TextStyle(
                          fontSize: 12,
                          color: provider.isConfigured
                              ? Colors.green
                              : Colors.orange,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings),
            onPressed: _openSettings,
            tooltip: '设置',
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'clear') {
                _showClearDialog();
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'clear',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline, color: Colors.red),
                    SizedBox(width: 8),
                    Text('清空聊天记录'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: body,
    );
  }

  Widget _buildEmptyState(AgentChatProvider provider) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 40,
              backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
              child: Icon(
                Icons.assistant,
                size: 40,
                color: Theme.of(context).colorScheme.secondary,
              ),
            ),
            const SizedBox(height: 16),
            Text('事件记录 Agent', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              provider.isConfigured ? '记录你的事件，我会为你生成分析报告' : '请先配置 API Key',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
              ),
              textAlign: TextAlign.center,
            ),
            if (!provider.isConfigured) ...[
              const SizedBox(height: 24),
            ],
            const SizedBox(height: 32),
            // 快捷提示
            Text(
              '例如：',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _QuickReply(
                  text: '完成了10次深呼吸',
                  onTap: () => _handleSend('完成了10次深呼吸'),
                ),
                _QuickReply(
                  text: '做了30个深蹲',
                  onTap: () => _handleSend('做了30个深蹲，感觉很累，出汗了'),
                ),
                _QuickReply(
                  text: '跑步5公里',
                  onTap: () => _handleSend('今天早上跑步5公里，用时30分钟'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputArea() {
    // 全局 ChatComposer（任务 #65：与 pi 共用一体式胶囊输入条）——
    // 不再自带底色带/投影，外壳画布直接透出来。
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: SafeArea(
        child: ChatComposer(
          controller: _inputController,
          hintText: '描述你的事件...',
          sending: _isSending,
          onSend: () => _handleSend(_inputController.text),
        ),
      ),
    );
  }

  Future<void> _showClearDialog() => AgentChatPage.showClearDialog(context);

  void _openSettings() => AgentChatPage.openSettings(context);
}

class _MessageBubble extends StatelessWidget {
  final AIChatMessage message;
  final bool isMe;

  const _MessageBubble({required this.message, required this.isMe});

  @override
  Widget build(BuildContext context) {
    // 助手消息 = 气泡 + 底部工具行（反馈第 11 轮，豆包参考图同款布局）：
    // 工具行挂在气泡**下方**靠左对齐，重新生成独占行尾。
    if (!isMe) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _bubble(context),
            if (!message.isLoading && message.content.isNotEmpty) ...[
              const SizedBox(height: 6),
              _AssistantToolbar(message: message),
            ],
          ],
        ),
      );
    }

    return Align(
      alignment: Alignment.centerRight,
      child: _bubble(context),
    );
  }

  Widget _bubble(BuildContext context) {
    final theme = Theme.of(context);

    return GestureDetector(
      onLongPress: () {
        Clipboard.setData(ClipboardData(text: message.content));
        AppNotification.show(context, '已复制到剪贴板',
            type: AppNotificationType.success);
      },
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.95,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        // 两侧气泡统一 20 全圆角（豆包参考图同款：不再带缺角尾巴）。
        decoration: BoxDecoration(
          color: isMe
              ? theme.colorScheme.secondary
              : theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20),
        ),
        child: isMe
            ? Text(
                message.content,
                style: const TextStyle(
                  color: Colors.white,
                  height: 1.5,
                ),
              )
            : GetIt.instance<MessageWidgetFactory>().create(
                context,
                AutoTextMessageData(message.content),
              ),
      ),
    );
  }
}

/// 助手气泡下的工具行（反馈第 11 轮）：复制 / 有用 / 无用 / 分享 靠左，
/// 重新生成靠右。芯片规格对齐 FR 规则——中性 onSurface 派生浅底 + 细描边，
/// 选中态（点赞/点踩）强调只由描边与图标色承载，禁止 accent 派生浅底。
class _AssistantToolbar extends StatelessWidget {
  final AIChatMessage message;

  const _AssistantToolbar({required this.message});

  @override
  Widget build(BuildContext context) {
    final agent = context.read<AgentChatProvider>();
    final feedback = message.feedback;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ToolChip(
          icon: Icons.copy_outlined,
          tooltip: '复制',
          onTap: () {
            Clipboard.setData(ClipboardData(text: message.content));
            AppNotification.show(context, '已复制到剪贴板',
                type: AppNotificationType.success);
          },
        ),
        const SizedBox(width: 8),
        _ToolChip(
          icon: Icons.thumb_up_outlined,
          tooltip: '有用',
          selected: feedback == 'up',
          onTap: () => agent.setFeedback(message.id, 'up'),
        ),
        const SizedBox(width: 8),
        _ToolChip(
          icon: Icons.thumb_down_outlined,
          tooltip: '无用',
          selected: feedback == 'down',
          onTap: () => agent.setFeedback(message.id, 'down'),
        ),
        const SizedBox(width: 8),
        _ToolChip(
          icon: Icons.ios_share_outlined,
          tooltip: '分享',
          onTap: () => Share.share(message.content),
        ),
        const Spacer(),
        _ToolChip(
          icon: Icons.replay_outlined,
          tooltip: agent.isLoading
              ? '正在生成中，请稍候'
              : '基于上一条提问重新生成助手回复',
          enabled: !agent.isLoading,
          onTap: () => agent.regenerate(message.id),
        ),
      ],
    );
  }
}

/// 工具行单颗芯片：36×30 圆角 10，中性浅底 + 细描边；选中态描边与图标
/// 换主题色（底色不变）；禁用态整体降透明。
class _ToolChip extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool selected;
  final bool enabled;

  const _ToolChip({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = !enabled
        ? scheme.onSurface.withValues(alpha: 0.3)
        : selected
            ? scheme.primary
            : scheme.onSurfaceVariant;

    return Tooltip(
      message: tooltip,
      child: Opacity(
        opacity: enabled ? 1 : 0.6,
        child: Material(
          color: scheme.onSurface.withValues(alpha: 0.05),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: selected
                  ? scheme.primary
                  : scheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: InkWell(
            onTap: enabled ? onTap : null,
            customBorder: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            child: SizedBox(
              width: 36,
              height: 30,
              child: Icon(icon, size: 18, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoadingIndicator extends StatelessWidget {
  const _LoadingIndicator();

  @override
  Widget build(BuildContext context) {
    return const Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 8),
            Text('Agent 正在处理...'),
          ],
        ),
      ),
    );
  }
}

class _QuickReply extends StatelessWidget {
  final String text;
  final VoidCallback onTap;

  const _QuickReply({required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSecondaryContainer,
            fontSize: 14,
          ),
        ),
      ),
    );
  }
}
