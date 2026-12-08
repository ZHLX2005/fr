import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../api/pi/pi.dart';
import 'pi_chat_message_repository.dart';
import 'pi_chat_settings.dart';

/// pi 会话行（远端 + 本地合并后的统一形态）。
///
/// 会话列表页与 AI 助手侧边栏「最近」共用同一份数据口径：合并、去重、排序、
/// 远端降级只在这里写一遍，两处 UI 不各写一套。
class PiSessionRow {
  const PiSessionRow({
    required this.id,
    required this.title,
    this.updatedAt,
    required this.fromLocal,
    this.running = false,
  });

  final String id;
  final String title;
  final DateTime? updatedAt;

  /// true = 只在本机聊过（远端列表里没有）；false = 服务端有记录。
  final bool fromLocal;

  /// 服务端正在生成（runningSessionIds）。
  final bool running;

  /// 标题可能很长（本地会话标题取的是最后一条消息），列表里截断。
  String get shortTitle =>
      title.length > 40 ? '${title.substring(0, 40)}…' : title;

  String get subtitle {
    final t = updatedAt;
    final stamp = t == null
        ? ''
        : '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
            '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final src = fromLocal ? '本地' : '服务端';
    return stamp.isEmpty ? src : '$src · $stamp';
  }

  /// 按更新时间倒序；无时间戳的排后面。
  static int compareByUpdatedAtDesc(PiSessionRow a, PiSessionRow b) {
    final ta = a.updatedAt, tb = b.updatedAt;
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return tb.compareTo(ta);
  }

  /// 关键词命中：标题 / id / 本地倒排索引词项。
  ///
  /// 倒排走 [PiChatMessageRepository.tokensOf]（命中会话数级别），不逐 keys 扫全库。
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (title.toLowerCase().contains(q)) return true;
    if (id.toLowerCase().contains(q)) return true;
    for (final t in piChatMessageRepository.tokensOf(id)) {
      if (t.contains(q)) return true;
    }
    return false;
  }
}

/// 拉取 pi 会话：远端 `GET /sessions?summary=1` + 本地 Hive 兜底合并。
///
/// - 远端超时 / 失败时降级为「仅本地」；本地也没有记录才抛错（调用方据此进错误态）。
/// - [includeRemote] 为 false 时只读本地：未配置 pi（baseUrl/token 为空）时用，
///   避免拿空配置去打请求。
Future<List<PiSessionRow>> loadPiSessions(
  PiChatSettings settings, {
  bool includeRemote = true,
}) async {
  // 离线兜底：本地聊过的会话 id 先铺底
  final repo = piChatMessageRepository;
  await repo.init();
  final localIds = repo.sessionIds();

  var remote = <PiSessionSummary>[];
  var runningIds = <String>{};
  if (includeRemote) {
    try {
      final endpoint = PiSessionsEndpoint(config: () => settings.toApiConfig());
      try {
        // 加载超时：弱网/测试环境下 HTTP 挂起会让界面永远转圈（视觉上=白屏）。
        // 超时降级为「仅本地」，不阻塞列表展示。
        final page = await endpoint.list().timeout(const Duration(seconds: 10));
        remote = page.sessions;
        runningIds = page.runningSessionIds;
      } finally {
        endpoint.close();
      }
    } on TimeoutException {
      if (localIds.isEmpty) rethrow;
      debugPrint('[pi] 远端会话列表超时，仅显示本地');
    } on PiApiException catch (e) {
      // 远端不可用不算致命：本地有记录就照常展示
      if (localIds.isEmpty) rethrow;
      debugPrint('[pi] 远端会话列表失败，仅显示本地：${e.message}');
    }
  }

  final seen = <String>{};
  final rows = <PiSessionRow>[];
  for (final s in remote) {
    if (s.id.isEmpty || !seen.add(s.id)) continue;
    rows.add(PiSessionRow(
      id: s.id,
      title: s.displayName,
      updatedAt: s.updatedAt,
      fromLocal: false,
      running: runningIds.contains(s.id),
    ));
  }
  for (final id in localIds) {
    if (!seen.add(id)) continue;
    final msgs = repo.messagesOf(id);
    final last = msgs.isNotEmpty ? msgs.last : null;
    rows.add(PiSessionRow(
      id: id,
      title: last?.text.isNotEmpty == true
          ? last!.text
          : '本地会话 ${id.substring(0, 8)}',
      updatedAt: last?.createdAt,
      fromLocal: true,
      running: runningIds.contains(id),
    ));
  }
  rows.sort(PiSessionRow.compareByUpdatedAtDesc);
  return rows;
}
