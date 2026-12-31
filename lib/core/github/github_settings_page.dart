import 'package:flutter/material.dart';

import '../../design_tokens/spacing.dart';
import '../theme/context/colors.dart';
import '../ui/global/notification/main.dart';
import '../ui/global/settings/main.dart';
import 'github_icons.dart';
import 'github_token_store.dart';
import 'github_widgets.dart';

/// GitHub Token 设置页 / 首次进入的凭据页。
///
/// 独立成页（而不是塞进首页）——改 token 是低频操作，按 E 序列「设置页和
/// 操作页分离」用一层路由承接。
class GithubSettingsPage extends StatefulWidget {
  const GithubSettingsPage({
    super.key,
    required this.initialToken,
    required this.onTokenChanged,
    this.showBack = true,
  });

  /// 当前已保存的 token（没有则空串）。
  final String initialToken;

  /// 保存 / 清除后回调；null = 已清除。
  final ValueChanged<String?> onTokenChanged;

  /// 作为首页凭据页时为 false（没有可返回的上一页）。
  final bool showBack;

  @override
  State<GithubSettingsPage> createState() => _GithubSettingsPageState();
}

class _GithubSettingsPageState extends State<GithubSettingsPage> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialToken,
  );
  bool _obscure = true;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final token = _controller.text.trim();
    if (token.isEmpty) {
      AppNotification.show(
        context,
        '请先填入 GitHub Personal Access Token',
        type: AppNotificationType.warning,
      );
      return;
    }
    setState(() => _saving = true);
    try {
      await const GithubTokenStore().save(token);
      if (!mounted) return;
      // 先给反馈再回调：回调可能把本页（凭据页形态）替换成首页。
      AppNotification.show(
        context,
        'Token 已保存',
        type: AppNotificationType.success,
      );
      widget.onTokenChanged(token);
      _close();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clear() async {
    await const GithubTokenStore().save('');
    if (!mounted) return;
    _controller.clear();
    AppNotification.show(
      context,
      'Token 已清除',
      type: AppNotificationType.success,
    );
    widget.onTokenChanged(null);
    _close();
  }

  void _close() {
    if (!widget.showBack || !mounted) return;
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final hasToken = widget.initialToken.isNotEmpty;

    return SettingsPageScaffold(
      title: hasToken ? 'GitHub 设置' : '连接 GitHub',
      children: [
        const SettingsSectionHeader('Personal Access Token'),
        SettingsCard(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            AppSpacing.md,
          ),
          children: [
            Row(
              children: [
                GithubIcon(GithubIconName.lock, size: 14, color: c.textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Token 只保存在本机',
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: c.textMuted),
                  ),
                ),
                Tooltip(
                  message:
                      '需要一个带 repo 读取权限的 classic PAT（或 fine-grained '
                      'token 勾选仓库读取）。保存后由首页校验；无效时首页会提示'
                      '「检查 Token」。',
                  child: GithubIcon(
                    GithubIconName.info,
                    size: 15,
                    color: c.textMuted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _controller,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              style: Theme.of(context).textTheme.bodySmall,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'ghp_xxxxxxxxxxxx',
                hintStyle: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: c.textMuted),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.sm,
                ),
                suffixIcon: GithubIconButton(
                  icon: _obscure ? GithubIconName.eye : GithubIconName.eyeOff,
                  tooltip: _obscure ? '显示 Token' : '隐藏 Token',
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: c.outline),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: c.accent),
                ),
              ),
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saving ? null : _save,
                    style: githubLineButtonStyle(context, color: c.accent),
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(hasToken ? '保存 Token' : '保存并进入'),
                  ),
                ),
                if (hasToken) ...[
                  const SizedBox(width: AppSpacing.xs),
                  OutlinedButton(
                    onPressed: _saving ? null : _clear,
                    style: githubLineButtonStyle(context, color: c.danger),
                    child: const Text('清除'),
                  ),
                ],
              ],
            ),
          ],
        ),
        if (!hasToken) SettingsSectionHeader('没有 Token 时'),
        if (!hasToken)
          SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    GithubIcon(
                      GithubIconName.info,
                      size: 15,
                      color: c.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'GitHub 的账号 / 组织 / 私有仓库接口都要求认证，'
                        '本模块不再提供匿名浏览入口。',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: c.textMuted,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}
