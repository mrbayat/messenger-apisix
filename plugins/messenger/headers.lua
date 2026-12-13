-- Shared helpers for Messenger custom plugins.
local core = require("apisix.core")
local ngx = ngx
local pairs = pairs
local ipairs = ipairs
local type = type
local tostring = tostring
local str_lower = string.lower
local str_gsub = string.gsub

local _M = {}


-- Canonical form used to compare header names: lower-case, "_" folded to "-".
-- nginx maps both "X-User-Id" and "X_User_Id" to $http_x_user_id (and many
-- upstream frameworks do the same), so both spellings must be treated alike.
local function canonical(name)
    return (str_gsub(str_lower(name), "_", "-"))
end
_M.canonical = canonical


-- Build a lookup set { [canonical_name] = true } from a list of header names.
function _M.name_set(names)
    local set = {}
    for _, name in ipairs(names or {}) do
        set[canonical(name)] = true
    end
    return set
end


-- Remove every client-supplied header whose canonical name is in `set`
-- (and not in `keep`), regardless of case or "-" / "_" spelling.
function _M.strip(ctx, set, keep)
    local headers = core.request.headers(ctx)
    if not headers then
        return
    end

    local doomed
    for name in pairs(headers) do
        local c = canonical(name)
        if set[c] and not (keep and keep[c]) then
            doomed = doomed or {}
            doomed[#doomed + 1] = name
        end
    end

    if doomed then
        for _, name in ipairs(doomed) do
            core.request.set_header(ctx, name, nil)
        end
    end
end


-- Make a value safe to place in a header: scalar only, no control characters
-- (prevents header injection through claim / body values), bounded length.
function _M.sanitize(value, max_len)
    local t = type(value)
    if t ~= "string" and t ~= "number" and t ~= "boolean" then
        return nil
    end
    local s = str_gsub(tostring(value), "%c", "")
    if max_len and #s > max_len then
        s = s:sub(1, max_len)
    end
    if s == "" then
        return nil
    end
    return s
end


return _M
