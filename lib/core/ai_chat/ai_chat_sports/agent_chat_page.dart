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

/// 语音聊天助手页面（原 Agent 页，已重构为多轮普通聊天 + 实时语音播报）。
class AgentChatPage extends StatefulWidget {
  final String title;

  /// true = 只渲染对话主体（消息列表 + 输入框），不自带 Scaffold / AppBar，
  /// 供「AI 助手」外壳内嵌（顶栏由外壳统一提供，避免双头部）。
  final bool embedded;

  const AgentChatPage({
    super.key,
    this.title = '语音助手',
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

  AgentChatProvider? _provider;
  int _lastMsgLen = -1;
  int _lastContentLen = 0;
  DateTime _lastAutoScroll = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = context.read<AgentChatProvider>();
    if (!identical(p, _provider)) {
      _provider?.removeListener(_onProviderChanged);
      _provider = p..addListener(_onProviderChanged);
    }
  }

  /// 流式输出期间消息内容持续增长：内容变化时跟随滚动到底部（按 200ms 节流）。
  void _onProviderChanged() {
    final p = _provider;
    if (p == null || !mounted) return;
    final len = p.messages.length;
    final contentLen = p.messages.isEmpty ? 0 : p.messages.last.content.length;
    if (len == _lastMsgLen && contentLen == _lastContentLen) return;
    _lastMsgLen = len;
    _lastContentLen = contentLen;
    final now = DateTime.now();
    if (now.difference(_lastAutoScroll).inMilliseconds < 200) return;
    _lastAutoScroll = now;
    _scrollToBottom();
  }

  @override
  void dispose() {
    _provider?.removeListener(_onProviderChanged);
    _scrollController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  Future<void> _scrollToBottom() async {
    if (_scrollController.hasClients) {
      await Future.delayed(const Duration(milliseconds: 100));
      if (!mounted || !_scrollController.hasClients) return;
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
    if (content.trim().isEmpty) return;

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

    _inputController.clear();
    await agentProvider.sendEvent(content.trim());
    await _scrollToBottom();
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
                itemCount: messages.length,
                itemBuilder: (context, index) {
                  final message = messages[index];
                  // 流式回复刚开始、还没有任何文本时显示加载指示器
                  if (message.isLoading && message.content.isEmpty) {
                    return const _LoadingIndicator();
                  }
                  return _MessageBubble(
                    message: message,
                    isMe: message.role == 'user',
                  );
                },
              );
            },
          ),
        ),
        Consumer<AgentChatProvider>(
          builder: (context, provider, _) => _buildInputArea(provider),
        ),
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
                          '正在回复...',
                          style: TextStyle(fontSize: 12, color: Colors.blue),
                        );
                      }
                      if (provider.isSpeaking) {
                        return const Text(
                          '正在朗读...',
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
                Icons.mic_none_rounded,
                size: 40,
                color: Theme.of(context).colorScheme.secondary,
              ),
            ),
            const SizedBox(height: 16),
            Text('语音聊天助手', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              provider.isConfigured
                  ? '随便聊聊吧，回复会流式显示，也可以实时朗读成语音'
                  : '请先配置 API Key（以及可选的语音合成设置）',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
              ),
              textAlign: TextAlign.center,
            ),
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
                  text: '你好，介绍一下你自己',
                  onTap: () => _handleSend('你好，介绍一下你自己'),
                ),
                _QuickReply(
                  text: '讲个笑话',
                  onTap: () => _handleSend('讲个笑话'),
                ),
                _QuickReply(
                  text: '今天适合做什么',
                  onTap: () => _handleSend('今天适合做什么'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputArea(AgentChatProvider provider) {
    // 全局 ChatComposer（与 pi 共用一体式胶囊输入条）：生成中发送键变停止键，
    // 可随时中止流式生成与朗读。
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: SafeArea(
        child: ChatComposer(
          controller: _inputController,
          hintText: '发消息…',
          sending: provider.isLoading,
          onSend: () => _handleSend(_inputController.text),
          onStop: provider.isLoading ? () => provider.stop() : null,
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
    final speaking = agent.isSpeakingMessage(message.id);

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
          icon: speaking ? Icons.volume_up_rounded : Icons.volume_up_outlined,
          tooltip: speaking ? '停止朗读' : '朗读',
          selected: speaking,
          enabled: !agent.isLoading,
          onTap: () => agent.speakMessage(message.id),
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
            Text('正在回复...'),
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
