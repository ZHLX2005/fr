import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../api/mnws/mnws.dart';
import '../../../../api/mnws/nxkn/nxkn_api.dart';
import '../../../../core/note/composer/md_composer.dart'
    show MdListContinuation;
import '../../../../core/ui/global/nav/main.dart';
import '../../../../core/ui/global/swipe_shell/main.dart';
import '../../../../design_tokens/radius.dart';
import '../../../../design_tokens/spacing.dart';
import 'nxkn_icons.dart';
import 'nxkn_markdown.dart';
import 'nxkn_markdown_edits.dart';
import 'nxkn_markdown_image.dart';

/// nx-kn 笔记编辑容器页（fr 原生 · 手机 / 桌面同一份代码）。
///
/// 外壳复用 AI 助手的外层容器 [SwipeRevealShell]：
///
///   · 侧栏（`sideBuilder`）= **目录模块** —— vault 选择、目录翻阅、
///     新建笔记 / 新建目录、重命名 / 移动、删除（回收站 / 彻底）、红链扫描；
///   · 主卡（`mainBuilder`）= **正文编辑** —— 全文读写（乐观锁 `expectedSha256`）、
///     Markdown 编辑工具条 / 预览（双链与 vault 图片内联渲染）、
///     附件预览、RPress 红链修复、AI 触发按钮。
///
/// 每个动作打的是 nx-kn 的同一批 HTTP 接口（`obsidian.vaults/tree/note/write/
/// mkdir/move/delete/asset/repair/ai` + `settings.get/set`），与 Web 编辑页
/// （`#/notes`）及 CLI 同源；AI 命令由 nx-kn 的 `settings.aiCommand` 决定，
/// fr 只负责「点一下、传 prompt / 当前文件」。
class NxKnNotesPage extends ConsumerStatefulWidget {
  /// 目标 PC 上的 nx-kn（哪台电脑、哪个 bridge）。
  final MnWsAppTarget target;

  const NxKnNotesPage({super.key, required this.target});

  @override
  ConsumerState<NxKnNotesPage> createState() => _NxKnNotesPageState();
}

class _NxKnNotesPageState extends ConsumerState<NxKnNotesPage> {
  final SwipeRevealShellController _shell = SwipeRevealShellController();
  late final NxKnApi _api = NxKnApi(pc: widget.target.bridgeId);
  final TextEditingController _draft = TextEditingController();
  final TextEditingController _aiCommandDraft = TextEditingController();
  final FocusNode _editorFocus = FocusNode();

  /// 正文在「编辑（源码）」与「预览（渲染）」之间切换。
  bool _preview = false;

  /// 主卡当前展示「设置」还是笔记（设置从侧栏进入，点完成或系统返回回到笔记）。
  bool _showSettings = false;

  /// vault 图片字节缓存（key = vault|笔记|已解码图片路径）。同一张图在
  /// 多次切预览 / 重绘时不重复经桥取；取失败的不缓存，让「重试」真的重取。
  final Map<String, Future<Uint8List?>> _imageCache = {};

  List<NxKnVault> _vaults = const [];
  String? _vault;
  String _dir = '';
  List<NxKnEntry> _entries = const [];

  NxKnNote? _note;
  String _loadedContent = '';
  bool _dirty = false;

  String _aiCommand = '';

  bool _loading = true;
  bool _busy = false;
  String? _error;

  MnWsEndpoint get _ep => ref.read(mnWsEndpointProvider);

  @override
  void initState() {
    super.initState();
    _draft.addListener(_onDraftChanged);
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    _draft.removeListener(_onDraftChanged);
    _draft.dispose();
    _aiCommandDraft.dispose();
    _editorFocus.dispose();
    _shell.dispose();
    super.dispose();
  }

  void _onDraftChanged() {
    final dirty = _draft.text != _loadedContent;
    if (dirty != _dirty) setState(() => _dirty = dirty);
  }

  // ───────────────────────────── 数据 ─────────────────────────────

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final vaults = await _api.vaults(_ep);
      final current = vaults.where((v) => v.current).toList();
      final vault = current.isEmpty ? null : current.first.path;
      final cmd = await _api.aiCommand(_ep);
      final entries = await _api.tree(_ep, vault: vault);
      if (!mounted) return;
      setState(() {
        _vaults = vaults;
        _vault = vault;
        _aiCommand = cmd;
        _entries = entries;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _describe(e);
      });
    }
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final vaults = await _api.vaults(_ep);
      if (!mounted) return;
      setState(() {
        _vaults = vaults;
        if (_vault == null && vaults.isNotEmpty) _vault = vaults.first.path;
      });
    } catch (_) {
      // vault 列表拉不到不拦目录刷新 —— 下面 _loadTree 会给出真实错误。
    }
    // 刷新 = 重新认识 vault 当前内容：附件缓存一并作废，预览里的图会重取。
    _imageCache.clear();
    await _loadTree();
    final note = _note;
    if (note != null && !_dirty) await _loadNote(note.file);
    final cmd = await _safeAiCommand();
    if (mounted && cmd != null) setState(() => _aiCommand = cmd);
  }

  Future<String?> _safeAiCommand() async {
    try {
      return await _api.aiCommand(_ep);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadTree({String? dir}) async {
    final target = dir ?? _dir;
    setState(() => _busy = true);
    try {
      final list = await _api.tree(_ep, dir: target, vault: _vault);
      if (!mounted) return;
      setState(() {
        _dir = target;
        _entries = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _describe(e);
      });
      _toast('列目录失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reloadTreeQuiet() async {
    try {
      final list = await _api.tree(_ep, dir: _dir, vault: _vault);
      if (mounted) setState(() => _entries = list);
    } catch (_) {
      // 树刷新失败不打断主流程（下一次操作会再刷）。
    }
  }

  /// 把一篇已取回的笔记装进编辑器（读取 / 双链跳转共用）。
  void _applyNote(NxKnNote n) {
    _loadedContent = n.content;
    setState(() {
      _note = n;
      _dirty = false;
      _showSettings = false;
    });
    _draft.value = TextEditingValue(
      text: n.content,
      selection: TextSelection.collapsed(offset: n.content.length),
    );
  }

  Future<void> _loadNote(String file) async {
    setState(() => _busy = true);
    try {
      final n = await _api.note(_ep, file: file, vault: _vault);
      if (!mounted) return;
      _applyNote(n);
    } catch (e) {
      if (mounted) _toast('读取失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ─────────────────────── 正文渲染 / 图片 / 双链 ───────────────────────

  /// 预览里的本机图片：vault 相对路径 → 附件字节（带缓存 + 候选路径回退）。
  Future<Uint8List?> _loadNoteImage(String src) {
    final vault = _vault ?? '';
    final note = _note?.file ?? '';
    final key = '$vault|$note|$src';
    final hit = _imageCache[key];
    if (hit != null) return hit;
    late final Future<Uint8List?> future;
    future = _fetchNoteImage(src).then(
      (bytes) {
        if (bytes == null || bytes.isEmpty) {
          _imageCache.remove(key);
          return null;
        }
        return bytes;
      },
      onError: (Object e) {
        _imageCache.remove(key);
        throw e;
      },
    );
    _imageCache[key] = future;
    return future;
  }

  Future<Uint8List?> _fetchNoteImage(String rawSrc) async {
    if (nxknIsRemoteSrc(rawSrc)) return null; // 网络图直接走 Image.network
    final candidates = nxknAssetCandidates(rawSrc, noteFile: _note?.file);
    if (candidates.isEmpty) {
      throw MnWsException(MnWsErrorKind.rejected, '图片路径无效：$rawSrc');
    }
    Object? lastError;
    for (final file in candidates) {
      try {
        return await _api.assetBytes(_ep, file: file, vault: _vault);
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('取不到图片：$rawSrc');
  }

  /// 预览里点了 `[[目标]]`：按 RPress 文件夹语法与 Obsidian 相对路径依次找目标
  /// 笔记，找到就打开（有未保存修改先问一句）。
  Future<void> _openWikilink(String rawTarget) async {
    if (_busy) return;
    final target = rawTarget.split('#').first.trim();
    if (target.isEmpty) return;
    final clean = target.replaceAll('\\', '/');
    final withExt = clean.toLowerCase().endsWith('.md') ? clean : '$clean.md';
    final noteFile = _note?.file ?? '';
    final candidates = <String>[];
    // RPress 文件语法：A.md 里的 [[bbb]] → A/bbb.md（优先于平铺查找）。
    if (noteFile.toLowerCase().endsWith('.md') && !withExt.contains('/')) {
      final rpress = _join(
        _parentOf(noteFile),
        _join(_titleOf(noteFile), withExt),
      );
      if (rpress.isNotEmpty) candidates.add(rpress);
    }
    for (final c in nxknAssetCandidates(withExt, noteFile: noteFile)) {
      if (!candidates.contains(c)) candidates.add(c);
    }

    setState(() => _busy = true);
    try {
      Object? lastError;
      for (final file in candidates) {
        NxKnNote? found;
        try {
          found = await _api.note(_ep, file: file, vault: _vault);
        } on MnWsException catch (e) {
          if (e.status == 404) continue; // 不是这篇，换下一个候选
          lastError = e;
        } catch (e) {
          lastError = e;
        }
        if (found == null) continue;
        if (!mounted) return;
        if (_dirty) {
          // 问「要不要丢弃修改」时先把忙态放下：进度条不该在确认框背后继续转。
          setState(() => _busy = false);
          final discard = await _confirmDiscard();
          if (!mounted || !discard) return;
          setState(() => _busy = true);
        }
        if (!mounted) return;
        _applyNote(found);
        if (_shell.isOpen) _shell.close();
        _toast('已打开 $file');
        return;
      }
      if (!mounted) return;
      _toast(
        lastError == null
            ? '未找到链接目标：[[$rawTarget]]'
            : '打开链接失败：${_describe(lastError)}',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 预览里点了普通 Markdown 链接：http(s) 交给系统浏览器；`.md` 当内部双链。
  Future<void> _onTapMdLink(String text, String? href, String title) async {
    final raw = (href ?? '').trim();
    if (raw.isEmpty) return;
    final uri = Uri.tryParse(raw);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!ok && mounted) _toast('打不开链接：$raw');
      return;
    }
    final local = raw.split('#').first.trim();
    if (local.toLowerCase().endsWith('.md')) {
      await _openWikilink(local);
      return;
    }
    _toast('不支持的链接：$raw');
  }

  void _togglePreview() {
    if (!_preview) _editorFocus.unfocus();
    setState(() => _preview = !_preview);
  }

  /// 工具条的「插入图片」：先列出**笔记所在目录**里的图片附件，点一下就能插；
  /// 没有合适的就手动输入 vault 相对路径 / http(s) 链接。
  ///（nx-kn 目前没有附件上传接口，所以选的是 vault 里已有的图。）
  Future<void> _insertImageFromToolbar() async {
    final noteDir = _parentOf(_note?.file ?? '');
    var images = const <NxKnEntry>[];
    try {
      final list = await _api.tree(_ep, dir: noteDir, vault: _vault);
      images = list
          .where(
            (e) => e.kind == 'attachment' && nxknLooksLikeImagePath(e.name),
          )
          .toList();
    } catch (_) {
      // 列不到附件不拦手动输入
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _NxKnImagePickSheet(images: images, dir: noteDir),
    );
    if (picked == null || !mounted) return;
    final String? path;
    if (picked == _kNxKnManualImage) {
      path = await _askText(
        title: '插入图片',
        hint: 'vault 内相对路径（如 assets/a.png）或 https:// 链接',
        confirmLabel: '插入',
      );
    } else {
      path = picked;
    }
    if (path == null || path.trim().isEmpty || !mounted) return;
    _draft.value = NxKnMdEdit.insertImage(_draft.value, path.trim());
    _editorFocus.requestFocus();
  }

  // ───────────────────────────── 动作 ─────────────────────────────

  Future<void> _switchVault(String path) async {
    if (path == _vault) return;
    if (_dirty && !await _confirmDiscard()) return;
    _draft.clear();
    _loadedContent = '';
    _dirty = false;
    setState(() {
      _vault = path;
      _note = null;
      _dir = '';
      _entries = const [];
      _loading = true;
      _error = null;
      _preview = false;
    });
    // 附件属于 vault，换库后旧缓存作废。
    _imageCache.clear();
    await _loadTree(dir: '');
  }

  Future<void> _onEntryTap(NxKnEntry entry) async {
    if (entry.kind == 'dir') {
      await _loadTree(dir: entry.path);
    } else if (entry.kind == 'note') {
      await _openNote(entry.path);
    } else {
      await _previewAsset(entry);
    }
  }

  Future<void> _openNote(String file) async {
    if (_dirty && !await _confirmDiscard()) return;
    await _loadNote(file);
    if (mounted) _shell.close();
  }

  Future<void> _save() async {
    final note = _note;
    if (note == null) return;
    final content = _draft.text;
    setState(() => _busy = true);
    try {
      final w = await _api.write(
        _ep,
        file: note.file,
        content: content,
        expectedSha256: note.sha256,
        vault: _vault,
      );
      if (!mounted) return;
      _loadedContent = content;
      setState(() {
        _note = NxKnNote(
          file: w.file,
          path: w.path,
          content: content,
          sha256: w.sha256,
          total: w.total,
          bytes: w.bytes,
        );
        _dirty = false;
      });
      _toast(w.created ? '已新建 ${w.file}' : '已保存 ${w.file}');
      await _reloadTreeQuiet();
    } catch (e) {
      if (mounted) _toast('保存失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newNote() async {
    final name = await _askText(
      title: '新建笔记',
      hint: '文件名（自动补 .md）',
      confirmLabel: '创建',
    );
    if (name == null || name.trim().isEmpty) return;
    if (_dirty && !await _confirmDiscard()) return;
    var file = name.trim();
    if (!file.toLowerCase().endsWith('.md')) file = '$file.md';
    final path = _join(_dir, file);
    setState(() => _busy = true);
    try {
      final title = _titleOf(file);
      // 与 Web 新建笔记同一份 frontmatter 约束（creatime / tags / bklink）
      final now = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final stamp =
          '${now.year}-${two(now.month)}-${two(now.day)} '
          '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
      final w = await _api.write(
        _ep,
        file: path,
        content:
            '---\ncreatime: $stamp\ntags: []\nbklink: []\n---\n\n# $title\n',
        vault: _vault,
      );
      if (!mounted) return;
      await _reloadTreeQuiet();
      await _loadNote(w.file);
      _toast('已新建 ${w.file}');
      if (mounted) _shell.close();
    } catch (e) {
      if (mounted) _toast('新建失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _newFolder() async {
    final name = await _askText(title: '新建目录', hint: '目录名', confirmLabel: '创建');
    if (name == null || name.trim().isEmpty) return;
    final dir = _join(_dir, name.trim());
    setState(() => _busy = true);
    try {
      await _api.mkdir(_ep, dir: dir, vault: _vault);
      if (!mounted) return;
      await _reloadTreeQuiet();
      _toast('已创建目录 $dir');
    } catch (e) {
      if (mounted) _toast('新建目录失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renameEntry(NxKnEntry entry) async {
    final next = await _askText(
      title: '重命名 / 移动',
      initial: entry.path,
      hint: '新的相对路径（如 dir/new.md）',
      confirmLabel: '移动',
    );
    if (next == null) return;
    final to = next.trim();
    if (to.isEmpty || to == entry.path) return;
    await _movePath(entry.path, to);
  }

  Future<void> _movePath(String from, String to) async {
    setState(() => _busy = true);
    try {
      try {
        await _api.move(_ep, from: from, to: to, vault: _vault);
      } on MnWsException catch (e) {
        // 409 = 目标已存在（服务端默认拒绝覆盖）：问一句再带 overwrite 重试
        if (e.status != 409) rethrow;
        if (!mounted) return;
        final ok = await _confirmOverwrite(to);
        if (!ok) return;
        await _api.move(
          _ep,
          from: from,
          to: to,
          overwrite: true,
          vault: _vault,
        );
      }
      if (!mounted) return;
      await _reloadTreeQuiet();
      final open = _note?.file;
      if (open != null && (open == from || open.startsWith('$from/'))) {
        final moved = open == from ? to : '$to${open.substring(from.length)}';
        await _loadNote(moved);
      }
      _toast('已移动到 $to');
    } catch (e) {
      if (mounted) _toast('移动失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteEntry(NxKnEntry entry) async {
    final mode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除'),
        content: Text(
          '要删除「${entry.path}」吗？\n\n'
          '· 移入回收站：可恢复（vault 的 .trash/）\n'
          '· 彻底删除：不可恢复',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'trash'),
            child: const Text('移入回收站'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'purge'),
            child: const Text('彻底删除'),
          ),
        ],
      ),
    );
    if (mode == null) return;
    setState(() => _busy = true);
    try {
      await _api.delete(
        _ep,
        path: entry.path,
        purge: mode == 'purge',
        vault: _vault,
      );
      if (!mounted) return;
      final open = _note?.file;
      if (open != null &&
          (open == entry.path || open.startsWith('${entry.path}/'))) {
        _draft.clear();
        _loadedContent = '';
        _dirty = false;
        setState(() {
          _note = null;
        });
      }
      await _reloadTreeQuiet();
      _toast(mode == 'purge' ? '已彻底删除 ${entry.path}' : '已移入回收站 ${entry.path}');
    } catch (e) {
      if (mounted) _toast('删除失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _previewAsset(NxKnEntry entry) async {
    setState(() => _busy = true);
    try {
      final bytes = await _api.assetBytes(_ep, file: entry.path, vault: _vault);
      if (!mounted) return;
      setState(() => _busy = false);
      await _showAssetSheet(entry, bytes);
    } catch (e) {
      if (mounted) _toast('附件读取失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runRepair({required bool dryRun}) async {
    setState(() => _busy = true);
    try {
      final res = await _api.repair(
        _ep,
        dryRun: dryRun,
        source: _note?.file,
        vault: _vault,
      );
      if (!mounted) return;
      if (!dryRun) {
        await _reloadTreeQuiet();
        final note = _note;
        if (note != null && !_dirty) await _loadNote(note.file);
      }
      if (!mounted) return;
      setState(() => _busy = false);
      await _showRepairSheet(res);
    } catch (e) {
      if (mounted) _toast('红链扫描失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runAi() async {
    if (_aiCommand.trim().isEmpty) {
      // 只保留顶部这一个 AI 触发钮；没配命令时把人带到设置页去配。
      _openSettings();
      _toast('先在设置里配置 AI 命令模板');
      return;
    }
    if (_busy) return;
    // 点一下立即执行：提示词由 nx-kn 默认 SOP（settings.aiCommand 已配置好），
    // 不再弹「AI 修复红链」输入框。
    setState(() => _busy = true);
    try {
      final res = await _api.ai(_ep, file: _note?.file, vault: _vault);
      if (!mounted) return;
      await _reloadTreeQuiet();
      final note = _note;
      if (note != null && !_dirty) await _loadNote(note.file);
      if (!mounted) return;
      setState(() => _busy = false);
      await _showAiSheet(res);
    } catch (e) {
      if (mounted) _toast('AI 触发失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ───────────────────────────── 设置页 ─────────────────────────────

  /// 从侧栏进入设置：把 AI 命令草稿同步成当前已保存的值，收起侧栏让右主页露出来。
  void _openSettings() {
    if (_busy) return;
    _editorFocus.unfocus();
    final cur = _aiCommand;
    _aiCommandDraft.value = TextEditingValue(
      text: cur,
      selection: TextSelection.collapsed(offset: cur.length),
    );
    setState(() => _showSettings = true);
    if (_shell.isOpen) _shell.close();
  }

  void _closeSettings() {
    setState(() => _showSettings = false);
  }

  Future<void> _saveAiCommandFromSettings() async {
    final cmd = _aiCommandDraft.text.trim();
    setState(() => _busy = true);
    try {
      await _api.setAiCommand(_ep, cmd);
      if (!mounted) return;
      setState(() => _aiCommand = cmd);
      _toast(cmd.isEmpty ? '已清空 AI 命令' : 'AI 命令已保存');
    } catch (e) {
      if (mounted) _toast('保存 AI 命令失败：${_describe(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ───────────────────────────── 界面 ─────────────────────────────

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 系统返回栈：设置页 → 笔记正文 → 左侧栏 → 退出本页。
    // 正文里按返回先拉出左侧栏（不是直接退出）；侧栏已开时再按才退出。
    return AnimatedBuilder(
      animation: _shell,
      builder: (context, child) => PopScope(
        canPop: !_showSettings && _shell.isOpen,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          if (_showSettings) {
            _closeSettings();
            return;
          }
          if (!_shell.isOpen) _shell.open();
        },
        child: child!,
      ),
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: SwipeRevealShell(
          controller: _shell,
          sideBuilder: (context, controller) =>
              _buildSidebar(context, controller),
          mainBuilder: (context, controller) => _buildMain(context, controller),
        ),
      ),
    );
  }

  Widget _buildSidebar(
    BuildContext context,
    SwipeRevealShellController controller,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        right: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.xs,
                AppSpacing.xxs,
              ),
              child: Row(
                children: [
                  NxKnSvgIcon(
                    'mark',
                    size: 23,
                    color: scheme.onSurface,
                    accent: scheme.primary,
                    semanticsLabel: 'nx-kn 笔记',
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      'nx-kn 笔记',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh),
                    tooltip: '刷新',
                    visualDensity: VisualDensity.compact,
                    onPressed: _busy ? null : _reload,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Text(
                '${widget.target.pcName} · ${widget.target.app}',
                style: textTheme.bodySmall?.copyWith(color: scheme.outline),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            _buildVaultPicker(context),
            _buildDirBar(context),
            Divider(
              height: 1,
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            Expanded(child: _buildEntryList(context)),
            _buildSidebarActions(context),
          ],
        ),
      ),
    );
  }

  Widget _buildVaultPicker(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final current = _vaults.where((v) => v.path == _vault).toList();
    final label = current.isNotEmpty
        ? current.first.name
        : _vaults.isEmpty
        ? '未找到 vault'
        : '选择 vault';
    final enabled = !_busy && _vaults.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: PopupMenuButton<String>(
        tooltip: '切换 vault',
        enabled: enabled,
        onSelected: (path) => unawaited(_switchVault(path)),
        itemBuilder: (_) => [
          for (final v in _vaults)
            PopupMenuItem<String>(
              value: v.path,
              child: Row(
                children: [
                  Icon(
                    v.isObsidian
                        ? Icons.auto_stories_outlined
                        : Icons.folder_outlined,
                    size: 16,
                    color: scheme.outline,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      v.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (v.current)
                    Padding(
                      padding: const EdgeInsets.only(left: AppSpacing.xs),
                      child: Text(
                        '当前',
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
            borderRadius: AppBorderRadius.allLg,
          ),
          child: Row(
            children: [
              Icon(Icons.folder_open_outlined, size: 18, color: scheme.primary),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(Icons.arrow_drop_down, color: scheme.outline),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDirBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.sm,
        AppSpacing.xxs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _dir.isEmpty ? '/（vault 根）' : '/$_dir',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(color: scheme.outline),
            ),
          ),
          if (_dir.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.arrow_upward, size: 18),
              tooltip: '上一级',
              visualDensity: VisualDensity.compact,
              onPressed: _busy
                  ? null
                  : () => unawaited(_loadTree(dir: _parentOf(_dir))),
            ),
        ],
      ),
    );
  }

  Widget _buildEntryList(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_outlined, color: scheme.outline),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '连不上 nx-kn：$_error',
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(color: scheme.outline),
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.tonal(
                onPressed: _busy ? null : _reload,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_entries.isEmpty) {
      return Center(
        child: Text(
          '这个目录是空的',
          style: textTheme.bodySmall?.copyWith(color: scheme.outline),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      itemCount: _entries.length,
      itemBuilder: (context, i) => _entryTile(context, _entries[i]),
    );
  }

  Widget _entryTile(BuildContext context, NxKnEntry entry) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isDir = entry.kind == 'dir';
    final isNote = entry.kind == 'note';
    final isOpen = isNote && _note?.file == entry.path;
    final icon = isDir
        ? Icons.folder_outlined
        : isNote
        ? Icons.description_outlined
        : Icons.attach_file;
    final String subtitle;
    if (isDir) {
      subtitle = entry.childCount == null ? '目录' : '${entry.childCount} 项';
    } else if (isNote) {
      subtitle = '${entry.size ?? 0} B';
    } else {
      final type = entry.ext.isEmpty ? '附件' : entry.ext.toUpperCase();
      subtitle = '$type · ${entry.size ?? 0} B';
    }
    return InkWell(
      onTap: () => unawaited(_onEntryTap(entry)),
      child: Container(
        color: isOpen ? scheme.primaryContainer.withValues(alpha: 0.45) : null,
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.xxs,
          AppSpacing.xs,
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: isOpen ? scheme.primary : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: isOpen ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '更多',
              padding: EdgeInsets.zero,
              iconSize: 18,
              icon: Icon(Icons.more_vert, color: scheme.outline),
              onSelected: (value) {
                if (value == 'rename') {
                  unawaited(_renameEntry(entry));
                } else if (value == 'delete') {
                  unawaited(_deleteEntry(entry));
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem<String>(value: 'rename', child: Text('重命名 / 移动')),
                PopupMenuItem<String>(value: 'delete', child: Text('删除')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidebarActions(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _busy ? null : () => unawaited(_newNote()),
                    icon: const Icon(Icons.note_add_outlined, size: 18),
                    label: const Text('新建笔记', overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : () => unawaited(_newFolder()),
                    icon: const Icon(
                      Icons.create_new_folder_outlined,
                      size: 18,
                    ),
                    label: const Text('新建目录', overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => unawaited(_runRepair(dryRun: true)),
              icon: NxKnSvgIcon(
                'link-break',
                size: 18,
                color: scheme.onSurfaceVariant,
                accent: scheme.primary,
              ),
              label: Text(_note == null ? '扫描全库红链' : '扫描本篇红链'),
            ),
            const SizedBox(height: AppSpacing.xs),
            OutlinedButton.icon(
              onPressed: _busy ? null : _openSettings,
              icon: NxKnSvgIcon(
                'settings',
                size: 18,
                color: scheme.onSurfaceVariant,
                accent: scheme.primary,
              ),
              label: const Text('设置'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMain(
    BuildContext context,
    SwipeRevealShellController controller,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final note = _note;
    final String title;
    if (_showSettings) {
      title = '设置';
    } else if (note == null) {
      title = 'nx-kn 笔记';
    } else {
      title = _baseName(note.file);
    }
    return Material(
      color: scheme.surface,
      child: Column(
        children: [
          AppNavBar.floating(
            leading: AnimatedBuilder(
              animation: controller,
              builder: (context, _) => IconButton(
                icon: const Icon(Icons.menu),
                tooltip: controller.isOpen ? '收起目录' : '展开目录',
                onPressed: controller.toggle,
              ),
            ),
            title: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            centerTitleSlot: true,
            floatingActions: [
              if (_showSettings)
                IconButton(
                  icon: const Icon(Icons.check_rounded),
                  tooltip: '完成',
                  onPressed: _closeSettings,
                )
              else ...[
                // 全页唯一的 AI 触发钮（配置在侧栏 → 设置里）；点一下立即执行
                IconButton(
                  icon: NxKnSvgIcon(
                    'ai-repair',
                    size: 23,
                    color: scheme.onSurfaceVariant,
                    accent: _busy ? scheme.outline : scheme.primary,
                    semanticsLabel: 'AI 修复红链',
                  ),
                  tooltip: 'AI 修复红链',
                  onPressed: _busy ? null : () => unawaited(_runAi()),
                ),
                if (note != null)
                  IconButton(
                    icon: NxKnSvgIcon(
                      'save',
                      size: 22,
                      color: _dirty
                          ? scheme.primary
                          : scheme.outline.withValues(alpha: 0.6),
                      accent: _dirty
                          ? scheme.primary
                          : scheme.outline.withValues(alpha: 0.6),
                      semanticsLabel: _dirty ? '保存' : '已保存',
                    ),
                    tooltip: _dirty ? '保存' : '已保存',
                    onPressed: (_busy || !_dirty)
                        ? null
                        : () => unawaited(_save()),
                  ),
              ],
            ],
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _showSettings
                ? _buildSettings(context)
                : note == null
                ? _buildEmpty(context, controller)
                : _buildEditor(context, note),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(
    BuildContext context,
    SwipeRevealShellController controller,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NxKnSvgIcon(
              'empty',
              size: 118,
              color: scheme.onSurface,
              accent: scheme.primary,
              semanticsLabel: 'nx-kn 笔记',
            ),
            const SizedBox(height: AppSpacing.sm),
            Text('选择一篇笔记开始编辑', style: textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '右滑或点左上角菜单打开目录：读写 / 新建 / 移动 / 删除 / 附件预览 /\n红链修复与 AI 触发都在这一页完成',
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(color: scheme.outline),
            ),
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: controller.open,
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: const Text('打开目录'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => unawaited(_runRepair(dryRun: true)),
                  icon: NxKnSvgIcon(
                    'link-break',
                    size: 18,
                    color: scheme.onSurfaceVariant,
                    accent: scheme.primary,
                  ),
                  label: const Text('扫描红链'),
                ),
              ],
            ),
            if (_vault != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                'vault：$_vault',
                textAlign: TextAlign.center,
                style: textTheme.labelSmall?.copyWith(color: scheme.outline),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 预览：与「编辑」同一份 `_draft.text`（未保存的修改也立刻可见），
  /// Markdown / Obsidian 双链 / vault 图片都在这里渲染。
  Widget _buildPreview(BuildContext context, NxKnNote note) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    if (_draft.text.trim().isEmpty) {
      return Center(
        child: Text(
          '这篇笔记还是空的',
          style: textTheme.bodySmall?.copyWith(color: scheme.outline),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      child: NxKnMarkdown(
        data: _draft.text,
        imageLoader: _loadNoteImage,
        onWikilink: (target) => unawaited(_openWikilink(target)),
        onTapLink: (text, href, title) =>
            unawaited(_onTapMdLink(text, href, title)),
      ),
    );
  }

  Widget _buildEditor(BuildContext context, NxKnNote note) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.xxs,
            AppSpacing.xs,
            AppSpacing.xxs,
          ),
          child: Row(
            children: [
              Icon(Icons.description_outlined, size: 16, color: scheme.outline),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  note.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                ),
              ),
              IconButton(
                tooltip: _preview ? '编辑' : '预览',
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                onPressed: _busy ? null : _togglePreview,
                icon: NxKnSvgIcon(
                  _preview ? 'edit' : 'preview',
                  size: 19,
                  color: scheme.onSurfaceVariant,
                  accent: scheme.primary,
                  semanticsLabel: _preview ? '编辑' : '预览',
                ),
              ),
              if (_dirty)
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(right: AppSpacing.xxs),
                  decoration: BoxDecoration(
                    color: scheme.error,
                    shape: BoxShape.circle,
                  ),
                ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => unawaited(_runRepair(dryRun: true)),
                icon: NxKnSvgIcon(
                  'link-break',
                  size: 16,
                  color: scheme.onSurfaceVariant,
                  accent: scheme.primary,
                ),
                label: const Text('红链'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: scheme.outlineVariant.withValues(alpha: 0.5)),
        Expanded(
          child: _preview
              ? _buildPreview(context, note)
              : Column(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                        ),
                        child: TextField(
                          controller: _draft,
                          focusNode: _editorFocus,
                          maxLines: null,
                          expands: true,
                          textAlignVertical: TextAlignVertical.top,
                          keyboardType: TextInputType.multiline,
                          // 回车续列表（复用 md 编辑器内核的同一个 formatter）
                          inputFormatters: const [MdListContinuation()],
                          style: textTheme.bodyMedium?.copyWith(height: 1.55),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            hintText: '开始写 Markdown…',
                            contentPadding: EdgeInsets.symmetric(
                              vertical: AppSpacing.md,
                            ),
                          ),
                        ),
                      ),
                    ),
                    NxKnMarkdownToolbar(
                      controller: _draft,
                      focusNode: _editorFocus,
                      onInsertImage: _insertImageFromToolbar,
                    ),
                  ],
                ),
        ),
        Container(
          width: double.infinity,
          color: scheme.surfaceContainerLow,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              child: Row(
                children: [
                  Text(
                    '${_draft.text.length} 字 · ${_lineCount(_draft.text)} 行',
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.outline,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _preview ? '预览' : 'Markdown',
                    style: textTheme.labelSmall?.copyWith(
                      color: scheme.outline,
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

  /// 设置页（主卡内容）：左侧栏点「设置」进来，返回/完成回到笔记。
  ///
  /// 这里收着全页的配置入口：AI 命令模板（原来在正文底栏 / 弹窗里）、
  /// vault 切换（与侧栏顶部选择器同源）、当前连接信息。
  Widget _buildSettings(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final configured = _aiCommand.trim().isNotEmpty;
    final currentVault = _vaults.where((v) => v.path == _vault).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      children: [
        _NxKnSettingsCard(
          icon: Icons.auto_fix_high_outlined,
          title: 'AI 命令模板',
          subtitle: '点顶部 AI 触发时，由 PC 上的 nx-kn 起子进程执行',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: configured
                          ? scheme.primaryContainer
                          : scheme.errorContainer.withValues(alpha: 0.6),
                      borderRadius: AppBorderRadius.allXs,
                    ),
                    child: Text(
                      configured ? '已配置' : '未配置',
                      style: textTheme.labelSmall?.copyWith(
                        color: configured
                            ? scheme.onPrimaryContainer
                            : scheme.onErrorContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      configured ? '触发时会带上当前笔记' : '留空则不能触发 AI',
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.outline,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                controller: _aiCommandDraft,
                minLines: 2,
                maxLines: 5,
                style: textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  height: 1.5,
                ),
                decoration: InputDecoration(
                  hintText: 'claude -p {prompt}',
                  helperText: '值里的 {prompt} 会替换成提示词；没有占位符则把提示词追加到末尾',
                  helperMaxLines: 2,
                  border: OutlineInputBorder(
                    borderRadius: AppBorderRadius.allMd,
                  ),
                  contentPadding: const EdgeInsets.all(AppSpacing.sm),
                  isDense: true,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () => unawaited(_saveAiCommandFromSettings()),
                icon: const Icon(Icons.save_outlined, size: 18),
                label: const Text('保存 AI 命令'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        _NxKnSettingsCard(
          icon: Icons.folder_open_outlined,
          title: '仓库',
          subtitle: currentVault.isEmpty
              ? '还没有选出当前 vault'
              : '当前：${currentVault.first.name} · 点其它 vault 切换',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_vaults.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  child: Text(
                    '还没有可选的 vault —— 在 PC 的 nx-kn 里登记知识库或设置 obsidian.vault',
                    style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                  ),
                )
              else
                for (final v in _vaults)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      v.isObsidian
                          ? Icons.auto_stories_outlined
                          : Icons.folder_outlined,
                      size: 20,
                      color: v.path == _vault
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    title: Text(
                      v.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: v.path == _vault
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    subtitle: Text(
                      v.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.outline,
                      ),
                    ),
                    trailing: v.path == _vault
                        ? Icon(
                            Icons.check_circle_rounded,
                            size: 18,
                            color: scheme.primary,
                          )
                        : null,
                    onTap: (_busy || v.path == _vault)
                        ? null
                        : () => unawaited(_switchVault(v.path)),
                  ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        _NxKnSettingsCard(
          icon: Icons.hub_outlined,
          title: '连接',
          subtitle: '经 mn-ws 桥连接 PC 上的 nx-kn',
          child: Column(
            children: [
              _settingsInfoRow(context, '电脑', widget.target.pcName),
              _settingsInfoRow(context, '应用', widget.target.app),
              _settingsInfoRow(
                context,
                'bridgeId',
                widget.target.bridgeId,
                mono: true,
              ),
              if (_vault != null)
                _settingsInfoRow(context, 'vault 路径', _vault!, mono: true),
            ],
          ),
        ),
      ],
    );
  }

  Widget _settingsInfoRow(
    BuildContext context,
    String label,
    String value, {
    bool mono = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: textTheme.bodySmall?.copyWith(color: scheme.outline),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFamily: mono ? 'monospace' : null,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ───────────────────────────── 弹层 ─────────────────────────────

  Future<void> _showAssetSheet(NxKnEntry entry, Uint8List bytes) {
    final isImage = const {
      'png',
      'jpg',
      'jpeg',
      'gif',
      'webp',
      'bmp',
      'ico',
    }.contains(entry.ext.toLowerCase());
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium,
                ),
                const SizedBox(height: AppSpacing.xxs),
                Text(
                  '${entry.path} · ${bytes.length} B',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                ),
                const SizedBox(height: AppSpacing.md),
                if (isImage)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * 0.6,
                    ),
                    child: ClipRRect(
                      borderRadius: AppBorderRadius.allLg,
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stack) => Container(
                          height: 160,
                          color: scheme.surfaceContainerLow,
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: scheme.outline,
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      borderRadius: AppBorderRadius.allLg,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.attach_file, color: scheme.outline),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            '非图片附件：已取回 ${bytes.length} 字节（${entry.ext.isEmpty ? '未知类型' : entry.ext}）',
                            style: textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showRepairSheet(NxKnRepair res) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        final rows = res.targets;
        final skipped = res.skipped;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.75,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    res.dryRun ? '红链扫描（预演）' : '红链修复完成',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    '未解析 ${res.count} 条 · '
                    '${res.dryRun ? '计划创建' : '已创建'} ${rows.length} 篇 · '
                    '跳过 ${skipped.length} 条',
                    style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                  ),
                  if (res.note.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      res.note,
                      style: textTheme.bodySmall?.copyWith(
                        color: scheme.outline,
                      ),
                    ),
                  ],
                  if (rows.isEmpty && skipped.isEmpty) ...[
                    const SizedBox(height: AppSpacing.lg),
                    Center(
                      child: Text(
                        '没有未解析的 [[红链]]',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.outline,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                  ] else ...[
                    const SizedBox(height: AppSpacing.sm),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final t in rows)
                            _repairRow(ctx, t, applied: !res.dryRun),
                          for (final t in skipped)
                            _repairRow(ctx, t, applied: false, skipped: true),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('关闭'),
                        ),
                      ),
                      if (res.dryRun && rows.isNotEmpty) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              unawaited(_runRepair(dryRun: false));
                            },
                            child: Text('创建 ${rows.length} 篇'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _repairRow(
    BuildContext ctx,
    NxKnRepairTarget t, {
    required bool applied,
    bool skipped = false,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    final textTheme = Theme.of(ctx).textTheme;
    final icon = skipped
        ? Icons.remove_circle_outline
        : applied
        ? Icons.check_circle_outline
        : Icons.add_circle_outline;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            icon,
            size: 18,
            color: skipped ? scheme.outline : scheme.primary,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('[[${t.link}]]', style: textTheme.bodyMedium),
                Text(
                  '${t.source} → ${t.target}'
                  '${skipped && t.reason != null ? '（${t.reason}）' : ''}',
                  style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showAiSheet(NxKnAi res) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        final out = [
          res.stdout.trim(),
          res.stderr.trim(),
        ].where((s) => s.isNotEmpty).join('\n\n');
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        res.ok
                            ? Icons.check_circle_outline
                            : Icons.error_outline,
                        size: 20,
                        color: res.ok ? scheme.primary : scheme.error,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          res.ok ? 'AI 命令执行成功' : 'AI 命令执行失败',
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    '退出码 ${res.exitCode} · 耗时 ${(res.elapsedMs / 1000).toStringAsFixed(1)}s',
                    style: textTheme.bodySmall?.copyWith(color: scheme.outline),
                  ),
                  if (res.command.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      res.command,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: scheme.outline,
                      ),
                    ),
                  ],
                  if (res.error != null && res.error!.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      res.error!,
                      style: textTheme.bodySmall?.copyWith(color: scheme.error),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  Flexible(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: AppBorderRadius.allLg,
                      ),
                      child: SingleChildScrollView(
                        child: SelectableText(
                          out.isEmpty ? '（没有输出）' : out,
                          style: textTheme.bodySmall?.copyWith(
                            fontFamily: 'monospace',
                            height: 1.45,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('好'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<String?> _askText({
    required String title,
    String initial = '',
    String hint = '',
    String confirmLabel = '确定',
    int maxLines = 1,
  }) {
    return showDialog<String>(
      context: context,
      builder: (ctx) => _TextPromptDialog(
        title: title,
        initial: initial,
        hint: hint,
        confirmLabel: confirmLabel,
        maxLines: maxLines,
      ),
    );
  }

  Future<bool> _confirmOverwrite(String to) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('目标已存在'),
        content: Text('「$to」已经存在，覆盖后无法恢复。要覆盖吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('覆盖'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<bool> _confirmDiscard() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('有未保存的修改'),
        content: const Text('当前笔记还没保存，继续会丢弃这些修改。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('丢弃修改'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  // ───────────────────────────── 小工具 ─────────────────────────────

  void _toast(String msg) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  static String _describe(Object e) => e is MnWsException ? e.message : '$e';

  static String _join(String dir, String name) =>
      dir.isEmpty ? name : '$dir/$name';

  static String _parentOf(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i);
  }

  static String _baseName(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? path : path.substring(i + 1);
  }

  static int _lineCount(String text) =>
      text.isEmpty ? 0 : '\n'.allMatches(text).length + 1;

  static String _titleOf(String fileName) {
    final base = _baseName(fileName);
    return base.toLowerCase().endsWith('.md')
        ? base.substring(0, base.length - 3)
        : base;
  }
}

/// 单行 / 多行文本输入弹窗（自己持有 controller，随弹窗路由一起释放）。
/// 设置页的一块卡片：图标 + 标题 + 说明 + 内容。
class _NxKnSettingsCard extends StatelessWidget {
  const _NxKnSettingsCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: AppBorderRadius.allLg,
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: scheme.primary),
              const SizedBox(width: AppSpacing.xs),
              Text(
                title,
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            subtitle,
            style: textTheme.bodySmall?.copyWith(color: scheme.outline),
          ),
          const SizedBox(height: AppSpacing.sm),
          child,
        ],
      ),
    );
  }
}

/// 插入图片的选图弹层：笔记目录里的图片附件（可点）+「手动输入路径 / 链接」。
const String _kNxKnManualImage = '\u0000nxkn-manual-image';

class _NxKnImagePickSheet extends StatelessWidget {
  const _NxKnImagePickSheet({required this.images, required this.dir});

  final List<NxKnEntry> images;
  final String dir;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.65,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            0,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '插入图片',
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.xxs),
              Text(
                images.isEmpty
                    ? '当前目录没有图片附件'
                    : '${dir.isEmpty ? 'vault 根目录' : dir} 里的图片（${images.length}）',
                style: textTheme.bodySmall?.copyWith(color: cs.outline),
              ),
              if (images.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final e in images)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.image_outlined,
                            size: 20,
                            color: cs.onSurfaceVariant,
                          ),
                          title: Text(
                            e.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyMedium,
                          ),
                          subtitle: Text(
                            '${e.path} · ${e.size ?? 0} B',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.outline,
                            ),
                          ),
                          onTap: () => Navigator.pop(context, e.path),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(context, _kNxKnManualImage),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('手动输入路径 / 链接'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TextPromptDialog extends StatefulWidget {
  final String title;
  final String initial;
  final String hint;
  final String confirmLabel;
  final int maxLines;

  const _TextPromptDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.confirmLabel,
    required this.maxLines,
  });

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_c.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _c,
          autofocus: true,
          minLines: 1,
          maxLines: widget.maxLines,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(hintText: widget.hint),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}
