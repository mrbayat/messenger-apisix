local core = require("apisix.core")
local ngx = ngx

local plugin_name = "validate-otp-verify-request"

local schema = {
    type = "object",
    properties = {},
    title = "validate-otp-verify-request",
    description = "Validate OTP verify request (contact and otpCode)",
}

local _M = {
    version = 0.1,
    priority = 1000,
    name = plugin_name,
    schema = schema,
}

function _M.check_schema(conf)
    return core.schema.check(schema, conf)
end

local function isValidContact(contact)
    if not contact or type(contact) ~= "string" then
        return false
    end

    contact = contact:gsub("^%s+", ""):gsub("%s+$", "")
    if contact == "" then
        return false
    end

    if contact:match("^%+?%d+$") and #contact >= 9 and #contact <= 15 then
        return true
    end

    return false
end

local function isValidOtpCode(code)
    if not code or type(code) ~= "string" then
        return false
    end

    code = code:gsub("^%s+", ""):gsub("%s+$", "")
    if code:match("^%d%d%d%d%d%d$") then
        return true
    end

    return false
end

function _M.access(conf, ctx)
    local method = ngx.req.get_method()
    local path = ctx.var.uri

    if method ~= "POST" or path ~= "/api/auth/v1/otp/verify" then
        return
    end

    ngx.req.read_body()
    local body = ngx.req.get_body_data()

    if not body or body == "" then
        return core.response.exit(400, { error = "Invalid request body" })
    end

    local ok, json_body = pcall(core.json.decode, body)
    if not ok or type(json_body) ~= "table" then
        return core.response.exit(400, { error = "Invalid JSON format" })
    end

    local contact = json_body.contact
    local otpCode = json_body.otpCode

    if not contact or not isValidContact(contact) then
        return core.response.exit(400, { error = "Invalid data " })
    end

    if not otpCode or not isValidOtpCode(otpCode) then
        return core.response.exit(400, { error = "Invalid data " })
    end
end

return _M
