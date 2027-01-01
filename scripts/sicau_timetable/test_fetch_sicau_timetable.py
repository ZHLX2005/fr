#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""fetch_sicau_timetable.py 纯函数单测（合成 HTML fixture，无网络、无凭据）

运行： python test_fetch_sicau_timetable.py
覆盖：
  - parse_courses: 标准表头 / 兜底表头 / 空表
  - filter_online_courses / is_online_course
  - parse_week_range: 区间 / 离散 / 单双周
  - parse_time_segments: 多段 / 单双周段 / 节次映射 (sicau -> project slot)
  - weeks_to_dsl: 展开为离散列表（Dart 解析器 _parseCycleList 兼容）
  - to_dsl / course_to_dsl_lines: DSL 行结构与字段顺序
  - login 错误分类（用合成响应文本驱动，不发网络请求）
"""

import re
import sys
import unittest
from unittest import mock

sys.path.insert(0, ".")
import fetch_sicau_timetable as m  # noqa: E402


def _fixture_table(rows):
    """构造一张标准 14 列课表 HTML。rows: List[List[str]]（不含表头）"""
    header = (
        "<tr><td>校区</td><td>课程名称</td><td>编号</td><td>周次</td>"
        "<td>教室</td><td>上课时间</td><td>学分</td><td>学时</td><td>周学时</td>"
        "<td>实验周学时</td><td>考核方法</td><td>教师</td><td>选课方式</td>"
        "<td>混合式教学</td></tr>"
    )
    body = "".join("<tr>" + "".join(f"<td>{c}</td>" for c in row) + "</tr>" for row in rows)
    return f"<html><body><table>{header}{body}</table></body></html>"


class TestParseCourses(unittest.TestCase):
    def test_standard_header_parses_rows(self):
        html = _fixture_table([
            ["成都", "高等数学", "C001", "1-16", "10-A309", "1-2,1-3",
             "5", "80", "5", "0", "考试", "张老师", "必修", "否"],
            ["成都", "大学英语 (II)", "C002", "1-14(单)", "10-B202", "2-5,2-6",
             "2", "32", "2", "0", "考查", "李老师", "必修", "否"],
        ])
        courses = m.parse_courses(html)
        self.assertEqual(len(courses), 2)
        self.assertEqual(courses[0]["课程名称"], "高等数学")
        self.assertEqual(courses[0]["周次"], "1-16")
        self.assertEqual(courses[0]["上课时间"], "1-2,1-3")
        self.assertEqual(courses[1]["课程名称"], "大学英语 (II)")
        self.assertEqual(courses[1]["周次"], "1-14(单)")

    def test_empty_rows_raises(self):
        html = _fixture_table([])
        with self.assertRaises(RuntimeError) as ctx:
            m.parse_courses(html)
        self.assertIn("课表为空", str(ctx.exception))

    def test_no_timetable_table_raises(self):
        html = "<html><body><table><tr><td>无关表</td></tr></table></body></html>"
        with self.assertRaises(RuntimeError) as ctx:
            m.parse_courses(html)
        self.assertIn("未找到课表明细表", str(ctx.exception))

    def test_missing_cells_padded(self):
        # 少列的行（如合并单元格解析后）应补空串，不崩溃
        html = _fixture_table([
            ["成都", "体育", "C003", "1-16", "操场", "4-1", "1", "32",
             "2", "0", "考查", "王老师", "必修", "否"],
            ["成都", "缺列课", "C004", "1-8", "", "", "", "", "", "", "", "", ""],
        ])
        courses = m.parse_courses(html)
        self.assertEqual(len(courses), 2)
        self.assertEqual(courses[1]["课程名称"], "缺列课")
        self.assertIn("混合式教学", courses[1])  # 补齐到 14 列


class TestOnlineFilter(unittest.TestCase):
    def test_empty_classroom_is_online(self):
        self.assertTrue(m.is_online_course({"教室": ""}))
        self.assertTrue(m.is_online_course({"教室": "  "}))
        self.assertFalse(m.is_online_course({"教室": "10-A309"}))

    def test_filter_splits_kept_and_dropped(self):
        courses = [
            {"课程名称": "线下课", "教室": "10-A309", "上课时间": "1-2"},
            {"课程名称": "Mooc课", "教室": "", "上课时间": "自行在线学习"},
        ]
        kept, dropped = m.filter_online_courses(courses, skip=True)
        self.assertEqual([c["课程名称"] for c in kept], ["线下课"])
        self.assertEqual([c["课程名称"] for c in dropped], ["Mooc课"])
        kept2, dropped2 = m.filter_online_courses(courses, skip=False)
        self.assertEqual(len(kept2), 2)
        self.assertEqual(len(dropped2), 0)


class TestParseWeekRange(unittest.TestCase):
    def test_range(self):
        self.assertEqual(m.parse_week_range("1-16"), list(range(1, 17)))

    def test_discrete(self):
        self.assertEqual(m.parse_week_range("1,3,5"), [1, 3, 5])

    def test_mixed(self):
        self.assertEqual(m.parse_week_range("1-3,7,9"), [1, 2, 3, 7, 9])

    def test_odd_parity(self):
        self.assertEqual(m.parse_week_range("1-8(单)"), [1, 3, 5, 7])

    def test_even_parity_fullwidth_parens(self):
        self.assertEqual(m.parse_week_range("1-8（双）"), [2, 4, 6, 8])

    def test_empty(self):
        self.assertEqual(m.parse_week_range(""), [])
        self.assertEqual(m.parse_week_range("   "), [])

    def test_dedup_sorted(self):
        self.assertEqual(m.parse_week_range("5,1,5,3"), [1, 3, 5])


class TestParseTimeSegments(unittest.TestCase):
    def test_sicau_slot_mapping(self):
        # SICAU 节次 2 -> project slot 1；节次 3 -> slot 2
        segs = m.parse_time_segments("1-2,1-3")
        self.assertEqual(segs, [(1, 1, 2, None)])

    def test_evening_slot(self):
        # 节次 10 -> (10+1)//2 = 5
        segs = m.parse_time_segments("3-9,3-10")
        self.assertEqual(segs, [(3, 5, 5, None)])

    def test_odd_parity_segment(self):
        segs = m.parse_time_segments("2-5,2-6(单)")
        self.assertEqual(segs, [(2, 3, 3, "单")])

    def test_multi_day_chunk_splits(self):
        segs = m.parse_time_segments("1-2,1-3 3-2,3-3")
        self.assertEqual(segs, [(1, 1, 2, None), (3, 1, 2, None)])

    def test_free_text_no_segments(self):
        self.assertEqual(m.parse_time_segments("自行在线学习"), [])
        self.assertEqual(m.parse_time_segments(""), [])

    def test_garbage_tokens_ignored(self):
        self.assertEqual(m.parse_time_segments("abc 2-3,2-4 xyz"), [(2, 2, 2, None)])


class TestWeeksToDsl(unittest.TestCase):
    def test_expand_default(self):
        self.assertEqual(m.weeks_to_dsl([1, 2, 3]), "w1,2,3")

    def test_expand_disjoint(self):
        self.assertEqual(m.weeks_to_dsl([1, 3, 5]), "w1,3,5")

    def test_no_expand_merges_runs(self):
        # expand=False 才合并；默认强制展开（Dart 端 _parseCycleList 已支持范围，
        # 但脚本保守起见默认仍展开为离散列表）
        self.assertEqual(m.weeks_to_dsl([1, 2, 3], expand=False), "w1-3")
        self.assertEqual(m.weeks_to_dsl([1, 3], expand=False), "w1,3")

    def test_empty(self):
        self.assertEqual(m.weeks_to_dsl([]), "")


class TestCourseToDsl(unittest.TestCase):
    def test_basic_line_shape(self):
        course = {"课程名称": "高等数学", "教师": "张老师", "教室": "10-A309",
                  "周次": "1-2", "上课时间": "1-1,1-2"}
        lines = m.course_to_dsl_lines(course)
        self.assertEqual(lines, ["高等数学 @ 1 1 w1,2 10-A309 张老师"])

    def test_slot_range(self):
        course = {"课程名称": "大学英语", "教师": "李老师", "教室": "10-B202",
                  "周次": "1-4", "上课时间": "2-1,2-4"}
        lines = m.course_to_dsl_lines(course)
        self.assertEqual(lines, ["大学英语 @ 2 1-2 w1,2,3,4 10-B202 李老师"])

    def test_parity_filters_weeks(self):
        course = {"课程名称": "物理", "教师": "刘老师", "教室": "10-C101",
                  "周次": "1-6", "上课时间": "3-5,3-6(双)"}
        lines = m.course_to_dsl_lines(course)
        self.assertEqual(lines, ["物理 @ 3 3 w2,4,6 10-C101 刘老师"])

    def test_no_time_falls_back_to_day1_slot1(self):
        course = {"课程名称": "在线课", "教师": "陈老师", "教室": "",
                  "周次": "1-8", "上课时间": "自行在线学习"}
        lines = m.course_to_dsl_lines(course)
        self.assertEqual(lines, ["在线课 @ 1 1 w1,2,3,4,5,6,7,8 陈老师"])

    def test_title_always_first_token(self):
        course = {"课程名称": "名", "教师": "", "教室": "",
                  "周次": "1", "上课时间": "5-1"}
        lines = m.course_to_dsl_lines(course)
        self.assertEqual(lines, ["名 @ 5 1 w1"])


class TestToDsl(unittest.TestCase):
    def test_header_and_body(self):
        courses = [{"课程名称": "课", "教师": "", "教室": "",
                    "周次": "1-2", "上课时间": "1-1,1-2"}]
        dsl = m.to_dsl(courses)
        lines = dsl.splitlines()
        # 头部 3 行注释 + 1 空行，然后是课程行
        self.assertTrue(all(l.startswith("#") for l in lines[:3]))
        self.assertEqual(lines[3], "")
        self.assertEqual(lines[4], "课 @ 1 1 w1,2")
        self.assertTrue(dsl.endswith("\n"))

    def test_dsl_roundtrip_matches_dart_parser_contract(self):
        """生成的 DSL 行必须符合 DSL_FORMAT.md：名 @ day slot [w...] [位置] [教师]"""
        courses = [
            {"课程名称": "高等数学", "教师": "张老师", "教室": "10-A309",
             "周次": "1-16", "上课时间": "1-1,1-2"},
            {"课程名称": "体育", "教师": "王老师", "教室": "操场",
             "周次": "1-16(单)", "上课时间": "4-9,4-10"},
        ]
        dsl = m.to_dsl(courses)
        body = [l for l in dsl.splitlines() if l and not l.startswith("#")]
        self.assertEqual(len(body), 2)
        for line in body:
            self.assertIn(" @ ", line)
            name, rest = line.split(" @ ", 1)
            self.assertTrue(name)
            tokens = rest.split()
            day, slot = tokens[0], tokens[1]
            self.assertTrue(1 <= int(day) <= 7)
            self.assertLessEqual(int(slot.split("-")[-1]), 5)  # DSL slot <= 5
            # 第 3 个 token（若有）必须是 w 周次；位置/教师只能排在 w 之后
            if len(tokens) >= 3:
                self.assertTrue(tokens[2].startswith("w"),
                                f"token[2] 应为周次 w..., got {tokens[2]}")

    def test_no_at_in_course_names(self):
        course = {"课程名称": "课@名", "教师": "", "教室": "",
                  "周次": "1", "上课时间": "1-1"}
        lines = m.course_to_dsl_lines(course)
        # DSL 规范不允许课程名含 @；脚本原样输出，此处记录现状防止回归检测缺失
        self.assertEqual(lines, ["课@名 @ 1 1 w1"])


class TestLoginErrorClassification(unittest.TestCase):
    """login() 的错误分类：用 mock 响应驱动，不发网络请求。"""

    def _run_login(self, body_text, url="https://jiaowu.sicau.edu.cn/jiaoshi/bangong/check.asp"):
        def fake_get(url_, headers=None, timeout=None):
            resp = mock.Mock()
            resp.status_code = 200
            resp.content = (
                '<html><form name="form1">'
                '<input name="sign" value="s"/><input name="hour_key" value="h"/>'
                "</form></html>"
            ).encode("gbk")
            resp.text = resp.content.decode("gbk")
            resp.raise_for_status = lambda: None
            return resp

        def fake_post(url_, data=None, headers=None, allow_redirects=True, timeout=None):
            resp = mock.Mock()
            resp.status_code = 200
            resp.content = body_text.encode("gbk")
            resp.text = body_text
            resp.url = url
            resp.raise_for_status = lambda: None
            return resp

        session = mock.Mock()
        session.get = fake_get
        session.post = fake_post
        return m.login(session, "202406981", "pw")

    def test_policy_lock_raises_policy_error(self):
        body = ("<script language=javascript>alert('该账号必须采用扫码或统一身份认证方式登录！');"
                "window.location.href='../../../index.asp'</script>")
        with self.assertRaises(m.SicauLoginPolicyError) as ctx:
            self._run_login(body)
        self.assertIn("扫码", str(ctx.exception))
        self.assertIn("browser.py", str(ctx.exception))

    def test_bad_credential_raises_cred_error(self):
        body = "<script language=javascript>alert('登录信息错误，请重新登录！');</script>"
        with self.assertRaises(m.SicauBadCredentialError):
            self._run_login(body)

    def test_unknown_alert_raises_runtime_error(self):
        body = "<script language=javascript>alert('其它错误');</script>"
        with self.assertRaises(RuntimeError) as ctx:
            self._run_login(body)
        self.assertNotIsInstance(ctx.exception, (m.SicauLoginPolicyError, m.SicauBadCredentialError))
        self.assertIn("其它错误", str(ctx.exception))

    def test_success_page_passes(self):
        # 登录成功判定：URL 含 index1.asp
        body = "<html>学生-课业信息 202406981</html>"
        self._run_login(body, url="https://jiaowu.sicau.edu.cn/jiaoshi/index1.asp")


class TestConstants(unittest.TestCase):
    def test_default_semester_is_current(self):
        # 默认学期应滚动更新；当前学校在 2026-2027 学年（2027-01 实测）
        self.assertEqual(m.DEFAULT_SEMESTER, "2026-2027-1")

    def test_default_timeout_relaxed(self):
        # 校外公网实测登录页 22-49s，15s 必超时
        self.assertGreaterEqual(m.DEFAULT_TIMEOUT, 30)

    def test_decode_gbk_bytes(self):
        raw = "课程名称".encode("gbk")
        self.assertEqual(m._decode_sicau_bytes(raw), "课程名称")

    def test_decode_declared_charset(self):
        raw = b'<meta charset="gb2312"><p>' + "测试".encode("gbk") + b"</p>"
        self.assertEqual(m._decode_sicau_bytes(raw), '<meta charset="gb2312"><p>测试</p>')


if __name__ == "__main__":
    unittest.main(verbosity=2)
