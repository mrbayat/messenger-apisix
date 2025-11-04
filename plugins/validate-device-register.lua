local core = require("apisix.core")

local plugin_name = "validate-device-register"

local schema = {
    type = "object",
    properties = {},
}

local VersionRegex = [[^\d+(\.\d+){0,3}$]]
local ScreenResolutionRegex = [[^\d{3,5}x\d{3,5}$]]
local SemVerRegex = [[^\d+\.\d+\.\d+(-[A-Za-z0-9]+)?$]]
local Base64Regex = [[^[A-Za-z0-9+/]+={0,2}$]]
local ProofRegex = [[^proof_[0-9a-fA-F]+$]]

local valid_platforms = {
    IOS = true, Android = true, Web = true, Desktop = true
}

local valid_os = {
    IOS = true, Android = true, Windows = true,
    ["Mac/iOS"] = true, macOS = true, Linux = true, Web = true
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

    if not payload.deviceId or payload.deviceId == "" then
        errors.deviceId = "deviceId is required"
    end

    if not payload.authKeyPair or not re_match(payload.authKeyPair, Base64Regex) then
        errors.authKeyPair = "invalid authKeyPair (must be base64)"
    end

    if not payload.sessionKeyPair or not re_match(payload.sessionKeyPair, Base64Regex) then
        errors.sessionKeyPair = "invalid sessionKeyPair (must be base64)"
    end

    if not payload.proof or not re_match(payload.proof, ProofRegex) then
        errors.proof = "invalid proof (expected proof_<hexstring>)"
    end

    if payload.platform and not valid_platforms[payload.platform] then
        errors.platform = "invalid platform"
    end

    if payload.os and not valid_os[payload.os] then
        errors.os = "invalid os"
    end

    if payload.osVersion and not re_match(payload.osVersion, VersionRegex) then
        errors.osVersion = "invalid osVersion"
    end

    if payload.appVersion and not re_match(payload.appVersion, SemVerRegex) then
        errors.appVersion = "invalid appVersion (expected semver)"
    end

    if payload.screenResolution and not re_match(payload.screenResolution, ScreenResolutionRegex) then
        errors.screenResolution = "invalid screenResolution (expected WIDTHxHEIGHT)"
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

    core.log.info("Device register payload validated successfully.")
    return
end

return _M
