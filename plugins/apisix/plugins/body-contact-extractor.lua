--
-- body-contact-extractor
--
-- Reads the `contact` field (phone / e-mail) of a small JSON body and exposes:
--   * request header `X-OTP-Contact`  -> forwarded to the upstream
--   * nginx-style var `$otp_contact_key` -> normalised value for rate limiting
--     (e.g. limit-count rules key "${otp_contact_key}")
--
-- A client-supplied `X-OTP-Contact` is always discarded, and the rate-limit
-- key is normalised so that "+98 912 ...", "0912..." and "0098912..." (or
-- e-mail case variants) cannot be used to obtain separate quotas.
--
local core = require("apisix.core")
local headers_util = require("messenger.headers")
local cjson = require("cjson.safe")
local tonumber = tonumber
local type = type

local plugin_name = "body-contact-extractor"
local CTX_KEY = "_otp_contact_key"

local schema = {
    type = "object",
    properties = {
        header_name = {
            type = "string",
            default = "X-OTP-Contact",
        },
        field = {
            type = "string",
            default = "contact",
        },
        max_body_size = {
            description = "bodies larger than this are rejected with 413",
            type = "integer",
            minimum = 1,
            default = 8192,
        },
        max_contact_length = {
            type = "integer",
            minimum = 1,
            default = 254,
        },
    },
}

local _M = {
    version = 0.2,
    priority = 2600, -- before jwt-header-injector (2400) and limit-* (~1000)
    name = plugin_name,
    schema = schema,
}

core.ctx.register_var("otp_contact_key", function(ctx)
    return ctx[CTX_KEY]
end)


function _M.check_schema(conf)
    return core.schema.check(schema, conf)
end


-- Canonical key for rate limiting; never sent upstream.
local function normalise(contact)
    local s = contact:lower():gsub("%s", "")

    -- phone number: only digits and usual separators, optional leading "+"
    if s:find("^%+?[%d%-%.%(%)]+$") then
        local digits = s:gsub("%D", "")
        digits = digits:gsub("^00", "")
        -- national format (IR mobile, 0912xxxxxxx) -> international
        if #digits == 11 and digits:sub(1, 1) == "0" then
            digits = "98" .. digits:sub(2)
        elseif #digits == 10 and digits:sub(1, 1) == "9" then
            digits = "98" .. digits
        end
        return digits
    end

    return s
end
_M.normalise = normalise


local function too_large(conf)
    return 413, { code = 413, message = "Request body too large." }
end


function _M.access(conf, ctx)
    local set = headers_util.name_set({ conf.header_name })
    headers_util.strip(ctx, set)

    local declared = tonumber(core.request.header(ctx, "Content-Length"))
    if declared and declared > conf.max_body_size then
        return too_large(conf)
    end

    local body, err = core.request.get_body(conf.max_body_size, ctx)
    if err then
        -- get_body fails when the (chunked) body exceeds max_body_size
        core.log.warn(plugin_name, ": failed to read body: ", err)
        return too_large(conf)
    end
    if not body or body == "" then
        return
    end

    -- Decode regardless of Content-Type: the limit must not be avoidable by
    -- sending JSON with another media type.
    local data = cjson.decode(body)
    if type(data) ~= "table" then
        return
    end

    local contact = data[conf.field]
    if type(contact) ~= "string" then
        return
    end

    contact = headers_util.sanitize(contact:gsub("^%s+", ""):gsub("%s+$", ""),
                                    conf.max_contact_length)
    if not contact then
        return
    end

    core.request.set_header(ctx, conf.header_name, contact)
    ctx[CTX_KEY] = normalise(contact)
end


return _M
