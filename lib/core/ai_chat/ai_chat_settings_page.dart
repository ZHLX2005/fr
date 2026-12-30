import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/ai_chat/agent_chat_provider.dart';
import '../../services/ai_chat/ai_chat_models.dart';
import '../../services/ai_chat/ai_chat_provider.dart';
import '../../services/ai_chat/tts/minimax_tts_client.dart';
import '../../services/ai_chat/tts/tts_config.dart';
import '../ui/global/button/main.dart';
import '../ui/global/notification/main.dart';
import '../ui/global/settings/main.dart';

/// AI 聊天设置页面（LLM 供应商配置 + MiniMax TTS 语音合成配置）。
///
/// 所有密钥都由客户端保存并随请求上传，服务端不落库；数据库配置（旧的运动
/// 事件记录 Agent 遗留）已整体移除。
class AIChatSettingsPage extends StatefulWidget {
  /// true = 不自带 Scaffold/AppBar，只交出滚动主体（灰底由宿主画布负责），
  /// 供「AI 助手」设置聚合页 Tab 内嵌；页尾「保存设置」按钮保留。
  final bool embedded;

  const AIChatSettingsPage({super.key, this.embedded = false});

  @override
  State<AIChatSettingsPage> createState() => _AIChatSettingsPageState();
}

class _AIChatSettingsPageState extends State<AIChatSettingsPage> {
  late TextEditingController _apiKeyController;
  late TextEditingController _modelController;
  late TextEditingController _baseURLController;

  /// TTS（MiniMax）
  late TextEditingController _ttsTokenPlanController;
  late TextEditingController _ttsApiKeyController;
  late TextEditingController _ttsBaseUrlController;
  late TextEditingController _ttsVoiceIdController;

  bool _isInit = false;
  bool _isSaving = false;
  bool _ttsEnabled = false;
  bool _ttsBackgroundOutput = false;
  bool _isLoadingVoices = false;

  // 本地状态，跟踪当前选择
  String _selectedType = 'claude';
  String _selectedTtsModel = TtsConfig.defaultModel;

  @override
  void dispose() {
    // 控制器是惰性建的（首次拿到设置后才建）。作为外壳正文的一页被
    // IndexedStack 预构建时，可能还没加载完设置就被销毁 —— 未初始化时
    // 碰 late 字段会抛 LateInitializationError。
    if (_isInit) {
      _apiKeyController.dispose();
      _modelController.dispose();
      _baseURLController.dispose();
      _ttsTokenPlanController.dispose();
      _ttsApiKeyController.dispose();
      _ttsBaseUrlController.dispose();
      _ttsVoiceIdController.dispose();
    }
    super.dispose();
  }

  void _initControllers(AIChatProvider provider) {
    if (_isInit) return;
    _isInit = true;

    final s = provider.settings;
    final t = provider.ttsSettings;
    _apiKeyController = TextEditingController(text: s.apiKey);
    _modelController = TextEditingController(text: s.model);
    _baseURLController = TextEditingController(text: s.baseURL);
    _ttsTokenPlanController = TextEditingController(text: t.tokenPlanKey);
    _ttsApiKeyController = TextEditingController(text: t.apiKey);
    _ttsBaseUrlController = TextEditingController(
      text: t.baseUrl.isEmpty ? TtsConfig.defaultBaseUrl : t.baseUrl,
    );
    _ttsVoiceIdController = TextEditingController(text: t.voiceId);
    _selectedType = s.type.isNotEmpty ? s.type : 'claude';
    _selectedTtsModel = t.model.isNotEmpty ? t.model : TtsConfig.defaultModel;
    _ttsEnabled = t.enabled;
    _ttsBackgroundOutput = t.backgroundOutput;
  }

  TtsConfig _currentTtsFromForm() {
    return TtsConfig(
      enabled: _ttsEnabled,
      backgroundOutput: _ttsBackgroundOutput,
      tokenPlanKey: _ttsTokenPlanController.text.trim(),
      apiKey: _ttsApiKeyController.text.trim(),
      baseUrl: _ttsBaseUrlController.text.trim(),
      model: _selectedTtsModel,
      voiceId: _ttsVoiceIdController.text.trim(),
    );
  }

  Future<void> _saveSettings() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      final provider = context.read<AIChatProvider>();
      final newSettings = AISettings(
        apiKey: _apiKeyController.text,
        model: _modelController.text,
        baseURL: _baseURLController.text,
        type: _selectedType,
      );
      await provider.updateSettings(newSettings);
      await provider.updateTtsSettings(_currentTtsFromForm());

      // 通知 AgentChatProvider 刷新设置（LLM + TTS）
      if (mounted) {
        await context.read<AgentChatProvider>().refreshSettings();
      }

      if (mounted) {
        AppNotification.show(context, '设置已保存',
            type: AppNotificationType.success);
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _pickVoice() async {
    if (_isLoadingVoices) return;
    final candidate = _currentTtsFromForm();
    if (candidate.orderedKeys.isEmpty) {
      AppNotification.show(context, '请先填写 TokenPlan Key 或 API Key',
          type: AppNotificationType.warning);
      return;
    }
    setState(() => _isLoadingVoices = true);
    try {
      final client = MiniMaxTtsClient();
      final voices = await client.listVoices(candidate);
      client.close();
      if (!mounted) return;
      if (voices.isEmpty) {
        AppNotification.show(context, '没有查到可用音色',
            type: AppNotificationType.warning);
        return;
      }
      final picked = await showDialog<TtsVoice>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('选择音色'),
          children: [
            SizedBox(
              width: double.maxFinite,
              height: 360,
              child: ListView.builder(
                itemCount: voices.length,
                itemBuilder: (_, i) {
                  final v = voices[i];
                  return ListTile(
                    dense: true,
                    title: Text(v.voiceId),
                    subtitle: Text('${v.type} · ${v.name}'),
                    onTap: () => Navigator.pop(ctx, v),
                  );
                },
              ),
            ),
          ],
        ),
      );
      if (picked != null && mounted) {
        setState(() {
          _ttsVoiceIdController.text = picked.voiceId;
        });
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(context, '获取音色失败: $e',
            type: AppNotificationType.error);
      }
    } finally {
      if (mounted) setState(() => _isLoadingVoices = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final body = Consumer<AIChatProvider>(
      builder: (context, provider, _) {
        if (provider.isLoadingSettings) {
          return const Center(child: CircularProgressIndicator());
        }

        _initControllers(provider);

        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            // ── 模型 ──
            const SettingsSectionHeader('模型'),
            SettingsCard(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              children: [
                // API Key
                TextField(
                  controller: _apiKeyController,
                  decoration: const InputDecoration(
                    labelText: 'API Key *',
                    hintText: '请输入您的 API Key',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.key),
                  ),
                  obscureText: true,
                ),
                const SizedBox(height: 12),

                // 模型类型
                DropdownButtonFormField<String>(
                  key: ValueKey(_selectedType),
                  initialValue: _selectedType,
                  decoration: const InputDecoration(
                    labelText: '模型类型',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.model_training),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'claude', child: Text('Claude')),
                    DropdownMenuItem(value: 'chatgpt', child: Text('OpenAI 兼容')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _selectedType = value);
                    }
                  },
                ),
                const SizedBox(height: 12),

                // Model
                TextField(
                  controller: _modelController,
                  decoration: const InputDecoration(
                    labelText: '模型名称 (可选)',
                    hintText: '如: claude-3-5-sonnet-20241022',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.psychology),
                  ),
                ),
                const SizedBox(height: 12),

                // Base URL
                TextField(
                  controller: _baseURLController,
                  decoration: const InputDecoration(
                    labelText: '自定义 Base URL (可选)',
                    hintText: '如: https://api.anthropic.com',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link),
                  ),
                ),
              ],
            ),

            // ── 语音合成（MiniMax TTS）──
            const SettingsSectionHeader('语音合成（MiniMax）'),
            SettingsCard(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('回复语音朗读'),
                  subtitle: const Text('开启后助手回复会边生成边合成语音并播放'),
                  value: _ttsEnabled,
                  onChanged: (v) => setState(() => _ttsEnabled = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('后台语音输出'),
                  subtitle: const Text('开启后语音走动全局：退出 App / 锁屏仍会继续播报当前回复（Android 前台服务）'),
                  value: _ttsBackgroundOutput,
                  onChanged: (v) => setState(() => _ttsBackgroundOutput = v),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _ttsTokenPlanController,
                  decoration: const InputDecoration(
                    labelText: 'TokenPlan 订阅密钥 (sk-cp-…)',
                    hintText: '优先使用，走套餐额度',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.vpn_key_outlined),
                  ),
                  obscureText: true,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _ttsApiKeyController,
                  decoration: const InputDecoration(
                    labelText: 'MiniMax API Key (sk-api-…)',
                    hintText: '订阅密钥不可用时回退',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.key_outlined),
                  ),
                  obscureText: true,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _ttsBaseUrlController,
                  decoration: const InputDecoration(
                    labelText: 'TTS Base URL',
                    hintText: TtsConfig.defaultBaseUrl,
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.cloud_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey(_selectedTtsModel),
                  initialValue: _selectedTtsModel,
                  decoration: const InputDecoration(
                    labelText: 'TTS 模型',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.record_voice_over),
                  ),
                  items: [
                    for (final m in TtsConfig.availableModels)
                      DropdownMenuItem(value: m, child: Text(m)),
                    if (!TtsConfig.availableModels.contains(_selectedTtsModel))
                      DropdownMenuItem(
                          value: _selectedTtsModel, child: Text(_selectedTtsModel)),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _selectedTtsModel = value);
                    }
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _ttsVoiceIdController,
                        decoration: const InputDecoration(
                          labelText: '音色 voiceId',
                          hintText: '如 voiceclone_... 或系统音色',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.graphic_eq),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _isLoadingVoices ? null : _pickVoice,
                      child: _isLoadingVoices
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('选择音色'),
                    ),
                  ],
                ),
              ],
            ),

            // ── 说明 ──
            const SettingsSectionHeader('说明'),
            SettingsCard(
              padding: const EdgeInsets.all(16),
              children: const [
                Text('1. 点击右上角保存或下方按钮保存设置',
                    style: TextStyle(fontSize: 13)),
                Text('2. 模型与 TTS 密钥都由客户端上传，服务端不保存',
                    style: TextStyle(fontSize: 13)),
                Text('3. 对话会话与历史保存在服务端（需先统一登录）',
                    style: TextStyle(fontSize: 13)),
                Text('4. 后台语音输出为 Android 专属能力，开启后退出 App 仍会播报',
                    style: TextStyle(fontSize: 13)),
              ],
            ),

            // 保存按钮（页尾动作，画布级排版对齐卡片外距）
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: OutlinedButton.icon(
                onPressed: _isSaving ? null : _saveSettings,
                icon: _isSaving
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: scheme.tertiary,
                        ),
                      )
                    : const Icon(Icons.save),
                label: Text(_isSaving ? '保存中...' : '保存设置'),
                style: EmphasisButton.borderEmphasis(
                  context,
                  color: scheme.tertiary,
                ).copyWith(
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );

    // 内嵌模式：宿主已有画布与顶栏，只交出滚动主体。
    if (widget.embedded) return body;

    // 设置页骨架配方（SettingsPageScaffold 家族，灰底画布 + 卡面 surface）。
    return SettingsPageScaffold(
      title: 'AI 聊天设置',
      actions: [
        TextButton.icon(
          onPressed: _isSaving ? null : _saveSettings,
          icon: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check),
          label: Text(_isSaving ? '保存中...' : '保存'),
        ),
      ],
      body: body,
    );
  }
}
