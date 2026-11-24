-- 把云拼音候选固定放在第 2 位（只保留一个）：
--   * 云候选和第 1 个候选相同：不显示云候选；
--   * 云候选和后面某个本地候选相同：把那个本地候选挪到第 2 位，云候选丢掉
--     （本地词选中后会被学习，拼音也一定对）。
-- 云候选权重很高（999），通常第一个就到，不用往后找；云候选只覆盖部分编码时
-- 会排在更长的本地词后面，这时最多往后看 LOOKAHEAD 个。找到后只在第一页里
-- 找重复的本地词（第一页之外的重复交给 uniquifier）。
-- 这个滤镜放在所有滤镜最前面：后面的滤镜（长词优先、去重等）看到的已经是
-- "本地第 1 + 云 + 其余" 的顺序，长词优先也仍以本地第 1 个为准。
--
-- 用法（rime_ice.custom.yaml）：
--   "engine/filters/@before 0": lua_filter@*cloud_pinyin_filter

-- 云候选没出（结果还没回来、请求失败、编码太短）时直接放行，不预读。
-- 这个信号由 cloud_pinyin.lua 写在全局表 CLOUD_PINYIN.yielded 里（出云候选
-- 那一段的编码）；翻译器在滤镜之前运行，所以这里读到的是这一次的结果。

local LOOKAHEAD = 30

local function is_cloud(cand)
  return cand:get_genuine().type == "cloud"
end

local function filter(input, env)
  local ctx = env.engine.context
  local seg = ctx.composition:back()
  local code = seg and ctx.input:sub(seg.start + 1, seg._end) or ""
  if not CLOUD_PINYIN or CLOUD_PINYIN.yielded ~= code then
    for cand in input:iter() do yield(cand) end   -- 这次没有云候选，直接放行
    return
  end

  local first, cloud, buf, done = nil, nil, {}, false

  local function dup(c)   -- 和已放在第 2 位的云候选重复
    return cloud ~= nil and c.text == cloud.text
  end

  local function flush()
    if cloud and first and cloud.text == first.text then cloud = nil end
    -- 后面有同样的本地词：把本地词挪到第 2 位，丢掉云候选。
    -- 本地词选中后会被学习，拼音也一定对。
    if cloud then
      for i, c in ipairs(buf) do
        if c.text == cloud.text then
          cloud = table.remove(buf, i)
          break
        end
      end
    end
    if first then yield(first) end
    if cloud then yield(cloud) end
    for _, c in ipairs(buf) do
      if not dup(c) then yield(c) end
    end
    done = true
  end

  for cand in input:iter() do
    if done then
      if not is_cloud(cand) and not dup(cand) then yield(cand) end
    else
      if is_cloud(cand) then
        cloud = cloud or cand
      elseif not first then
        first = cand
      else
        buf[#buf + 1] = cand
      end
      -- 找到云候选后只再看完第一页（找重复的本地词）；没找到最多看 LOOKAHEAD 个
      if first and ((cloud and #buf >= env.dup_window) or #buf >= LOOKAHEAD) then
        flush()
      end
    end
  end
  if not done then flush() end
end

local function init(env)
  -- 第一页除去第 1 位和云候选还剩几个
  local page = env.engine.schema.config:get_int("menu/page_size") or 9
  env.dup_window = math.max(page - 2, 0)
end

return { init = init, func = filter }
