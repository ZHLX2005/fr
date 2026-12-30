import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/api/goframe/ai/voice_chat_models.dart';
import 'package:xiaodouzi_fr/api/goframe/ai/voice_chat_sse.dart';

Stream<List<int>> _bytes(String s) =>
    Stream<List<int>>.fromIterable([utf8.encode(s)]);

void main() {
  test('parseVoiceChatSse 解析完整事件流（含注释/心跳/多行 data/末尾无空行帧）', () async {
    const raw = ': connected\n\n'
        'event: session\n'
        'data: {"sessionId":9}\n\n'
        'event: delta\n'
        'data: {"delta":"你好"}\n\n'
        ': ping\n\n'
        'event: delta\n'
        'data: {"delta":"a\\nb"}\n\n'
        'event: done\n'
        'data: {"sessionId":9,"messageId":77}\n\n'
        'event: error\n'
        'data: {"error":"tail"}';

    final events = await parseVoiceChatSse(_bytes(raw)).toList();
    expect(events.length, 5);
    expect(events[0].type, 'session');
    expect(events[0].sessionId, 9);
    expect(events[1].type, 'delta');
    expect(events[1].delta, '你好');
    expect(events[2].delta, 'a\nb');
    expect(events[3].type, 'done');
    expect(events[3].sessionId, 9);
    expect(events[3].messageId, 77);
    expect(events[4].type, 'error');
    expect(events[4].error, 'tail');
  });

  test('parseVoiceChatSse 跨 chunk 边界也能拼出事件', () async {
    final chunks = <List<int>>[
      utf8.encode('event: delta\ndata: {"del'),
      utf8.encode('ta":"hi"}\n\nevent: done\ndata: {"sessionId":1,"messageId":2}\n\n'),
    ];
    final events = await parseVoiceChatSse(Stream.fromIterable(chunks)).toList();
    expect(events.length, 2);
    expect(events[0].delta, 'hi');
    expect(events[1].messageId, 2);
  });

  test('data 不是 JSON 时兜底为 error 事件', () async {
    final events =
        await parseVoiceChatSse(_bytes('event: delta\ndata: not-json\n\n')).toList();
    expect(events.length, 1);
    expect(events[0].type, 'delta');
    expect(events[0].error, 'not-json');
  });

  test('VoiceChatStreamEvent.fromData 支持 type 字段兜底与字符串数字', () {
    final ev = VoiceChatStreamEvent.fromData(null, {
      'type': 'done',
      'sessionId': '12',
      'messageId': 5,
    });
    expect(ev.type, 'done');
    expect(ev.sessionId, 12);
    expect(ev.messageId, 5);
  });
}
