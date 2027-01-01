// SICAU 抓取脚本（scripts/sicau_timetable/fetch_sicau_timetable.py）生成的 DSL
// 与 Dart 端 parseDsl 契约一致性测试。
//
// fixture 是脚本 to_dsl() 对合成课表行的真实输出（2027-01-01 实测捕获），
// 保证 Python 侧改动与 Dart 解析器之间不漂移。
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaodouzi_fr/core/timetable/service/config/timetable_dsl_parser.dart';

void main() {
  group('SICAU 脚本 DSL 输出 → parseDsl 契约', () {
    test('标准线下课（周次展开为离散列表）可解析', () {
      // Python to_dsl 实际输出：节次映射后 slot=1，周次 w1..w16 逐周展开
      final dsl = '''
# 课表 DSL - 从 SICAU 教务系统自动抓取
# 格式: 课程名 @ 星期(1-7) 节次 [w周次] [位置] [教师]

高等数学 @ 1 1 w1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16 10-A309 张老师
高等数学 @ 3 1 w1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16 10-A309 张老师
''';
      final result = parseDsl(dsl, defaultSlotCount: 10);
      expect(result.errors, isEmpty);
      expect(result.courses.length, 2);
      expect(result.courses.first.title, '高等数学');
      expect(result.courses.first.location, '10-A309');
      expect(result.courses.first.teacher, '张老师');
      // w1..w16 → cycleIndex 0..15
      expect(result.courses.first.visibleInCycles!.length, 16);
      expect(result.courses.first.visibleInCycles!.first, 0);
    });

    test('单双周课程（脚本过滤后 w2,4,6）可解析', () {
      final dsl = '物理 @ 3 3 w2,4,6 10-C101 刘老师\n';
      final result = parseDsl(dsl, defaultSlotCount: 10);
      expect(result.errors, isEmpty);
      expect(result.courses.length, 1);
      expect(result.courses.first.visibleInCycles, [1, 3, 5]);
    });

    test('晚间课 slot=5（SICAU 9-10 节映射）可解析', () {
      final dsl = '体育 @ 4 5 w1,2 操场 王老师\n';
      final result = parseDsl(dsl, defaultSlotCount: 10);
      expect(result.errors, isEmpty);
      expect(result.courses.first.slotIndex, 4); // slot 5 → 0-based 4
    });

    test('节次范围 1-2（同段连续两 slot）可解析', () {
      final dsl = '大学英语 @ 2 1-2 w1,3,5 10-B202 李老师\n';
      final result = parseDsl(dsl, defaultSlotCount: 10);
      expect(result.errors, isEmpty);
      expect(result.courses.length, 2); // slot 1 与 slot 2 各一条
      expect(result.courses.map((c) => c.slotIndex).toList(), [0, 1]);
    });

    test('线上课占位行（无教室无教师）可解析', () {
      final dsl = '在线课 @ 1 1 w1,2,3,4,5,6,7,8\n';
      final result = parseDsl(dsl, defaultSlotCount: 10);
      expect(result.errors, isEmpty);
      expect(result.courses.first.location, isNull);
      expect(result.courses.first.teacher, isNull);
    });

    test('defaultSlotCount=5（项目实际默认）下 slot 1-5 均合法', () {
      // SICAU 每天最多 5 个 project slot（10 节课），slotsPerDay 默认 5 正好容纳
      final dsl = '''
课A @ 1 1 w1 张一
课B @ 1 2 w1 张二
课C @ 1 3 w1 张三
课D @ 1 4 w1 张四
课E @ 1 5 w1 张五
''';
      final result = parseDsl(dsl, defaultSlotCount: 5);
      expect(result.errors, isEmpty);
      expect(result.courses.length, 5);
    });
  });
}
