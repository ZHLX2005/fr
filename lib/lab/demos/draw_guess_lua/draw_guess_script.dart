// lib/lab/demos/draw_guess_lua/draw_guess_script.dart
//
// 你画我猜（联机）—— Relay-v3 Lua 状态机脚本（随 demo 走，纯 Lua，服务端零改动）。
//
// ## 状态机
//
// ```
//   CreateRoom      → state="lobby"   房主独坐，等加入
//   join            → state="lobby"   满员/开局后加入被拒（rejected_join）
//   ACK × 全员(≥2)  → state="ready"   就绪门（新成员加入会重开门）
//   START (host)    → state="playing" 开局：round=1，定画手、抽词、清画板
//   DRAW/CLEAR/UNDO → 画手作图（phase="drawing"）
//   GUESS           → 猜词（非画手）；全中 / 超时 → phase="turn_end"
//   NEXT_TURN       → 下一回（轮换画手）；round=TOTAL_ROUNDS → state="ended"
//   RESET (host)    → state="lobby"   再来一局（ended/playing 皆可）
//   CHAT/EMOJI      → #153 对话系统（game_kit 共享段；与国际象棋完全一致）
// ```
//
// ## 服务端权威（客户端只读，禁止自查）
//
//   - `host_id`    : 房主 device_id
//   - `drawer_id`  : 本轮画手（服务端按 `order` 轮换；客户端不得自己猜谁是画手）
//   - `scores`     : { device_id → int } 权威计分
//   - `word`       : 本轮题面（drawing 期间由服务端按 device 裁剪；turn_end 全员可见）
//   - `mask`       : 非画手看到的掩码（逐字符揭示；画手客户端直接看 word）
//   - `turn_phase` : "drawing" | "turn_end"（playing 内部子阶段）
//
// ## 词保密（UI 级 + 服务端声明式裁剪）
//
//   明文词保存在 `c.word`。begin_turn 通过 `private_fields` / `private_viewers`
//   向 Relay-v3 声明只有当前画手可见；end_turn 揭晓时清空声明，全员可见。
//   客户端 `_headerWordText` 只做 UI 级判断（画手渲染 word，猜手渲染 mask），
//   两层防线互不替代。词由 Lua 服务端抽取，绝不由客户端作为 action 参数上传，
//   故 history.params 不泄词。
//
// ## 对话系统（#153，对齐国际象棋）
//
//   与 chess_script.dart 同一拼装方式：lifecycle → actions（空）→
//   kEmojiScriptSegment + kChatScriptSegment → assembler 生成 return 表。
//   服务端字段 = c.emojiRing / c.chatRing（EMOJI 收 emoji_id、CHAT 收 text，
//   环 16、1.5s 节流、同人同图合并 count）——与 chess 完全同一套共享段。
//   旧 #142 自定义 EMOTE（整数白名单 + emoteFeed）整体退役。
//
// ## 封顶（参考 Skribbl config + drawguess 归一化）
//
//   - 单次 action 点数 ≤ MAX_STROKE_POINTS（客户端已按 200/批预裁剪）；
//     #172 r1 起同一笔（stroke_id 相同）的多个批次**追加进同一条 path**，
//     path 的总点数可超过该上限，总量仍受 MAX_TOTAL_POINTS 约束；
//   - 历史 stroke 数 ≤ MAX_STROKES；总点数 ≤ MAX_TOTAL_POINTS（超限从最旧整条丢弃）
//   - 猜词 feed 环缓冲 ≤ 20；点/词均服务端洗牌避免泄漏
//
// ## 已知边界（留在总结）
//
//   - relay 的 `history[]` 会原样记录每次 action 的 params，DRAW 的笔迹点也随之进
//     history —— 长局下 snapshot 体积随 history 线性增长。Lua 无法裁剪 history；
//     如需根治需服务端「历史封顶 / DRAW 不进历史」改动，本轮不碰（服务端零改动）。
//   - `os.time()` 精度为秒；超时/揭晓校验用 deadline - 1 秒容差吸收客户端提前触发。

import '../../../core/game_kit/chat/chat_script.dart' show kChatScriptSegment;
import '../../../core/game_kit/emoji/emoji_script.dart' show kEmojiScriptSegment;
import '../../../core/game_kit/emoji/lua_script_assembler.dart' show assembleLuaScript;

/// lifecycle 段：helpers + 生命周期 handler + 全部游戏 action（除共享 CHAT/EMOJI）。
const String kDrawGuessLifecycle = r'''
-- ════════════════════════════════════════════════════
-- 你画我猜 · 服务端权威 Lua
-- ════════════════════════════════════════════════════

local ROUND_SECONDS   = 90
local TURN_END_SECONDS = 8
local MIN_PLAYERS     = 2
local TOTAL_ROUNDS    = 3
local MAX_STROKES     = 240
local MAX_STROKE_POINTS = 200
local MAX_TOTAL_POINTS  = 10000
-- ★ #text 是字节长度：中文每字 3 字节，60 字节 ≈ 20 个汉字
local MAX_GUESS_LEN   = 60
local FEED_CAP        = 20

-- 中文词表（ISC 许可，源自 coursexmcupublic/guess-draw-game words.json）
local WORDS = {
  "苹果", "汽车", "房子", "猫咪", "太阳", "月亮", "树木", "花朵",
  "飞机", "船只", "鸟儿", "鱼儿", "蛋糕", "冰淇淋", "雨伞", "眼镜",
  "电脑", "手机", "书本", "铅笔", "足球", "篮球", "自行车", "钟表",
  "蝴蝶", "兔子", "大象", "狮子", "熊猫", "企鹅", "长颈鹿", "老虎",
  "草莓", "香蕉", "西瓜", "葡萄", "橘子", "菠萝", "樱桃", "桃子",
  "山峰", "海浪", "彩虹", "闪电", "雪花", "星星", "云朵", "火焰",
  "小狗", "小鸟", "青蛙", "蜗牛", "蚂蚁", "蜜蜂", "螃蟹", "章鱼",
  "城堡", "桥梁", "塔楼", "灯塔", "帐篷", "摩天轮", "滑梯", "秋千",
}

-- ── UTF-8 字符数组（中文字符级编辑距离 / 掩码用）──
function utf8_chars(s)
  local out = {}
  local i = 1
  local n = #s
  while i <= n do
    local b = s:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4
    elseif b >= 0xE0 then len = 3
    elseif b >= 0xC0 then len = 2 end
    out[#out + 1] = s:sub(i, i + len - 1)
    i = i + len
  end
  return out
end

-- ── Levenshtein（字符级，距离上限 2；超限即返 3）──
function edit_distance(a, b)
  local la, lb = #a, #b
  local diff = la - lb
  if diff < 0 then diff = -diff end
  if diff > 2 then return 3 end
  local prev, cur = {}, {}
  for j = 0, lb do prev[j] = j end
  for i = 1, la do
    cur[0] = i
    local rowMin = i
    for j = 1, lb do
      local cost = (a[i] == b[j]) and 0 or 1
      cur[j] = math.min(cur[j - 1] + 1, prev[j] + 1, prev[j - 1] + cost)
      if cur[j] < rowMin then rowMin = cur[j] end
    end
    if rowMin > 2 then return 3 end
    prev, cur = cur, prev
  end
  return prev[lb]
end

-- ── 帮助：计玩家数 ──
function count_players(c)
  local n = 0
  for _ in pairs(c.players) do n = n + 1 end
  return n
end

-- ── 帮助：顺序表（服务端权威轮换顺序，join 序）移除某 id ──
function order_remove(c, id)
  for i = #c.order, 1, -1 do
    if c.order[i] == id then table.remove(c.order, i) end
  end
end

-- ── 角色权限检查（c.action_permissions 单点真相）──
function role_check(c, p, action)
  local rule = c.action_permissions[action]
  if rule == nil or rule == "any" then return true end
  if c.players[p.device_id] == nil then return false end
  if rule == "host" then return p.device_id == c.host_id end
  if rule == "drawer" then
    return state == "playing" and c.turn_phase == "drawing"
        and p.device_id == c.drawer_id
  end
  if rule == "guesser" then
    return state == "playing" and c.turn_phase == "drawing"
        and p.device_id ~= c.drawer_id
  end
  return false
end

-- ── 抽词（服务端摇号；尽量不重复）──
function pick_word(c)
  c.used_words = c.used_words or {}
  local function used(w)
    for _, u in ipairs(c.used_words) do if u == w then return true end end
    return false
  end
  for _ = 1, 200 do
    local w = WORDS[math.random(#WORDS)]
    if not used(w) then table.insert(c.used_words, w); return w end
  end
  local w = WORDS[math.random(#WORDS)]
  table.insert(c.used_words, w)
  return w
end

-- ── 掩码 ──
function make_mask(c, revealed)
  local n = #c.word_chars
  if revealed > n - 1 then revealed = n - 1 end
  if revealed < 0 then revealed = 0 end
  local parts = {}
  for i = 1, n do
    if i <= revealed then parts[#parts + 1] = c.word_chars[i]
    else parts[#parts + 1] = "＿" end
  end
  return table.concat(parts, " ")
end

function build_mask(c)
  c.word_chars = utf8_chars(c.word)
  c.word_len = #c.word_chars
  c.revealed = 0
  c.mask = make_mask(c, 0)
end

function refresh_mask(c)
  if c.word == nil then return end
  local elapsed = os.time() - (c.round_started_at or os.time())
  local revealEvery = math.floor(ROUND_SECONDS / 4)
  if revealEvery < 1 then revealEvery = 1 end
  local target = math.floor(elapsed / revealEvery)
  if target > #c.word_chars - 1 then target = #c.word_chars - 1 end
  if target ~= c.revealed then
    c.revealed = target
    c.mask = make_mask(c, target)
  end
end

-- ── 猜词 feed（环 20；correct 的 text 只存加分数字，不落题面）──
function push_feed(c, kind, from, text)
  c.guessFeed = c.guessFeed or {}
  c.guessSeq = (c.guessSeq or 0) + 1
  table.insert(c.guessFeed, {
    kind = kind,
    from = from,
    text = text,
    alias = (from and c.players[from]) or nil,
    seq = c.guessSeq,
    ts = os.time() * 1000,
  })
  if #c.guessFeed > FEED_CAP then table.remove(c.guessFeed, 1) end
end

function guess_rate_limited(c, p, now)
  c.lastGuessAt = c.lastGuessAt or {}
  local last = c.lastGuessAt[p.device_id] or 0
  if now - last < 1000 then return true end
  c.lastGuessAt[p.device_id] = now
  return false
end

-- ── 回合推进 ──
function guessers_left(c)
  local n = 0
  for _, id in ipairs(c.order) do
    if c.players[id] ~= nil and id ~= c.drawer_id and c.guessed[id] ~= true then
      n = n + 1
    end
  end
  return n
end

function end_turn(c)
  if c.turn_phase ~= "drawing" then return end
  c.turn_phase = "turn_end"
  c.turn_end_deadline = os.time() + TURN_END_SECONDS
  c.revealed = #c.word_chars
  c.mask = c.word
  -- 揭晓：撤销 per-device 裁剪声明，turn_end 全员可见 word
  c.private_fields = nil
  c.private_viewers = nil
  push_feed(c, "system", nil, "题面揭晓：" .. c.word)
end

function begin_turn(c)
  local count = #c.order
  if count == 0 then return end
  local drawer = c.order[((c.round_no - 1) % count) + 1]
  c.drawer_id = drawer
  c.word = pick_word(c)
  -- drawing 期间仅画手可见明文 word；服务端按声明裁剪 WS / HTTP snapshot
  c.private_fields = { "word" }
  c.private_viewers = {}
  c.private_viewers[c.drawer_id] = true
  build_mask(c)
  c.paths = {}
  c.total_points = 0
  c.guessed = {}
  c.turn_phase = "drawing"
  c.round_started_at = os.time()
  c.deadline = os.time() + ROUND_SECONDS
  c.turn_end_deadline = nil
  local alias = c.players[drawer] or drawer
  push_feed(c, "system", nil, "本轮画手：" .. alias .. " · 题面 " .. c.mask)
end

function start_rounds(c)
  c.scores = {}
  for _, id in ipairs(c.order) do
    if c.players[id] ~= nil then c.scores[id] = 0 end
  end
  c.used_words = {}
  c.guessFeed = {}
  c.guessSeq = 0
  c.round_no = 1
  c.total_rounds = TOTAL_ROUNDS
  state = "playing"
  begin_turn(c)
end

function end_game(c)
  state = "ended"
  c.winner = nil
  local best = -1
  for id, sc in pairs(c.scores) do
    if sc > best then best = sc; c.winner = id end
  end
  c.turn_phase = "ended"
end

function mark_correct(c, p)
  local remaining = math.max(0, (c.deadline or os.time()) - os.time())
  local speed = math.floor(50 * remaining / ROUND_SECONDS)
  local gain = 100 + speed
  c.guessed[p.device_id] = true
  c.scores[p.device_id] = (c.scores[p.device_id] or 0) + gain
  c.scores[c.drawer_id] = (c.scores[c.drawer_id] or 0) + 50
  push_feed(c, "correct", p.device_id, tostring(gain))
  if guessers_left(c) == 0 then end_turn(c) end
end

-- ══════════ 元函数 ══════════

on_init = function(c, p)
  math.randomseed(os.time())
  -- #172 r1：线上 relay 的 on_init 只收到 initial_params（不含身份字段），
  -- 身份是 on_join 才给的（alias/device_id）→ 房主改由「首个 join 者」担任。
  -- 老服务端若仍在 on_init 传 device_id/alias → 沿用旧口径（向后兼容）。
  local host = p.device_id
  c.host_id = host
  c.players = {}
  c.order = {}
  if host ~= nil then
    c.players[host] = p.alias
    table.insert(c.order, host)
  end
  c.ready = {}
  c.scores = {}
  if host ~= nil then c.scores[host] = 0 end
  c.max_players = p.max_players or 8
  c.action_permissions = {
    ACK           = "any",
    START         = "host",
    DRAW          = "drawer",
    CLEAR         = "drawer",
    UNDO          = "drawer",
    GUESS         = "guesser",
    ROUND_TIMEOUT = "any",
    NEXT_TURN     = "any",
    RESET         = "host",
  }
  c.guessFeed = {}
  c.guessSeq = 0
  c.lastGuessAt = {}
  -- #153 对话系统：emoji / chat 环初始化（共享段约定字段）
  c.emojiRing = {}
  c.emojiSeq = 0
  c.chatRing = {}
  c.chatSeq = 0
  state = "lobby"
  return c
end

on_join = function(c, p)
  -- #172 r1：on_init 没拿到身份时（线上 relay 口径）→ 首个 join 者即房主。
  if c.host_id == nil then
    c.host_id = p.device_id
  end
  if c.players[p.device_id] ~= nil then
    c.players[p.device_id] = p.alias
    return c
  end
  -- 开局后仅允许已在名册者重连；新面孔拒绝（防止中途插入扰乱轮换）
  if state ~= "lobby" and state ~= "ready" then
    c.rejected_join = c.rejected_join or {}
    c.rejected_join[p.device_id] = true
    return c
  end
  if count_players(c) >= c.max_players then
    c.rejected_join = c.rejected_join or {}
    c.rejected_join[p.device_id] = true
    return c
  end
  c.players[p.device_id] = p.alias
  table.insert(c.order, p.device_id)
  c.scores[p.device_id] = 0
  c.ready = {}
  state = "lobby"
  return c
end

on_leave = function(c, p)
  c.players[p.device_id] = nil
  order_remove(c, p.device_id)
  c.ready[p.device_id] = nil
  if state == "playing" and c.turn_phase == "drawing" and c.drawer_id == p.device_id then
    push_feed(c, "system", nil, "画手离开，回合提前结束")
    end_turn(c)
  end
  if count_players(c) == 0 then
    c.ready = {}
    c.scores = {}
    c.turn_phase = nil
    state = "lobby"
  elseif state == "ready" then
    c.ready = {}
    state = "lobby"
  end
  return c
end

-- ══════════ 自定义 action ══════════

on_action_ACK = function(c, p)
  if not role_check(c, p, "ACK") then return c end
  if state ~= "lobby" then return c end
  if c.players[p.device_id] == nil then return c end
  c.ready[p.device_id] = true
  local count = count_players(c)
  local aready = 0
  for _, v in pairs(c.ready) do if v then aready = aready + 1 end end
  if count >= MIN_PLAYERS and aready >= count then state = "ready" end
  return c
end

on_action_START = function(c, p)
  if not role_check(c, p, "START") then return c end
  if state ~= "ready" then return c end
  start_rounds(c)
  return c
end

on_action_DRAW = function(c, p)
  if not role_check(c, p, "DRAW") then return c end
  if state ~= "playing" or c.turn_phase ~= "drawing" then return c end
  local points = p.points
  if type(points) ~= "table" then return c end
  local n = #points
  if n < 4 then return c end
  if n % 2 ~= 0 then n = n - 1 end
  if n > MAX_STROKE_POINTS * 2 then n = MAX_STROKE_POINTS * 2 end
  if n < 4 then return c end
  local flat = {}
  for i = 1, n do
    local v = points[i]
    if type(v) ~= "number" then return c end
    flat[i] = v
  end
  local color = p.color
  if type(color) ~= "number" then color = 0x000000 end
  color = math.floor(color) % 0x100000000
  local width = p.width
  if type(width) ~= "number" then width = 4 end
  if width < 1 then width = 1 end
  if width > 24 then width = 24 end
  -- #172 r1：同一笔的增量批次（stroke_id 相同）追加进同一条 path。
  -- 客户端按时间窗/点数窗分批上报 → 对端在作画过程中就能看到笔迹增长；
  -- 撤销仍按「整条 path」撤 → 撤一笔而不是撤最后一批。
  -- 旧客户端不带 stroke_id → 走下面的「每批一条 path」旧语义（向后兼容）。
  local sid = p.stroke_id
  if type(sid) ~= "number" then sid = nil end
  c.paths = c.paths or {}
  c.total_points = c.total_points or 0
  if sid ~= nil then
    -- #172 r1：回溯匹配同一条 path（**不只看最后一条**）。
    -- 为什么要回溯：
    --   · 旧客户端的「每批一条 path」path 可能夹在两批之间；
    --   · 客户端分批上报时，到达顺序不保证（HTTP 各自独立往返）。
    -- 匹配键 = stroke_id + 画手 + 颜色 + 宽度（换色/换宽视为新的一笔）。
    -- 注意 sid ~= nil 是硬门槛：老 path 没有 stroke_id 字段，
    -- 若不判空，`path.stroke_id == nil` 会把老 path 误判成同一条。
    local target = nil
    for i = #c.paths, 1, -1 do
      local path = c.paths[i]
      if path.stroke_id == sid and path.from == p.device_id
         and path.color == color and path.width == width then
        target = path
        break
      end
    end
    if target ~= nil then
      local base = #target.points
      for i = 1, n do
        target.points[base + i] = flat[i]
      end
      c.total_points = c.total_points + (n / 2)
      refresh_mask(c)
      return c
    end
  end
  c.total_points = c.total_points + (n / 2)
  table.insert(c.paths, { points = flat, color = color, width = width, from = p.device_id, stroke_id = sid })
  while c.total_points > MAX_TOTAL_POINTS and #c.paths > 0 do
    local first = table.remove(c.paths, 1)
    c.total_points = c.total_points - (#first.points / 2)
  end
  while #c.paths > MAX_STROKES do
    local first = table.remove(c.paths, 1)
    c.total_points = c.total_points - (#first.points / 2)
  end
  refresh_mask(c)
  return c
end

on_action_CLEAR = function(c, p)
  if not role_check(c, p, "CLEAR") then return c end
  if state ~= "playing" or c.turn_phase ~= "drawing" then return c end
  c.paths = {}
  c.total_points = 0
  return c
end

on_action_UNDO = function(c, p)
  if not role_check(c, p, "UNDO") then return c end
  if state ~= "playing" or c.turn_phase ~= "drawing" then return c end
  if c.paths and #c.paths > 0 then
    local last = table.remove(c.paths, #c.paths)
    c.total_points = math.max(0, (c.total_points or 0) - (#last.points / 2))
  end
  return c
end

on_action_GUESS = function(c, p)
  if not role_check(c, p, "GUESS") then return c end
  if state ~= "playing" or c.turn_phase ~= "drawing" then return c end
  if c.guessed[p.device_id] == true then return c end
  local text = p.text or p.msg
  if type(text) ~= "string" then return c end
  text = text:match("^%s*(.-)%s*$") or text
  if text == "" then return c end
  if #text > MAX_GUESS_LEN then return c end
  local now = p.ts or (os.time() * 1000)
  if guess_rate_limited(c, p, now) then return c end
  if text == c.word then
    mark_correct(c, p)
  else
    local chars = utf8_chars(text)
    if edit_distance(c.word_chars, chars) <= 1 then
      push_feed(c, "close", p.device_id, nil)
    else
      push_feed(c, "chat", p.device_id, text)
    end
  end
  return c
end

on_action_ROUND_TIMEOUT = function(c, p)
  if not role_check(c, p, "ROUND_TIMEOUT") then return c end
  if state ~= "playing" or c.turn_phase ~= "drawing" then return c end
  if os.time() < (c.deadline or 0) - 1 then return c end
  push_feed(c, "system", nil, "时间到！")
  end_turn(c)
  return c
end

on_action_NEXT_TURN = function(c, p)
  if not role_check(c, p, "NEXT_TURN") then return c end
  if state ~= "playing" or c.turn_phase ~= "turn_end" then return c end
  if os.time() < (c.turn_end_deadline or 0) - 1 then return c end
  if c.round_no >= c.total_rounds then
    end_game(c)
  else
    c.round_no = c.round_no + 1
    begin_turn(c)
  end
  return c
end

on_action_RESET = function(c, p)
  if not role_check(c, p, "RESET") then return c end
  if state ~= "ended" and state ~= "playing" then return c end
  c.ready = {}
  c.scores = {}
  for _, id in ipairs(c.order) do
    if c.players[id] ~= nil then c.scores[id] = 0 end
  end
  c.used_words = {}
  c.guessFeed = {}
  c.guessSeq = 0
  c.paths = {}
  c.total_points = 0
  c.turn_phase = nil
  state = "lobby"
  -- 清 emoji / chat 历史（跨局不泄漏；与国际象棋 RESET 同款）
  c.emojiRing = {}
  c.emojiSeq = 0
  c.lastEmojiAt = {}
  c.chatRing = {}
  c.chatSeq = 0
  c.lastChatAt = {}
  return c
end
''';

/// actions 段：draw-guess 的 action 全部在 lifecycle 段内（与旧单文件结构一致），
/// 这里传空段只为满足 assembler 签名（拼接顺序 lifecycle → actions → extras）。
const String kDrawGuessActions = r'''
''';

/// 组装后脚本（含 game_kit 共享 EMOJI + CHAT 段，同 kChessScript 拼装口径）。
/// final 非 const —— assembler 在 runtime 做字符串拼接。
final String kDrawGuessScript = assembleLuaScript(
  lifecycle: kDrawGuessLifecycle,
  actions: kDrawGuessActions,
  extraSegments: [kEmojiScriptSegment, kChatScriptSegment],
);
