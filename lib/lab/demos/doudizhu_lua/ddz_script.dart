// lib/lab/demos/doudizhu_lua/ddz_script.dart
//
// 斗地主（Doudizhu）Lua 状态机 — Relay-v3 服务端权威实现。
//
// ## 规则范围（标准三人斗地主）
//
//   54 张牌（含大小王），每人 17 张，底牌 3 张。
//   叫分：1 / 2 / 3 分，3 分立即定地主；三家不叫 → 重新发牌。
//   地主拿底牌（20 张）先出。
//   牌型：单张 / 对子 / 三张 / 三带一 / 三带二 / 顺子（≥5）/ 连对（≥3 对）
//         / 飞机 / 飞机带单 / 飞机带对 / 四带二 / 四带两对 / 炸弹 / 王炸。
//   压牌：同牌型同长度比大小；炸弹压非炸弹；王炸最大。
//   两家连续不要 → 上一手出牌者重新领出。
//   地主先出完 → 地主胜；任一农民先出完 → 农民胜。
//
// ## 状态机
//
//   lobby →（房主 START，需 3 人）→ bidding →（地主确定）→ playing → ended
//   ended →（房主 RESET）→ lobby
//   叫分轮空 → bidding（重新发牌）
//   对局中有人离开 → ended（winner = "aborted"）
//
// ## context
//
//   host_id        : string        房主
//   players        : {did → alias}
//   seats          : [did, ...]    入座顺序（出牌顺序按此轮转）
//   hands          : {did → [card]} 手牌（共享快照；UI 只渲染自己的手牌）
//   bottom         : [card × 3]    底牌（定地主前对所有人可见，定地主后并入地主手牌）
//   landlord       : did?
//   bid_index      : int           当前叫分者在 seats 中的下标（1 起）
//   bids           : [{did, score}]
//   highest_bid    : int
//   highest_bidder : did?
//   turn           : did?          当前出牌者
//   last_play      : {did, t, r, n, cards}?
//   pass_count     : int           连续「不要」次数
//   winner         : "landlord" | "farmers" | "aborted" | nil
//   history        : [{t:"play"|"pass", did, ...}]

const String kDdzScript = r'''
-- ============== 牌值 ==============

function rank_of(id)
  if id == 52 then return 16 end
  if id == 53 then return 17 end
  if id < 0 or id > 51 then return 0 end
  return id % 13 + 3
end

-- 手牌排序：大 → 小（插入排序；牌数最多 20，足够）
function sort_desc(a)
  for i = 2, #a do
    local x = a[i]
    local j = i - 1
    while j >= 1 and rank_of(a[j]) < rank_of(x) do
      a[j + 1] = a[j]
      j = j - 1
    end
    a[j + 1] = x
  end
  return a
end

-- ============== 牌型识别 ==============

-- 返回 {t=牌型, r=主牌大小, n=张数}；非法组合返回 nil。
function analyze(cards)
  local n = #cards
  if n == 0 then return nil end

  local vals = {}
  for i = 1, n do vals[i] = rank_of(tonumber(cards[i]) or -1) end
  table.sort(vals, function(a, b) return a > b end)

  local cnt = {}
  for i = 1, n do cnt[vals[i]] = (cnt[vals[i]] or 0) + 1 end

  local ranks = {}
  for k, _ in pairs(cnt) do table.insert(ranks, k) end
  table.sort(ranks)

  -- 王炸
  if n == 2 and cnt[16] == 1 and cnt[17] == 1 then
    return { t = "rocket", r = 17, n = 2 }
  end
  -- 炸弹
  if n == 4 and #ranks == 1 then
    return { t = "bomb", r = ranks[1], n = 4 }
  end
  if n == 1 then return { t = "single", r = vals[1], n = 1 } end
  if n == 2 and #ranks == 1 then return { t = "pair", r = ranks[1], n = 2 } end
  if n == 3 and #ranks == 1 then return { t = "trio", r = ranks[1], n = 3 } end

  -- 三带一（只有两家点数，其中一家 3 张）
  if n == 4 and #ranks == 2 then
    if cnt[ranks[1]] == 3 then return { t = "trio1", r = ranks[1], n = 4 } end
    if cnt[ranks[2]] == 3 then return { t = "trio1", r = ranks[2], n = 4 } end
  end
  -- 三带二
  if n == 5 and #ranks == 2 then
    if cnt[ranks[1]] == 3 and cnt[ranks[2]] == 2 then
      return { t = "trio2", r = ranks[1], n = 5 }
    end
    if cnt[ranks[2]] == 3 and cnt[ranks[1]] == 2 then
      return { t = "trio2", r = ranks[2], n = 5 }
    end
  end

  -- 顺子（≥5 张连续单张，最大 A）
  if n >= 5 and #ranks == n and ranks[n] <= 14 then
    local seq = true
    for i = 2, n do
      if ranks[i] ~= ranks[i - 1] + 1 then seq = false break end
    end
    if seq then return { t = "straight", r = ranks[n], n = n } end
  end

  -- 连对（≥3 对连续对子，最大 A）
  if n >= 6 and n % 2 == 0 and #ranks == n / 2 and ranks[1] >= 3 and ranks[#ranks] <= 14 then
    local all2 = true
    for i = 1, #ranks do
      if cnt[ranks[i]] ~= 2 then all2 = false break end
    end
    if all2 then
      local seq = true
      for i = 2, #ranks do
        if ranks[i] ~= ranks[i - 1] + 1 then seq = false break end
      end
      if seq then return { t = "pairchain", r = ranks[#ranks], n = n } end
    end
  end

  -- 可作为飞机机身的点数（三张，且 ≤ A）
  local tri = {}
  for _, r in ipairs(ranks) do
    if cnt[r] >= 3 and r <= 14 then table.insert(tri, r) end
  end

  -- lo 起连续 k 个点数都恰好 3 张
  local function window3(lo, k)
    for v = lo, lo + k - 1 do
      if (cnt[v] or 0) ~= 3 then return false end
    end
    return true
  end

  -- 纯飞机
  if n % 3 == 0 then
    local k = n / 3
    if k >= 2 and #ranks == k and ranks[#ranks] <= 14 then
      local all3 = true
      for _, r in ipairs(ranks) do
        if cnt[r] ~= 3 then all3 = false end
      end
      if all3 then
        local seq = true
        for i = 2, k do
          if ranks[i] ~= ranks[i - 1] + 1 then seq = false end
        end
        if seq then return { t = "plane", r = ranks[#ranks], n = n } end
      end
    end
  end

  -- 飞机带单
  if n % 4 == 0 then
    local k = n / 4
    if k >= 2 then
      for _, lo in ipairs(tri) do
        local hi = lo + k - 1
        if hi <= 14 and window3(lo, k) then
          return { t = "plane1", r = hi, n = n }
        end
      end
    end
  end

  -- 飞机带对
  if n % 5 == 0 then
    local k = n / 5
    if k >= 2 then
      for _, lo in ipairs(tri) do
        local hi = lo + k - 1
        if hi <= 14 and window3(lo, k) then
          local wok = true
          local wc = 0
          for _, r in ipairs(ranks) do
            if r < lo or r > hi then
              if cnt[r] ~= 2 then wok = false break end
              wc = wc + 1
            end
          end
          if wok and wc == k then
            return { t = "plane2", r = hi, n = n }
          end
        end
      end
    end
  end

  -- 四带二
  if n == 6 then
    for _, r in ipairs(ranks) do
      if cnt[r] == 4 then return { t = "four2", r = r, n = 6 } end
    end
  end
  -- 四带两对
  if n == 8 then
    for _, r in ipairs(ranks) do
      if cnt[r] == 4 then
        local others = 0
        local ok = true
        for _, k in ipairs(ranks) do
          if k ~= r then
            others = others + 1
            if cnt[k] ~= 2 then ok = false end
          end
        end
        if ok and others == 2 then return { t = "four22", r = r, n = 8 } end
      end
    end
  end

  return nil
end

-- a 能否压过 b（b 为 nil = 领出）
function play_beats(a, b)
  if a == nil then return false end
  if b == nil then return true end
  if a.t == "rocket" then return true end
  if b.t == "rocket" then return false end
  if a.t == "bomb" and b.t ~= "bomb" then return true end
  if b.t == "bomb" and a.t ~= "bomb" then return false end
  if a.t ~= b.t then return false end
  if a.n ~= b.n then return false end
  return a.r > b.r
end

-- ============== 发牌 ==============

function deal(c)
  local deck = {}
  for i = 0, 53 do table.insert(deck, i) end
  for i = #deck, 2, -1 do
    local j = math.random(i)
    deck[i], deck[j] = deck[j], deck[i]
  end

  c.hands = {}
  for i = 1, #c.seats do
    local did = c.seats[i]
    local h = {}
    for k = 1, 17 do
      table.insert(h, deck[(i - 1) * 17 + k])
    end
    sort_desc(h)
    c.hands[did] = h
  end

  c.bottom = {}
  for k = 52, 54 do table.insert(c.bottom, deck[k]) end

  c.bids = {}
  c.highest_bid = 0
  c.highest_bidder = nil
  c.bid_index = 1
  c.turn = nil
  c.last_play = nil
  c.pass_count = 0
  c.history = {}
  c.landlord = nil
  c.winner = nil
  state = "bidding"
end

-- 下一个座位（按 seats 循环）
function next_seat(c, did)
  if #c.seats == 0 then return nil end
  for i = 1, #c.seats do
    if c.seats[i] == did then
      local j = i % #c.seats + 1
      return c.seats[j]
    end
  end
  return c.seats[1]
end

-- 从手牌移除一组牌；不存在/数量不足返回 nil。
function remove_cards(hand, cards)
  local need = {}
  for i = 1, #cards do
    local id = tonumber(cards[i]) or -1
    need[id] = (need[id] or 0) + 1
  end
  local counts = {}
  for i = 1, #hand do
    counts[hand[i]] = (counts[hand[i]] or 0) + 1
  end
  for id, k in pairs(need) do
    if (counts[id] or 0) < k then return nil end
  end
  local out = {}
  for i = 1, #hand do
    local id = hand[i]
    local k = need[id] or 0
    if k > 0 then
      need[id] = k - 1
    else
      table.insert(out, id)
    end
  end
  return out
end

-- 叫分结束：定地主 / 无人叫则重发
function finish_bidding(c)
  if c.highest_bidder == nil then
    deal(c)
    return
  end
  c.landlord = c.highest_bidder
  local hand = c.hands[c.landlord] or {}
  for i = 1, #c.bottom do table.insert(hand, c.bottom[i]) end
  sort_desc(hand)
  c.hands[c.landlord] = hand
  c.turn = c.landlord
  c.last_play = nil
  c.pass_count = 0
  c.history = {}
  state = "playing"
end

-- ============== on_* ==============

on_init = function(c, p)
  c.host_id = p.device_id
  c.players = {}
  c.players[p.device_id] = p.alias
  c.seats = { p.device_id }
  c.hands = {}
  c.bottom = {}
  c.landlord = nil
  c.bid_index = 1
  c.bids = {}
  c.highest_bid = 0
  c.highest_bidder = nil
  c.turn = nil
  c.last_play = nil
  c.pass_count = 0
  c.winner = nil
  c.history = {}
  c.max_players = p.max_players or 3
  c.action_permissions = {
    START = "host",
    BID   = "current_player",
    PLAY  = "current_player",
    PASS  = "current_player",
    RESET = "host",
  }
  state = "lobby"
  return c
end

on_join = function(c, p)
  local did = p.device_id
  if c.players[did] ~= nil then
    -- 断线重连：座位/手牌都在，什么都不做
    c.players[did] = p.alias or c.players[did]
    return c
  end
  if #c.seats >= (c.max_players or 3) then
    c.rejected_join = c.rejected_join or {}
    c.rejected_join[did] = true
    return c
  end
  c.players[did] = p.alias
  table.insert(c.seats, did)
  return c
end

on_leave = function(c, p)
  local did = p.device_id
  c.players[did] = nil
  c.hands[did] = nil
  local ns = {}
  for i = 1, #c.seats do
    if c.seats[i] ~= did then table.insert(ns, c.seats[i]) end
  end
  c.seats = ns
  if c.host_id == did and #c.seats > 0 then
    c.host_id = c.seats[1]
  end
  if state == "bidding" or state == "playing" then
    c.winner = "aborted"
    c.turn = nil
    state = "ended"
  end
  return c
end

on_action_START = function(c, p)
  if p.device_id ~= c.host_id then return c end
  if state ~= "lobby" then return c end
  if #c.seats < 3 then return c end
  deal(c)
  return c
end

on_action_BID = function(c, p)
  if state ~= "bidding" then return c end
  if c.seats[c.bid_index] ~= p.device_id then return c end
  local score = tonumber(p.score) or -1
  if score < 0 or score > 3 then return c end
  if score > 0 and score <= c.highest_bid then return c end

  table.insert(c.bids, { did = p.device_id, score = score })
  if score > c.highest_bid then
    c.highest_bid = score
    c.highest_bidder = p.device_id
  end

  if c.highest_bid == 3 or c.bid_index >= #c.seats then
    finish_bidding(c)
    return c
  end
  c.bid_index = c.bid_index + 1
  return c
end

on_action_PLAY = function(c, p)
  if state ~= "playing" then return c end
  if c.turn ~= p.device_id then return c end
  local cards = p.cards
  if type(cards) ~= "table" or #cards == 0 then return c end

  local info = analyze(cards)
  if info == nil then return c end
  if not play_beats(info, c.last_play) then return c end

  local hand = c.hands[p.device_id]
  if hand == nil then return c end
  local rest = remove_cards(hand, cards)
  if rest == nil then return c end

  c.hands[p.device_id] = rest
  c.last_play = { did = p.device_id, t = info.t, r = info.r, n = info.n, cards = cards }
  c.pass_count = 0
  table.insert(c.history, { t = "play", did = p.device_id, pt = info.t, pr = info.r, cards = cards })

  if #rest == 0 then
    if p.device_id == c.landlord then
      c.winner = "landlord"
    else
      c.winner = "farmers"
    end
    c.turn = nil
    state = "ended"
  else
    c.turn = next_seat(c, p.device_id)
  end
  return c
end

on_action_PASS = function(c, p)
  if state ~= "playing" then return c end
  if c.turn ~= p.device_id then return c end
  if c.last_play == nil then return c end
  if c.last_play.did == p.device_id then return c end

  c.pass_count = c.pass_count + 1
  table.insert(c.history, { t = "pass", did = p.device_id })

  if c.pass_count >= 2 then
    -- 两家不要 → 上一手出牌者重新领出
    local leader = c.last_play.did
    c.last_play = nil
    c.pass_count = 0
    c.turn = leader
  else
    c.turn = next_seat(c, p.device_id)
  end
  return c
end

on_action_RESET = function(c, p)
  if p.device_id ~= c.host_id then return c end
  c.hands = {}
  c.bottom = {}
  c.bids = {}
  c.highest_bid = 0
  c.highest_bidder = nil
  c.landlord = nil
  c.bid_index = 1
  c.turn = nil
  c.last_play = nil
  c.pass_count = 0
  c.winner = nil
  c.history = {}
  state = "lobby"
  return c
end

return {
  definition = { functions = {
    "on_init", "on_join", "on_leave",
    "on_action_START", "on_action_BID",
    "on_action_PLAY", "on_action_PASS", "on_action_RESET",
  }},
  on_init = on_init,
  on_join = on_join,
  on_leave = on_leave,
  on_action_START = on_action_START,
  on_action_BID = on_action_BID,
  on_action_PLAY = on_action_PLAY,
  on_action_PASS = on_action_PASS,
  on_action_RESET = on_action_RESET,
}
''';