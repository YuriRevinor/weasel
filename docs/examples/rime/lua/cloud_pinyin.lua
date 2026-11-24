-- 异步云拼音翻译器（谷歌 / 百度 / 搜狗）
--
-- 这个脚本本身不联网，不会卡住打字：
--   1. 本地没有缓存时，把请求写进上下文属性 weasel_http/request；
--   2. 小狼毫（改过的 WeaselServer.exe）在后台线程发出请求；
--   3. 结果回来后写进 weasel_http/response。这里监听这个属性，收到就刷新候选，
--      小狼毫再通知输入法客户端取回新候选，不需要再按键。
--
-- 请求格式：GET 直接写 URL；POST 写 "POST <url>\n<十六进制请求体>"，
-- 此时回复也是十六进制（Rime 属性是 C 字符串，放不下二进制）。
--
-- 用法（rime_ice.custom.yaml）：
--   engine/translators/@next: lua_translator@*cloud_pinyin
--   "engine/filters/@before 0": lua_filter@*cloud_pinyin_filter
--   cloud_pinyin/provider: google      # google / baidu / sogou

local json = require("json")

local MIN_LEN   = 4     -- 编码少于这么多字母不查云
local QUALITY   = 999   -- 权重调高：在候选流里排在同长度的本地词前面，滤镜不用往后找；
                        -- 最终位置由 cloud_pinyin_filter.lua 固定在第 2 位
local COMMENT   = "☁"   -- 云候选的注释
local MAX_CACHE = 500   -- 最多缓存多少条编码
local RETRY_SEC = 30    -- 请求失败后，同一个编码隔多少秒再试

local REQUEST  = "weasel_http/request"
local RESPONSE = "weasel_http/response"

------------------------------------------------------------------ 工具

local function hex_encode(s)
  return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function hex_decode(h)
  return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
end

local function utf16le_to_utf8(s)
  local out, i = {}, 1
  while i + 1 <= #s do
    local u = string.unpack("<I2", s, i)
    i = i + 2
    if u >= 0xD800 and u <= 0xDBFF and i + 1 <= #s then
      local lo = string.unpack("<I2", s, i)
      if lo >= 0xDC00 and lo <= 0xDFFF then
        u = 0x10000 + ((u - 0xD800) << 10) + (lo - 0xDC00)
        i = i + 2
      end
    end
    out[#out + 1] = utf8.char(u)
  end
  return table.concat(out)
end

local function url_quote(s)
  return (s:gsub("'", "%%27"))
end

------------------------------------------------------------------ 云源
-- 每个云源：request(input) 返回请求字符串；input_of(key) 从请求的键（请求
-- 第一行）反推出编码，不是这个云源的键返回 nil；parse(body, input) 返回
-- { {text=, len=, preedit=, code=}, ... }，失败返回 nil。只用第一个结果。
-- code 是可靠的完整拼音（"zi dai li " 这种，带结尾空格），只有云端给出的
-- 拼音和输入的编码完全对得上时才有；有 code 的云词上屏后会写进用户词库。

local providers = {}

-- 谷歌：["SUCCESS",[["nihao",["你好",...],[],{"annotation":[...],"matched_length":[...]}]]]
providers.google = {
  request = function(input)
    return "https://inputtools.google.com/request?text=" .. url_quote(input) ..
        "&itc=zh-t-i0-pinyin&num=1&cp=0&cs=1&ie=utf-8&oe=utf-8"
  end,
  input_of = function(key)
    local s = key:match("^https://inputtools%.google%.com/request%?text=([^&]*)")
    return s and (s:gsub("%%27", "'"))
  end,
  parse = function(body, input)
    local ok, j = pcall(json.decode, body)
    if not ok or type(j) ~= "table" or j[1] ~= "SUCCESS"
        or type(j[2]) ~= "table" or type(j[2][1]) ~= "table" then
      return nil
    end
    local r = j[2][1]
    local words, extra = r[2] or {}, r[4] or {}
    local list = {}
    for i, w in ipairs(words) do
      local len = (extra.matched_length and extra.matched_length[i]) or #input
      local ann = extra.annotation and extra.annotation[i]
      local preedit = nil
      if type(ann) == "string" and ann:gsub(" ", "") == input:sub(1, len) then
        preedit = ann
      end
      list[#list + 1] = { text = w, len = len, preedit = preedit,
                          code = preedit and preedit .. " " }
    end
    return list
  end,
}

-- 百度：{"status":"T","result":[[["你好",5,{"pinyin":"ni'hao","type":"IMEDICT"}],...]]}
-- 第二项是这个词用掉的编码长度。旧地址 olime.baidu.com 已经停了。
providers.baidu = {
  request = function(input)
    return "https://olimenew.baidu.com/py?input=" .. url_quote(input) ..
        "&inputtype=py&bg=0&ed=5&result=hanzi&resultcoding=utf-8&ch_en=0" ..
        "&clientinfo=web&version=1"
  end,
  input_of = function(key)
    local s = key:match("^https://olimenew%.baidu%.com/py%?input=([^&]*)")
    return s and (s:gsub("%%27", "'"))
  end,
  parse = function(body, input)
    local ok, j = pcall(json.decode, body)
    if not ok or type(j) ~= "table" or j.status ~= "T"
        or type(j.result) ~= "table" or type(j.result[1]) ~= "table" then
      return nil
    end
    local list = {}
    for _, r in ipairs(j.result[1]) do
      if type(r) == "table" and type(r[1]) == "string" then
        local len = tonumber(r[2]) or #input
        local py = type(r[3]) == "table" and r[3].pinyin or nil
        local preedit = nil
        if type(py) == "string"
            and py:gsub("'", "") == input:sub(1, len):gsub("'", "") then
          preedit = py:gsub("'", " ")
        end
        list[#list + 1] = { text = r[1], len = len, preedit = preedit,
                            code = preedit and preedit .. " " }
      end
    end
    -- 百度会纠错（如 kelao 给出"可靠"），拼音和输入对得上的结果优先
    for i, c in ipairs(list) do
      if c.code then
        if i > 1 then table.insert(list, 1, table.remove(list, i)) end
        break
      end
    end
    return list
  end,
}

-- 搜狗（手机版接口，二进制协议）。
-- 算法来自 https://github.com/wanghuafeng/common_utils/blob/master/rong_tools/sogou_cloud_words.py
local SOGOU_URL = "https://shouji.sogou.com/web_ime/mobile.php?durtot=0" ..
    "&h=000000000000000&r=store_mf_wandoujia&v=3.7"
providers.sogou = {
  request = function(input)
    local keys = input:gsub("'", "")
    local token = "\0\5\0\0\0\0\1"
    local data = string.char(#token + #keys + 3) .. token .. string.char(#keys) .. keys
    local x = 0
    for i = 1, #data do x = x ~ data:byte(i) end
    -- 首行空格后面的编码只用来区分缓存（小狼毫不会发出去）
    return "POST " .. SOGOU_URL .. " " .. input .. "\n" ..
        hex_encode(data .. string.char(x))
  end,
  input_of = function(key)
    return key:match("^POST https://shouji%.sogou%.com/%S* ([a-z']+)$")
  end,
  parse = function(body, input)
    local r = hex_decode(body)
    if #r < 0x14 or r:byte(1) + 2 ~= #r then return nil end
    local n = string.unpack("<I2", r, 0x13)
    local pos, list = 0x14, {}
    for _ = 1, math.min(n, 32) do
      if pos + 2 > #r then break end
      local len = string.unpack("<I2", r, pos + 1); pos = pos + 2
      if len > 0 and len <= 0xFF then
        list[#list + 1] = { text = utf16le_to_utf8(r:sub(pos + 1, pos + len)), len = #input }
      end
      pos = pos + len
      if pos + 2 > #r then break end
      len = string.unpack("<I2", r, pos + 1); pos = pos + len + 2
      if pos + 2 > #r then break end
      len = string.unpack("<I2", r, pos + 1); pos = pos + len + 3
    end
    return list
  end,
}

------------------------------------------------------------------ 缓存

local cache, cache_n = {}, 0
local last_response = nil

local function store(key, entry)
  if not cache[key] then
    if cache_n >= MAX_CACHE then cache, cache_n = {}, 0 end
    cache_n = cache_n + 1
  end
  cache[key] = entry
end

-- 请求的键 = 请求字符串的第一行（小狼毫回复时原样带回来）
local function key_of(req)
  return req:match("^[^\n]*")
end

-- 收下小狼毫送回来的结果（格式："<键>\n<body>"，失败时 body 为空）
local function absorb(ctx)
  local resp = ctx:get_property(RESPONSE)
  if resp == "" or resp == last_response then return end
  last_response = resp
  local nl = resp:find("\n", 1, true)
  if not nl then return end
  local key, body = resp:sub(1, nl - 1), resp:sub(nl + 1)
  -- 不记录发出过哪些请求：编码直接从键里反推，所以被新请求顶掉、
  -- 永远等不到回复的请求不会在这里留下任何东西
  for _, p in pairs(providers) do
    local input = p.input_of(key)
    if input then
      local ok, list = false, nil
      if body ~= "" then ok, list = pcall(p.parse, body, input) end
      store(key, (ok and list) or { failed = os.time() })
      return
    end
  end
end

------------------------------------------------------------------ 翻译器

-- 云词上屏后写进用户词库（translator/user_dict），之后就是本地词，会正常调频。
-- 只学有可靠全拼的词：简拼、搜狗（不给拼音）、拼音对不上的都不学。
local function learn(env, ctx)
  if not env.mem then return end
  for _, seg in ipairs(ctx.composition:toSegmentation():get_segments()) do
    local cand = seg:get_selected_candidate()
    if cand and cand:get_genuine().type == "cloud" then
      local code = env.codes[cand.text]
      if code then
        local e = DictEntry()
        e.text = cand.text
        e.custom_code = code
        env.mem:update_userdict(e, 1, "")
      end
    end
  end
end

local function init(env)
  local ctx = env.engine.context
  local name = env.engine.schema.config:get_string("cloud_pinyin/provider") or "google"
  env.provider = providers[name] or providers.google
  env.codes = {}   -- 出过的云候选：文字 -> 全拼
  local ok, mem = pcall(Memory, env.engine, env.engine.schema)
  env.mem = ok and mem or nil
  env.commit_notifier = ctx.commit_notifier:connect(function(c)
    local ok, err = pcall(learn, env, c)
    if not ok then log.warning("[cloud_pinyin] learn: " .. tostring(err)) end
    env.codes = {}
  end)
  -- 结果一到就收下并刷新候选（只刷新未确认的部分，已选的词不动）
  env.notifier = ctx.property_update_notifier:connect(function(c, prop)
    if prop == RESPONSE then
      absorb(c)
      if c:is_composing() then c:refresh_non_confirmed_composition() end
    end
  end)
end

local function fini(env)
  if env.notifier then env.notifier:disconnect() end
  if env.commit_notifier then env.commit_notifier:disconnect() end
  if env.mem then pcall(function() env.mem:disconnect() end) end
  env.mem = nil
end

-- 告诉 cloud_pinyin_filter.lua 这次有没有出云候选（同一个 Lua 环境里的全局表）。
-- 没出就不用预读找它，滤镜直接放行。
CLOUD_PINYIN = CLOUD_PINYIN or {}

local function translator(input, seg, env)
  CLOUD_PINYIN.yielded = nil
  if #input < MIN_LEN or not input:match("^[a-z']+$") then return end
  local ctx = env.engine.context
  absorb(ctx)

  local req = env.provider.request(input)
  local key = key_of(req)
  local list = cache[key]
  if list and list.failed and os.time() - list.failed >= RETRY_SEC then
    list = nil
  end
  if not list then
    ctx:set_property(REQUEST, req)   -- 交给小狼毫在后台请求
    return
  end

  local c = list[1]                  -- 只出一个云候选
  if c then
    local len = math.min(c.len, #input)
    local cand = Candidate("cloud", seg.start, seg.start + len, c.text, COMMENT)
    cand.quality = QUALITY
    if c.preedit then cand.preedit = c.preedit end
    if c.code and len == c.len then env.codes[c.text] = c.code end
    CLOUD_PINYIN.yielded = input     -- 先记下，再 yield
    yield(cand)
  end
end

return { init = init, func = translator, fini = fini }
