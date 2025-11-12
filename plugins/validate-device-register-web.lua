local core = require("apisix.core")

local plugin_name = "validate-device-register-web"

local schema = {
    type = "object",
    properties = {},
}

-- Regex patterns
local SemVerRegex = [[^\d+\.\d+\.\d+(-[A-Za-z0-9]+)?$]]
local Base64Regex = [[^[A-Za-z0-9+/]+={0,2}$]]
local PairingTokenRegex = [[^qr_[0-9a-fA-F]+$]]
local SessionKeyRegex = [[^sess_[0-9a-fA-F]+$]]
local VersionRegex = [[^\d+(\.\d+){0,3}$]]

-- Valid sets
local valid_platforms = { Web = true }
local valid_os = {
    Linux = true, Windows = true, macOS = true,
    ["Mac/iOS"] = true, Web = true
}
local valid_browsers = {
    Chrome = true, Firefox = true, Safari = true,
    Edge = true, Brave = true, Opera = true
}

local _M = {
    version = 0.1,
    priority = 2500,
    name = plugin_name,
    schema = schema,
}

local function re_match(value, pattern)
    if not value then return false end
    local m, err = ngx.re.match(value, pattern, "jo")
    if err then
        core.log.error("regex match error: ", err)
        return false
    end
    return m ~= nil
end

local function validate_payload(payload)
    local errors = {}

    if not payload.pairingToken or not re_match(payload.pairingToken, PairingTokenRegex) then
        errors.pairingToken = "invalid pairingToken (expected qr_<hexstring>)"
    end

    if not payload.deviceId or payload.deviceId == "" then
        errors.deviceId = "Validation failed"
    end

    if not payload.authKeyPair or not re_match(payload.authKeyPair, Base64Regex) then
        errors.authKeyPair = "Validation failed"
    end

    if not payload.sessionKeyPair or not re_match(payload.sessionKeyPair, SessionKeyRegex) then
        errors.sessionKeyPair = "Validation failed"
    end

    if not payload.platform or not valid_platforms[payload.platform] then
        errors.platform = "Validation failed"
    end

    if not payload.os or not valid_os[payload.os] then
        errors.os = "Validation failed"
    end

    if not payload.appVersion or not re_match(payload.appVersion, SemVerRegex) then
        errors.appVersion = "Validation failed"
    end

    if not payload.browser or not valid_browsers[payload.browser] then
        errors.browser = "Validation failed"
    end

    if not payload.browserVersion or not re_match(payload.browserVersion, VersionRegex) then
        errors.browserVersion = "invalid browserVersion"
    end

    return next(errors) == nil, errors
end

function _M.access(conf, ctx)
    local req_body, err = core.request.get_body()
    if not req_body then
        return 400, { message = "Request body required", error = err }
    end

    if type(req_body) ~= "string" then
        return 400, { message = "Invalid request body type" }
    end

    local payload, err2 = core.json.decode(req_body)
    if not payload then
        return 400, { message = "Invalid JSON", error = err2 }
    end

    local ok, errs = validate_payload(payload)
    if not ok then
        return 400, { message = "Validation failed", errors = errs }
    end

    core.log.info("Web device register payload validated successfully.")
    return
end

return _M
