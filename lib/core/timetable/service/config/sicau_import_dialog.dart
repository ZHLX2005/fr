import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../domain/models.dart';
import '../../presentation/timetable_store.dart';
import 'timetable_dsl_parser.dart';
import '../../presentation/timetable_colors.dart';
import '../../../ui/global/button/main.dart';
import 'timetable_prefs.dart';

/// 导入请求的注入点：默认走真实远端（http.post 到后端），
/// 测试里注入 fake 后端，不连网。
typedef SicauTimetablePoster = Future<http.Response> Function(String body);

/// SICAU 教务系统课表导入对话框
///
/// 学号/密码/学期 通过 [TimetablePrefs] 持久化到 SharedPreferences，
/// 下次打开 dialog 自动填入，避免重复编辑。
///
/// 验证码挑战契约（fr #180，后端尚未实现，见 .tool/180/REPORT.md）：
/// POST /api/sicau/timetable 若远端登录教务系统需要图形验证码，返回 HTTP 428，
/// body 形如 [error=captcha_required, captcha_id=挑战id,
/// captcha_image_base64=png 字节的 base64]。
/// 本对话框把图片显示出来让用户输入，用户提交后重发同一请求，
/// 并在请求体里附带 [captcha_id 与 captcha_code] 两个字段。
class SicauImportDialog extends ConsumerStatefulWidget {
  const SicauImportDialog({super.key, this.poster});

  /// 测试注入用；null 时用默认远端请求。
  final SicauTimetablePoster? poster;

  @override
  ConsumerState<SicauImportDialog> createState() => _SicauImportDialogState();
}

class _SicauImportDialogState extends ConsumerState<SicauImportDialog> {
  static const _importUrl = 'http://47.110.80.47:81/api/sicau/timetable';

  final _userIdCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _semesterCtrl = TextEditingController();
  final _captchaCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  /// 后端下发的验证码挑战（null = 未收到挑战，走原导入路径）。
  Uint8List? _captchaImage;
  String? _captchaId;

  SicauTimetablePoster get _poster =>
      widget.poster ?? ((body) => http.post(
            Uri.parse(_importUrl),
            headers: const {'Content-Type': 'application/json'},
            body: body,
          ));

  @override
  void initState() {
    super.initState();
    // 首次 build 前预填（异步）
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final c = await TimetablePrefs.loadSicauCreds();
    if (!mounted) return;
    setState(() {
      _userIdCtrl.text = c.userId;
      _passwordCtrl.text = c.password;
      _semesterCtrl.text = c.semester;
    });
  }

  @override
  void dispose() {
    _userIdCtrl.dispose();
    _passwordCtrl.dispose();
    _semesterCtrl.dispose();
    _captchaCtrl.dispose();
    super.dispose();
  }

  Future<void> _doImport() async {
    final userId = _userIdCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    final semester = _semesterCtrl.text.trim();
    final captchaCode = _captchaCtrl.text.trim();

    if (userId.isEmpty || password.isEmpty) {
      setState(() => _error = '学号和密码不能为空');
      return;
    }

    // 收到验证码挑战后必须带验证码重发，不能空手再打一次
    if (_captchaImage != null && _captchaId != null && captchaCode.isEmpty) {
      setState(() => _error = '请输入图片中的验证码');
      return;
    }

    // 持久化：学号 + 学期 + 密码（密码非空才存，避免误清空）
    await TimetablePrefs.saveSicauCreds(
      userId: userId,
      password: password,
      semester: semester.isNotEmpty ? semester : TimetablePrefs.defaultSemester,
    );

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final response = await _poster(jsonEncode({
        'user_id': userId,
        'password': password,
        if (semester.isNotEmpty) 'semester': semester,
        // 只有收到挑战且用户输入后才带验证码字段，首次请求与旧契约完全一致
        if (_captchaId != null && captchaCode.isNotEmpty) ...{
          'captcha_id': _captchaId,
          'captcha_code': captchaCode,
        },
      }));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final dsl = data['dsl'] as String? ?? '';

        if (dsl.isEmpty) {
          setState(() => _error = '返回的课表为空');
          return;
        }

        final config = ref.read(TimetableStore.configProvider);
        final result = parseDsl(dsl, defaultSlotCount: config.slotsPerDay);

        if (result.courses.isEmpty) {
          setState(() => _error = '解析课程为空');
          return;
        }

        final store = ref.read(TimetableStore.provider.notifier);
        final grouped = <String, List<CourseItem>>{};
        for (final course in result.courses) {
          grouped.putIfAbsent(course.cellKey, () => []).add(course);
        }
        for (final entry in grouped.entries) {
          await store.upsertItems(entry.key, entry.value);
        }

        if (mounted) {
          Navigator.pop(context, result.courses.length);
        }
      } else if (response.statusCode == 428) {
        // 验证码挑战：把图片交给用户，由用户输入（fr #180）
        try {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final b64 = data['captcha_image_base64'] as String?;
          final id = data['captcha_id'] as String?;
          if (b64 == null || b64.isEmpty || id == null || id.isEmpty) {
            setState(() => _error = '验证码挑战响应缺少图片或 id 字段');
            return;
          }
          setState(() {
            _captchaImage = base64Decode(b64);
            _captchaId = id;
            _captchaCtrl.clear();
            _error = null;
          });
        } on FormatException {
          setState(() => _error = '验证码图片数据不是合法 base64');
        } catch (_) {
          setState(() => _error = '验证码挑战响应解析失败');
        }
      } else if (response.statusCode == 401) {
        setState(() => _error = '学号或密码错误');
      } else {
        setState(() => _error = '导入失败 (HTTP ${response.statusCode})');
      }
    } catch (e) {
      setState(() => _error = '网络错误: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Stack(
      children: [
        GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Container(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.26)),
        ),
        Center(
          child: Material(
            elevation: 8,
            borderRadius: BorderRadius.circular(20),
            color: theme.colorScheme.surface,
            child: Container(
              width: 340,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: TimetableColors.border(context), width: 1),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: theme.colorScheme.outline,
                              width: 1,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.school,
                                size: 16,
                                color: theme.colorScheme.outline,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'SICAU 导入',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: TimetableColors.textPrimary(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: Icon(Icons.close),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _userIdCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: '学号',
                            hintText: '如 202300000',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            filled: true,
                            fillColor: theme.colorScheme.surfaceContainerHighest,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passwordCtrl,
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: '密码',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            filled: true,
                            fillColor: theme.colorScheme.surfaceContainerHighest,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _semesterCtrl,
                          decoration: InputDecoration(
                            labelText: '学期（可选）',
                            hintText: '2025-2026-2',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            filled: true,
                            fillColor: theme.colorScheme.surfaceContainerHighest,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                          ),
                        ),
                        if (_captchaImage != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            key: const Key('sicau-import-captcha-panel'),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: theme.colorScheme.outline,
                                width: 1,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Image.memory(
                                  _captchaImage!,
                                  key: const Key('sicau-import-captcha-image'),
                                  height: 48,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: _captchaCtrl,
                                  key: const Key('sicau-import-captcha-field'),
                                  keyboardType: TextInputType.visiblePassword,
                                  decoration: InputDecoration(
                                    labelText: '图形验证码',
                                    hintText: '请输入图片中的验证码',
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.error,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Theme.of(context).colorScheme.error),
                            ),
                            child: Text(
                              _error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _loading ? null : _doImport,
                            style: EmphasisButton.borderEmphasis(
                              context,
                              color: TimetableColors.accent(context),
                            ),
                            icon: _loading
                                ? SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: TimetableColors.accent(context),
                                    ),
                                  )
                                : Icon(Icons.download, color: TimetableColors.accent(context)),
                            label: Text(
                              _loading
                                  ? '导入中...'
                                  : (_captchaImage != null ? '重新提交' : '从教务系统导入'),
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: TimetableColors.accent(context),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
