-- Minimal test runner: `luajit tests/run.lua` from the project root.
package.path = "./grimmory-ink.koplugin/?.lua;./tests/?.lua;" .. package.path

local failures, total = 0, 0

--- Declares a test. An error raised in `fn` makes it fail.
function test(name, fn)
    total = total + 1
    local ok, err = pcall(fn)
    if ok then
        print("  ok   " .. name)
    else
        failures = failures + 1
        print("  FAIL " .. name .. "\n         " .. tostring(err))
    end
end

local function show(v)
    if type(v) == "table" then
        local keys = {}
        for k in pairs(v) do
            keys[#keys + 1] = k
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        local parts = {}
        for _, k in ipairs(keys) do
            parts[#parts + 1] = tostring(k) .. "=" .. show(v[k])
        end
        return "{" .. table.concat(parts, ", ") .. "}"
    end
    if type(v) == "string" then
        return string.format("%q", v)
    end
    return tostring(v)
end

--- Checks equality (deep comparison for tables).
function eq(actual, expected, label)
    if show(actual) ~= show(expected) then
        error((label and (label .. ": ") or "") .. "expected " .. show(expected) .. ", got " .. show(actual), 2)
    end
end

function truthy(value, label)
    if not value then
        error((label or "value") .. " should be truthy", 2)
    end
end

for _, name in ipairs({ "test_util", "test_client", "test_library", "test_progress", "test_layout", "test_app", "test_i18n" }) do
    print(name)
    dofile("./tests/" .. name .. ".lua")
end

print(string.format("\n%d tests, %d failure(s)", total, failures))
os.exit(failures == 0 and 0 or 1)
