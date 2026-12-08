import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:provider/provider.dart';
import '../../../services/ai_chat/agent_chat_provider.dart';
import '../../../services/ai_chat/ai_chat_models.dart';
import '../../../services/message_strategy/data/data.dart';
import '../../../services/message_strategy/factory/factory.dart';
import '../../ui/global/dialog/main.dart';
import '../../ui/global/notification/main.dart';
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
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _inputController,
                decoration: InputDecoration(
                  hintText: '描述你的事件...',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                  filled: true,
                  // §0.1：输入框 fillColor 用 lerp 浅主题色
                  fillColor: Color.lerp(
                    Theme.of(context).colorScheme.surface,
                    Theme.of(context).colorScheme.primaryContainer,
                    0.2,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
                maxLines: 4,
                minLines: 1,
                textInputAction: TextInputAction.send,
                onSubmitted: (value) => _handleSend(value),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.secondary,
                shape: BoxShape.circle,
              ),
              child: IconButton(
                onPressed: _isSending
                    ? null
                    : () => _handleSend(_inputController.text),
                icon: _isSending
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send, color: Colors.white),
              ),
            ),
          ],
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
    final theme = Theme.of(context);

    return GestureDetector(
      onLongPress: () {
        Clipboard.setData(ClipboardData(text: message.content));
        AppNotification.show(context, '已复制到剪贴板',
            type: AppNotificationType.success);
      },
      child: Align(
        alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.95,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: isMe
                ? theme.colorScheme.secondary
                : theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: isMe ? const Radius.circular(16) : Radius.zero,
              bottomRight: isMe ? Radius.zero : const Radius.circular(16),
            ),
          ),
          child: isMe
              ? Text(
                  message.content,
                  style: TextStyle(
                    color: isMe ? Colors.white : theme.colorScheme.onSurface,
                  ),
                )
              : GetIt.instance<MessageWidgetFactory>().create(
                  context,
                  AutoTextMessageData(message.content),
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
