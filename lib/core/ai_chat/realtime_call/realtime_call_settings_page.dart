import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../ui/global/button/main.dart';
import '../../ui/global/notification/main.dart';
import '../../ui/global/settings/main.dart';
import 'realtime_call_config.dart';
import 'realtime_call_provider.dart';

/// 实时通话设置页：火山引擎豆包实时语音 3.0（Seeduplex 全双工）客户端配置。
///
/// 设置项对照官方 Seeduplex Web Demo 的设置面板：
///  - API Key / Dialog ID（生成 UUID，留空 = 新上下文，填已有 ID = 继承上下文）
///  - 音色列表与选择（官方 5 个内置音色 + 自维护的复刻音色 S_...）
///  - 语速 speed / 音量 loudness（-50..100，可归零）
///  - 声音复刻：添加 / 移除复刻音色 ID
///  - 自定义 SP（System prompt）+ 恢复默认 + 示例提示词（demo 提示词）
///  - 高级：开启唱歌、联网搜索（类型 + 搜索 API Key）
///
/// 另外补充了 Web Demo 由服务端注入、客户端必须自填的项：WebSocket 地址与模型版本。
class RealtimeCallSettingsPage extends StatefulWidget {
  /// true = 作为 AI 外壳正文主卡的一页（顶栏由外壳提供），自己补灰底画布。
  final bool embedded;

  const RealtimeCallSettingsPage({super.key, this.embedded = false});

  @override
  State<RealtimeCallSettingsPage> createState() =>
      _RealtimeCallSettingsPageState();
}

class _RealtimeCallSettingsPageState extends State<RealtimeCallSettingsPage> {
  bool _initialized = false;

  late TextEditingController _apiKeyController;
  late TextEditingController _endpointController;
  late TextEditingController _modelController;
  late TextEditingController _dialogIdController;
  late TextEditingController _instructionsController;
  late TextEditingController _webSearchApiKeyController;

  String _voiceId = RealtimeCallConfig.defaultVoice;
  List<RealtimeVoicePreset> _customVoices = [];
  int _speed = 0;
  int _loudness = 0;
  bool _enableMusic = true;
  bool _enableWebSearch = false;
  String _webSearchType = RealtimeCallConfig.defaultWebSearchType;
  bool _obscureApiKey = true;
  bool _isSaving = false;

  @override
  void dispose() {
    // 控制器惰性初始化：外壳 IndexedStack 预构建时可能尚未拿到设置
    if (_initialized) {
      _apiKeyController.dispose();
      _endpointController.dispose();
      _modelController.dispose();
      _dialogIdController.dispose();
      _instructionsController.dispose();
      _webSearchApiKeyController.dispose();
    }
    super.dispose();
  }

  void _initControllers(RealtimeCallProvider provider) {
    if (_initialized) return;
    _initialized = true;
    final c = provider.config;
    _apiKeyController = TextEditingController(text: c.apiKey);
    _endpointController = TextEditingController(text: c.endpoint);
    _modelController = TextEditingController(text: c.model);
    _dialogIdController = TextEditingController(text: c.dialogId);
    _instructionsController = TextEditingController(text: c.instructions);
    _webSearchApiKeyController = TextEditingController(text: c.webSearchApiKey);
    _voiceId = c.voice.trim().isEmpty ? RealtimeCallConfig.defaultVoice : c.voice;
    _customVoices = List.of(c.customVoices);
    _speed = c.clampedSpeed;
    _loudness = c.clampedLoudness;
    _enableMusic = c.enableMusic;
    _enableWebSearch = c.enableWebSearch;
    _webSearchType = c.normalizedWebSearchType;
  }

  RealtimeCallConfig _currentConfig() {
    return RealtimeCallConfig(
      apiKey: _apiKeyController.text.trim(),
      endpoint: _endpointController.text.trim(),
      model: _modelController.text.trim(),
      voice: _voiceId,
      speed: _speed,
      loudness: _loudness,
      instructions: _instructionsController.text,
      dialogId: _dialogIdController.text.trim(),
      enableMusic: _enableMusic,
      enableWebSearch: _enableWebSearch,
      webSearchType: _webSearchType,
      webSearchApiKey: _webSearchApiKeyController.text.trim(),
      customVoices: List.unmodifiable(_customVoices),
    );
  }

  Future<void> _save(RealtimeCallProvider provider) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      await provider.updateConfig(_currentConfig());
      if (!mounted) return;
      AppNotification.show(
        context,
        provider.isInCall ? '实时通话设置已保存，下次通话生效' : '实时通话设置已保存',
        type: AppNotificationType.success,
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  // ── 音色 ────────────────────────────────────────────────────────────────

  bool _isKnownVoice(String id) {
    for (final v in RealtimeCallConfig.builtinVoices) {
      if (v.id == id) return true;
    }
    for (final v in _customVoices) {
      if (v.id == id) return true;
    }
    return false;
  }

  String _labelOfVoice(String id) {
    for (final v in RealtimeCallConfig.builtinVoices) {
      if (v.id == id) return v.label;
    }
    for (final v in _customVoices) {
      if (v.id == id) return v.label;
    }
    return id;
  }

  Future<void> _pickVoice() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.72,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                  child: Text(
                    '选择音色',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const _SheetSectionLabel('官方音色'),
                for (final voice in RealtimeCallConfig.builtinVoices)
                  _VoiceOptionTile(
                    voice: voice,
                    selected: voice.id == _voiceId,
                    onTap: () => Navigator.pop(sheetContext, voice.id),
                  ),
                if (_customVoices.isNotEmpty) ...[
                  const _SheetSectionLabel('复刻音色'),
                  for (final voice in _customVoices)
                    _VoiceOptionTile(
                      voice: voice,
                      selected: voice.id == _voiceId,
                      onTap: () => Navigator.pop(sheetContext, voice.id),
                    ),
                ],
                if (!_isKnownVoice(_voiceId)) ...[
                  const _SheetSectionLabel('当前音色'),
                  _VoiceOptionTile(
                    voice: RealtimeVoicePreset(
                      id: _voiceId,
                      label: _labelOfVoice(_voiceId),
                    ),
                    selected: true,
                    onTap: () => Navigator.pop(sheetContext, _voiceId),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (selected != null && mounted) {
      setState(() => _voiceId = selected);
    }
  }

  Future<void> _addCustomVoice() async {
    final added = await showDialog<RealtimeVoicePreset>(
      context: context,
      builder: (_) => _AddVoiceDialog(existingIds: {
        for (final v in RealtimeCallConfig.builtinVoices) v.id,
        for (final v in _customVoices) v.id,
      }),
    );
    if (added != null && mounted) {
      setState(() {
        _customVoices = [..._customVoices, added];
        _voiceId = added.id;
      });
    }
  }

  void _removeCustomVoice(RealtimeVoicePreset voice) {
    setState(() {
      _customVoices = _customVoices.where((v) => v.id != voice.id).toList();
      if (_voiceId == voice.id) {
        _voiceId = RealtimeCallConfig.defaultVoice;
      }
    });
  }

  // ── 提示词 ──────────────────────────────────────────────────────────────

  void _applyPrompt(String prompt) {
    setState(() => _instructionsController.text = prompt);
  }

  // ── 构建 ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final body = Consumer<RealtimeCallProvider>(
      builder: (context, provider, _) {
        if (provider.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        _initControllers(provider);
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            // ── 连接与鉴权 ──
            const SettingsSectionHeader('连接与鉴权'),
            SettingsCard(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              children: [
                TextField(
                  controller: _apiKeyController,
                  obscureText: _obscureApiKey,
                  decoration: InputDecoration(
                    labelText: 'API Key *',
                    hintText: '火山引擎控制台 > API Key 管理',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.key),
                    suffixIcon: IconButton(
                      tooltip: _obscureApiKey ? '显示 Key' : '隐藏 Key',
                      icon: Icon(
                        _obscureApiKey
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                      ),
                      onPressed: () =>
                          setState(() => _obscureApiKey = !_obscureApiKey),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _endpointController,
                  decoration: const InputDecoration(
                    labelText: 'WebSocket 地址',
                    hintText: RealtimeCallConfig.defaultEndpoint,
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _modelController,
                  decoration: const InputDecoration(
                    labelText: '模型',
                    hintText: RealtimeCallConfig.defaultModel,
                    helperText: 'Seeduplex 全双工固定版本号 1.2.6.1',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.memory),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _dialogIdController,
                  decoration: InputDecoration(
                    labelText: 'Dialog ID',
                    hintText: '为空则创建新上下文；填写已有 ID 可继承上下文',
                    helperText: '接续历史对话时传入（协议字段 session.id）',
                    border: const OutlineInputBorder(),
                    prefixIcon: const Icon(Icons.tag),
                    suffixIcon: IconButton(
                      tooltip: '生成 UUID',
                      icon: const Icon(Icons.auto_fix_high),
                      onPressed: () => setState(
                        () => _dialogIdController.text = const Uuid().v4(),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // ── 音色与语音 ──
            const SettingsSectionHeader('音色与语音'),
            SettingsCard(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.record_voice_over_outlined),
                  title: const Text('音色'),
                  subtitle: Text(
                    '${_labelOfVoice(_voiceId)} · $_voiceId',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _pickVoice,
                ),
                const SizedBox(height: 4),
                _SliderRow(
                  label: '语速 speed',
                  value: _speed,
                  min: RealtimeCallConfig.minSpeed,
                  max: RealtimeCallConfig.maxSpeed,
                  onChanged: (v) => setState(() => _speed = v),
                ),
                _SliderRow(
                  label: '音量 loudness',
                  value: _loudness,
                  min: RealtimeCallConfig.minLoudness,
                  max: RealtimeCallConfig.maxLoudness,
                  onChanged: (v) => setState(() => _loudness = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('开启唱歌能力'),
                  subtitle: Text(
                    RealtimeCallConfig.supportsMusicForVoice(_voiceId)
                        ? '官方主推音色（VV / 小荷 / 云舟 / 小天）唱歌效果较好'
                        : '当前音色不支持唱歌，开启也不会生效',
                  ),
                  value: _enableMusic,
                  onChanged: (v) => setState(() => _enableMusic = v),
                ),
                const Divider(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '复刻音色',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _addCustomVoice,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('添加复刻音色'),
                    ),
                  ],
                ),
                if (_customVoices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '还没有添加复刻音色。声音复刻完成后，把 S_ 开头的音色 ID 加进来即可在内置音色之外选用。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  )
                else
                  for (final voice in _customVoices)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(
                        voice.id == _voiceId
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: voice.id == _voiceId
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      title: Text(voice.label),
                      subtitle: Text(voice.id),
                      onTap: () => setState(() => _voiceId = voice.id),
                      trailing: IconButton(
                        tooltip: '移除复刻音色',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _removeCustomVoice(voice),
                      ),
                    ),
              ],
            ),

            // ── 系统提示词 ──
            const SettingsSectionHeader('系统提示词（自定义 SP）'),
            SettingsCard(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'System prompt',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _applyPrompt(
                        RealtimeCallConfig.defaultInstructions,
                      ),
                      child: const Text('恢复默认'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                TextField(
                  controller: _instructionsController,
                  minLines: 8,
                  maxLines: 14,
                  decoration: const InputDecoration(
                    hintText: '描述角色、说话风格和回答规范…',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '示例提示词（点一下填入，可继续修改）',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in RealtimeCallConfig.demoPrompts)
                      ChoiceChip(
                        label: Text(preset.label),
                        selected:
                            _instructionsController.text.trim() == preset.prompt.trim(),
                        onSelected: (_) => _applyPrompt(preset.prompt),
                      ),
                  ],
                ),
              ],
            ),

            // ── 高级 ──
            const SettingsSectionHeader('高级（可选）'),
            SettingsCard(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('开启联网搜索'),
                  subtitle: const Text('需先在火山控制台开通融合信息搜索 API，按次计费'),
                  value: _enableWebSearch,
                  onChanged: (v) => setState(() => _enableWebSearch = v),
                ),
                if (_enableWebSearch) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey(_webSearchType),
                    initialValue: _webSearchType,
                    decoration: const InputDecoration(
                      labelText: '联网类型',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.travel_explore),
                    ),
                    items: [
                      for (final t in RealtimeCallConfig.webSearchTypes)
                        DropdownMenuItem(value: t, child: Text(t)),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _webSearchType = value);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _webSearchApiKeyController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: '搜索 API Key',
                      hintText: '联网类型需要 key 时填写',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.key_outlined),
                    ),
                  ),
                ],
              ],
            ),

            // ── 说明 ──
            const SettingsSectionHeader('说明'),
            SettingsCard(
              padding: const EdgeInsets.all(16),
              children: const [
                Text(
                  '1. 所有配置只保存在本机，通话时直连火山引擎 WebSocket 网关（X-Api-Key 鉴权），不经过自建服务端。',
                  style: TextStyle(fontSize: 13),
                ),
                SizedBox(height: 4),
                Text(
                  '2. 修改后重新开始通话生效；音色列表、复刻音色可用性由火山控制台提供。',
                  style: TextStyle(fontSize: 13),
                ),
                SizedBox(height: 4),
                Text(
                  '3. 实时语音按火山实时语音模型计费（按 token，静音也计费），可在控制台查看用量。',
                  style: TextStyle(fontSize: 13),
                ),
              ],
            ),

            // 保存按钮
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: OutlinedButton.icon(
                onPressed: _isSaving ? null : () => _save(provider),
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

    if (widget.embedded) {
      return ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: body,
      );
    }

    return SettingsPageScaffold(
      title: '实时通话设置',
      actions: [
        Consumer<RealtimeCallProvider>(
          builder: (context, provider, _) => TextButton.icon(
            onPressed: _isSaving ? null : () => _save(provider),
            icon: _isSaving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            label: Text(_isSaving ? '保存中...' : '保存'),
          ),
        ),
      ],
      body: body,
    );
  }
}

// ── 子组件 ──────────────────────────────────────────────────────────────

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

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
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '$value',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextButton(
              onPressed: value == 0 ? null : () => onChanged(0),
              child: const Text('归零'),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max).toDouble(),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: max - min,
          label: '$value',
          onChanged: (v) => onChanged(v.round()),
        ),
      ],
    );
  }
}

class _SheetSectionLabel extends StatelessWidget {
  const _SheetSectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _VoiceOptionTile extends StatelessWidget {
  const _VoiceOptionTile({
    required this.voice,
    required this.selected,
    required this.onTap,
  });

  final RealtimeVoicePreset voice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: Text(voice.label),
      subtitle: Text(
        voice.description.isEmpty ? voice.id : '${voice.id}\n${voice.description}',
      ),
      isThreeLine: voice.description.isNotEmpty,
      onTap: onTap,
    );
  }
}

class _AddVoiceDialog extends StatefulWidget {
  const _AddVoiceDialog({required this.existingIds});

  final Set<String> existingIds;

  @override
  State<_AddVoiceDialog> createState() => _AddVoiceDialogState();
}

class _AddVoiceDialogState extends State<_AddVoiceDialog> {
  final TextEditingController _idController = TextEditingController();
  final TextEditingController _labelController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _idController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  void _submit() {
    final id = _idController.text.trim();
    final label = _labelController.text.trim();
    if (id.isEmpty) {
      setState(() => _errorText = '请填写音色 ID');
      return;
    }
    if (!RealtimeCallConfig.cloneVoiceIdPattern.hasMatch(id)) {
      setState(() => _errorText = '复刻音色 ID 需以 S_ 或 S- 开头');
      return;
    }
    if (widget.existingIds.contains(id)) {
      setState(() => _errorText = '这个音色已经在列表里了');
      return;
    }
    Navigator.pop(
      context,
      RealtimeVoicePreset(
        id: id,
        label: label.isEmpty ? id : label,
        description: '复刻音色',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('添加复刻音色'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _idController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '音色 ID',
              hintText: '例如 S_NgBII80P1',
              errorText: _errorText,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _labelController,
            decoration: const InputDecoration(
              labelText: '显示名称（可选）',
              hintText: '例如 伊利',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '声音复刻完成后，在火山控制台「音色复刻」里可以拿到 S_ 开头的音色 ID。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('添加'),
        ),
      ],
    );
  }
}