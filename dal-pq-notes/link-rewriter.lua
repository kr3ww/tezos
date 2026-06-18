-- link-rewriter.lua — pandoc Lua filter for mdsite.
--
-- Adjusts local links and image sources:
--   1. foo.md -> foo.html                  (internal cross-references)
--   2. links that ESCAPE the source root get one extra "../", because the
--      HTML output tree lives under _site/, one level deeper than the
--      sources. Since the output mirrors the source tree, cross-references
--      that stay inside the tree need no change; only links climbing above
--      the root (e.g. into the surrounding repo) need the shift.
--
-- Absolute URLs (scheme://), mailto:, and #anchors are left untouched.
--
-- The escape test is depth-aware so it works for nested sites: a link only
-- escapes when its leading "../" run climbs more levels than the current
-- file is deep. The file's depth comes from PANDOC_STATE.input_files (pandoc
-- is invoked once per source file).

local function src_depth()
  local files = PANDOC_STATE and PANDOC_STATE.input_files or {}
  local p = (files[1] or ""):gsub('^%./', '')
  local depth = 0
  for _ in p:gmatch('/') do depth = depth + 1 end
  return depth
end

local DEPTH = src_depth()

local function rewrite(target)
  if target:match('^%a[%w+.-]*://') or
     target:match('^mailto:') or
     target:match('^#') then
    return target
  end
  local path, frag = target:match('^([^#]*)(.*)$')
  path = path:gsub('%.md$', '.html')

  -- Count leading "../" segments.
  local ups, rest = 0, path
  while true do
    local stripped, n = rest:gsub('^%.%./', '', 1)
    if n == 0 then break end
    ups, rest = ups + 1, stripped
  end

  -- Escapes the source root when it climbs deeper than the file sits.
  if ups > DEPTH then
    path = '../' .. path
  end
  return path .. frag
end

function Link(el)  el.target = rewrite(el.target); return el end
function Image(el) el.src    = rewrite(el.src);    return el end
