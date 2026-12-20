-- Reads JUnit XML, the test report that most tools can write.
local M = {}

local entities = { lt = "<", gt = ">", amp = "&", quot = '"', apos = "'" }

local function decode(text)
  return (
    text:gsub("&(#?)(%w+);", function(number, name)
      if number == "" then
        return entities[name]
      end
      local code = name:match("^[xX](%x+)$") and tonumber(name:sub(2), 16) or tonumber(name)
      return code and code > 0 and code < 0x110000 and vim.fn.nr2char(code, true) or ""
    end)
  )
end

---Call on_tag(name, attributes, closing, empty) for each tag. Not a complete XML
---reader: it skips comments, CDATA and text, which can contain anything.
local function scan(xml, on_tag)
  local at = 1
  while true do
    local open = xml:find("<", at, true)
    if not open then
      return
    end
    local skip
    for start, stop in pairs({ ["<!--"] = "-->", ["<![CDATA["] = "]]>", ["<?"] = "?>" }) do
      if xml:sub(open, open + #start - 1) == start then
        local _, last = xml:find(stop, open + #start, true)
        skip = last or #xml
      end
    end
    if skip then
      at = skip + 1
    else
      local closing, name, next_at = xml:match("^<(/?)([%w:_.-]+)()", open)
      if not name then
        at = open + 1
      else
        local attributes, pos = {}, next_at
        while true do
          -- A value can contain ">", so the end of a tag is found value by value.
          local key, quote, value_at = xml:match("^%s*([%w:_.-]+)%s*=%s*([\"'])()", pos)
          local stop = key and xml:find(quote, value_at, true)
          if not stop then
            break
          end
          attributes[key] = decode(xml:sub(value_at, stop - 1))
          pos = stop + 1
        end
        local empty, after = xml:match("^[^<>]-(/?)>()", pos)
        on_tag(name, attributes, closing == "/", empty == "/")
        at = after or pos
      end
    end
  end
end

---@return table results { [test name] = { state, message? } }
function M.parse(xml, add)
  local results, test = {}, nil
  local function finish()
    if test then
      add(results, test.name, test.result)
      -- A test with parameters passes only if it passes with all of them.
      local base = test.name:match("^(.-)%[.*%]$") or test.name:match("^(.-) with data set ")
      if base and base ~= "" then
        add(results, base, test.result)
      end
    end
    test = nil
  end
  scan(xml, function(name, attributes, closing, empty)
    if name == "testcase" then
      finish()
      if not closing and attributes.name then
        local ran = attributes.status ~= "notrun" and attributes.status ~= "skipped"
        test = { name = attributes.name, result = { state = ran and "pass" or "missing" } }
        if empty then
          finish()
        end
      end
    elseif test and not closing then
      if name == "failure" or name == "error" then
        local message = vim.trim(attributes.message or attributes.type or ""):gsub("\n.*", "")
        test.result = { state = "fail", message = message }
      elseif name == "skipped" and test.result.state == "pass" then
        test.result = { state = "missing" }
      end
    end
  end)
  finish()
  return results
end

return M
