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
import 'sicau_sso.dart';

/// 导入请求的注入点：默认走真实远端（http.post 到后端），
/// 测试里注入 fake 后端，不连网。
typedef SicauTimetablePoster = Future<http.Response> Function(String body);

/// 登录成功（拿到 CAS ticket st）后取课表 DSL 的注入点。
///
/// 生产环境这条链路依赖后端（服务器侧有 GBK 解码与教务证书白名单）或桌面端脚本：
/// 教务页是 GBK 编码、且 jiaowu 证书过期（见 .tool/181/REPORT.md），纯 Dart 无法在
/// Android 端直接抓课表。测试注入 fake 返回一段 DSL 文本，即可走通
/// 「拿图 → 用户输入 → 登录 → DSL 回流 → 落库」的闭环。
typedef SicauDslFetcher = Future<String> Function(String st, String semester);

/// 统一身份认证客户端的注入点（默认真实，测试注入 fake）。
typedef SicauSsoClientFactory = SicauSsoClient Function();

/// SICAU 教务系统课表导入对话框
///
/// 学号/密码/学期 通过 [TimetablePrefs] 持久化到 SharedPreferences，
/// 下次打开 dialog 自动填入，避免重复编辑。
///
/// 两条互相独立的取验证码 / 导入路径（fr #181）：
///   1. 后端路径（fr #180，保留不动）：
///      POST http://47.110.80.47:81/api/sicau/timetable 若返回 HTTP 428，
///      body 形如 [error=captcha_required, captcha_id=挑战id,
///      captcha_image_base64=png 字节的 base64]，本对话框显示图片让用户输入后
///      带 captcha_id + captcha_code 重发同一请求。
///   2. 本地直连路径（fr #181，新增，不依赖仓库外后端）：
///      「教务直连取验证码」按钮直接请求统一认证站
///      GET https://auth.sicau.edu.cn/api/v1/captcha 并解密出真实验证码图
///      （见 [SicauSsoClient]），渲染到面板；用户输入后 POST /api/v1/cas/login
///      提交，按服务端文案分型（验证码错 / 凭据错 / 策略拦截）。登录成功后走
///      [SicauDslFetcher] 回流课表 DSL 落库。
///
/// UI 始终显示当前走的是哪条路径（[SicauImportSourceMode]）。
enum SicauImportSourceMode {
  /// 仅后端（默认，未点本地直连时）。
  server,

  /// 本地直连统一认证站（用户已取到本地验证码）。
  local,
}

/// 本地直连登录成功、但课表数据无法在 App 内直接回流时抛出的说明性异常。
///
/// 原因（2027-01-02 实测，见 .tool/181/REPORT.md）：教务课表页是 GBK 编码，
/// 且 jiaowu.sicau.edu.cn 的 TLS 证书已过期（浏览器侧 ERR_CERT_DATE_INVALID），
/// 纯 Dart（Android 端无 dart:io.Process、无 GBK 编解码、无法绕过证书）拿不到课表 HTML。
/// 因此课表 DSL 回流仍需后端（服务器侧做 GBK 解码 + 证书白名单）或桌面端脚本配合；
/// 本对话框的「本地直连」负责把真实验证码图片显示给用户并直连校验登录。
class SicauDslReturnUnavailable implements Exception {
  const SicauDslReturnUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 默认课表回流：App 内无法纯 Dart 抓取（GBK + 证书），如实抛出说明性异常。
///
/// 上层（对话框）把它转成可读提示；注入 [SicauDslFetcher] 可覆盖（后端/桌面脚本/测试）。
Future<String> defaultSicauDslFetcher(String st, String semester) async {
  throw const SicauDslReturnUnavailable(
    '登录已通过，但课表数据需在桌面端/后端回流（教务页 GBK 编码 + 证书过期，App 内无法直取）',
  );
}

class SicauImportDialog extends ConsumerStatefulWidget {
  const SicauImportDialog({
    super.key,
    this.poster,
    this.ssoFactory,
    this.dslFetcher,
  });

  /// 后端路径的请求注入点；null 时用默认远端请求。
  final SicauTimetablePoster? poster;

  /// 本地直连的 SSO 客户端工厂；null 时用真实 [SicauSsoClient]。
  final SicauSsoClientFactory? ssoFactory;

  /// 登录成功后取课表 DSL；null 时用 [defaultSicauDslFetcher]（依赖后端/脚本）。
  final SicauDslFetcher? dslFetcher;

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

  /// 后端下发或本地直连取到的验证码图（null = 当前无验证码面板）。
  Uint8List? _captchaImage;
  String? _captchaId;

  /// 验证码面板图片来源说明（backend428 / sso），用于 UI 显示当前路径。
  String _captchaSource = '';

  /// 当前导入路径：server = 后端 428 契约（fr #180），local = 统一认证站直连（fr #181）。
  SicauImportSourceMode _mode = SicauImportSourceMode.server;

  /// 本地直连的取验证码阶段进行中。
  bool _fetchingCaptcha = false;

  SicauTimetablePoster get _poster =>
      widget.poster ??
      ((body) => http.post(
        Uri.parse(_importUrl),
        headers: const {'Content-Type': 'application/json'},
        body: body,
      ));

  SicauSsoClient? _ssoCached;
  SicauSsoClient get _sso =>
      _ssoCached ??= (widget.ssoFactory ?? SicauSsoClient.new)();

  SicauDslFetcher get _dslFetcher =>
      widget.dslFetcher ?? defaultSicauDslFetcher;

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
    _ssoCached?.close();
    super.dispose();
  }

  /// 主按钮入口：按当前路径分派。
  /// local 且已有本地验证码 → 直连提交登录；否则 → 走后端 428 契约（fr #180）。
  Future<void> _doImport() =>
      (_mode == SicauImportSourceMode.local && _captchaId != null)
      ? _submitLocal()
      : _doImportViaBackend();

  /// 本地路径第一步：直连统一认证站取真实验证码图并渲染（不依赖仓库外后端）。
  Future<void> _fetchLocalCaptcha() async {
    final userId = _userIdCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    final semester = _semesterCtrl.text.trim();
    if (userId.isEmpty || password.isEmpty) {
      setState(() => _error = '学号和密码不能为空');
      return;
    }
    await TimetablePrefs.saveSicauCreds(
      userId: userId,
      password: password,
      semester: semester.isNotEmpty ? semester : TimetablePrefs.defaultSemester,
    );

    setState(() {
      _mode = SicauImportSourceMode.local;
      _fetchingCaptcha = true;
      _loading = false;
      _error = null;
    });

    try {
      final challenge = await _sso.fetchCaptcha();
      if (!mounted) return;
      setState(() {
        _captchaImage = challenge.pngBytes;
        _captchaId = challenge.id;
        _captchaSource = '统一认证站直连';
        _captchaCtrl.clear();
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '取验证码失败: $e');
    } finally {
      if (mounted) setState(() => _fetchingCaptcha = false);
    }
  }

  /// 本地路径第二步：把用户输入的验证码直连提交登录，按服务端文案分型。
  Future<void> _submitLocal() async {
    final userId = _userIdCtrl.text.trim();
    final password = _passwordCtrl.text.trim();
    final semester = _semesterCtrl.text.trim();
    final captchaCode = _captchaCtrl.text.trim();
    if (_captchaId == null) {
      setState(() => _error = '请先点「教务直连取验证码」');
      return;
    }
    if (captchaCode.isEmpty) {
      setState(() => _error = '请输入图片中的验证码');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _sso.submitLogin(
        number: userId,
        password: password,
        captchaId: _captchaId!,
        captchaCode: captchaCode,
      );
      if (!mounted) return;
      switch (result.kind) {
        case SicauLoginKind.success:
          // 登录通过；课表 DSL 回流依赖后端/桌面脚本（见 SicauDslReturnUnavailable）。
          final dsl = await _dslFetcher(
            result.st ?? '',
            semester.isNotEmpty ? semester : TimetablePrefs.defaultSemester,
          );
          if (!mounted) return;
          await _applyDslAndPop(dsl);
          return;
        case SicauLoginKind.captcha:
          // 验证码错：换新图让用户重试；换图成功后保留错误提示（换图失败时保留更具体的取图错误）。
          final tip = result.message.isEmpty ? '验证码错误' : result.message;
          if (mounted) setState(() => _loading = false);
          await _fetchLocalCaptcha();
          if (mounted && _error == null) setState(() => _error = tip);
          return;
        case SicauLoginKind.credential:
          setState(() {
            _loading = false;
            _error = result.message.isEmpty ? '学号或密码错误' : result.message;
          });
          return;
        case SicauLoginKind.policy:
          setState(() {
            _loading = false;
            _error = result.message.isEmpty ? '账号被策略拦截' : result.message;
          });
          return;
        case SicauLoginKind.other:
          setState(() {
            _loading = false;
            _error = result.message.isEmpty ? '登录失败' : result.message;
          });
          return;
      }
    } on SicauDslReturnUnavailable catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
      return;
    } catch (e) {
      if (mounted) setState(() => _loading = false);
      if (mounted) setState(() => _error = '网络错误: $e');
      return;
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  /// 解析后端错误 body 里的可读信息摘要（fr #184）。
  ///
  /// 只认 JSON 对象里常见字段的字符串值（detail/message/msg/error），
  /// 取第一个非空；body 非 JSON 或无字段时返回 null（上层保持原文案）。
  /// 绝不编造内容，也不透传含凭据形状的字段。
  static String? _backendMessage(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final obj = jsonDecode(body);
      if (obj is Map) {
        for (final key in ['detail', 'message', 'msg', 'error']) {
          final v = obj[key];
          if (v is String && v.trim().isNotEmpty) return v.trim();
        }
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  /// 解析 DSL、按格落库并关闭对话框（两条路径共用）。
  Future<void> _applyDslAndPop(String dsl) async {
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
    if (mounted) Navigator.pop(context, result.courses.length);
  }

  Future<void> _doImportViaBackend() async {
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
      final response = await _poster(
        jsonEncode({
          'user_id': userId,
          'password': password,
          if (semester.isNotEmpty) 'semester': semester,
          // 只有收到挑战且用户输入后才带验证码字段，首次请求与旧契约完全一致
          if (_captchaId != null && captchaCode.isNotEmpty) ...{
            'captcha_id': _captchaId,
            'captcha_code': captchaCode,
          },
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final dsl = data['dsl'] as String? ?? '';
        if (!mounted) return;
        await _applyDslAndPop(dsl);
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
            _mode = SicauImportSourceMode.server;
            _captchaImage = base64Decode(b64);
            _captchaId = id;
            _captchaSource = '后端 428 挑战';
            _captchaCtrl.clear();
            _error = null;
          });
        } on FormatException {
          setState(() => _error = '验证码图片数据不是合法 base64');
        } catch (_) {
          setState(() => _error = '验证码挑战响应解析失败');
        }
      } else if (response.statusCode == 401) {
        // fr #184：改前无条件硬编码「学号或密码错误」，把后端真实 detail
        // （#182 实测：登录失败：用户不存在或未激活）盖掉。后端 body 是
        // JSON 时如实转述状态码 + 信息摘要；body 非 JSON 时保持 #180 原文案。
        final detail = _backendMessage(response.body);
        setState(() {
          _error = detail == null
              ? '学号或密码错误'
              : '学号或密码错误（后端 HTTP 401：$detail）';
        });
      } else {
        final detail = _backendMessage(response.body);
        setState(() {
          _error = '导入失败 (HTTP ${response.statusCode})'
              '${detail == null ? '' : '：$detail'}';
        });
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
          child: Container(
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.26),
          ),
        ),
        Center(
          child: Material(
            elevation: 8,
            borderRadius: BorderRadius.circular(20),
            color: theme.colorScheme.surface,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.86,
              ),
              child: Container(
                width: 340,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: TimetableColors.border(context),
                    width: 1,
                  ),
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
                    Flexible(
                      child: SingleChildScrollView(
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
                                fillColor:
                                    theme.colorScheme.surfaceContainerHighest,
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
                                fillColor:
                                    theme.colorScheme.surfaceContainerHighest,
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
                                fillColor:
                                    theme.colorScheme.surfaceContainerHighest,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            // 本地直连路径（fr #181）：不依赖仓库外后端，直连统一认证站取真实验证码图。
                            OutlinedButton.icon(
                              key: const Key('sicau-import-local-fetch-btn'),
                              onPressed: (_loading || _fetchingCaptcha)
                                  ? null
                                  : _fetchLocalCaptcha,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: TimetableColors.accent(
                                  context,
                                ),
                                side: BorderSide(
                                  color: TimetableColors.accent(context),
                                ),
                              ),
                              icon: _fetchingCaptcha
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: TimetableColors.accent(context),
                                      ),
                                    )
                                  : const Icon(Icons.image_search, size: 18),
                              label: Text(
                                _fetchingCaptcha
                                    ? '取验证码中...'
                                    : (_mode == SicauImportSourceMode.local
                                          ? '重新取验证码'
                                          : '教务直连取验证码'),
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
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '验证码来源：$_captchaSource',
                                            key: const Key(
                                              'sicau-import-captcha-source',
                                            ),
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color:
                                                      TimetableColors.textSecondary(
                                                        context,
                                                      ),
                                                ),
                                          ),
                                        ),
                                        if (_mode ==
                                            SicauImportSourceMode.local)
                                          IconButton(
                                            key: const Key(
                                              'sicau-import-captcha-refresh',
                                            ),
                                            tooltip: '换一张验证码',
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed:
                                                _fetchingCaptcha || _loading
                                                ? null
                                                : _fetchLocalCaptcha,
                                            icon: const Icon(
                                              Icons.refresh,
                                              size: 18,
                                            ),
                                          ),
                                      ],
                                    ),
                                    Image.memory(
                                      _captchaImage!,
                                      key: const Key(
                                        'sicau-import-captcha-image',
                                      ),
                                      height: 48,
                                      fit: BoxFit.contain,
                                      gaplessPlayback: true,
                                    ),
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: _captchaCtrl,
                                      key: const Key(
                                        'sicau-import-captcha-field',
                                      ),
                                      keyboardType:
                                          TextInputType.visiblePassword,
                                      decoration: InputDecoration(
                                        labelText: '图形验证码',
                                        hintText: '请输入图片中的验证码',
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        contentPadding:
                                            const EdgeInsets.symmetric(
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
                              // fr #184：改前背景与文字同为 colorScheme.error
                              // （红底红字，对比度 1:1 物理不可读）。改用既有
                              // errorContainer + onErrorContainer token 组合
                              // （与 realtime_call_page 报错条同款），文字完整换行。
                              Container(
                                key: const Key('sicau-import-error-box'),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.errorContainer,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: theme.colorScheme.error,
                                  ),
                                ),
                                child: Text(
                                  _error!,
                                  key: const Key('sicau-import-error-text'),
                                  style: TextStyle(
                                    color: theme.colorScheme.onErrorContainer,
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
                                          color: TimetableColors.accent(
                                            context,
                                          ),
                                        ),
                                      )
                                    : Icon(
                                        Icons.download,
                                        color: TimetableColors.accent(context),
                                      ),
                                label: Text(
                                  _loading
                                      ? '导入中...'
                                      : (_captchaImage == null
                                            ? '从教务系统导入'
                                            : (_mode ==
                                                      SicauImportSourceMode
                                                          .local
                                                  ? '提交验证码登录'
                                                  : '重新提交')),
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
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
