local core = require("apisix.core")
local jwt = require("resty.jwt")

local plugin_name = "jwt-header-injector"

local FORWARDED_CLIENT_HEADERS = {
    "X-Client-Platform",
    "X-App-Version",
    "X-App-Build",
    "Accept-Language",
}

local schema = {
    type = "object",
    properties = {
        cookie_name = {
            type = "string",
            default = "accessToken"
        }
    },
}

local _M = {
    version = 0.1,
    priority = 2400, -- بعد از jwt-auth (2510)
    name = plugin_name,
    schema = schema,
}

function _M.check_schema(conf)
    return core.schema.check(schema, conf)
end

-- استخراج توکن: اول از Authorization، بعد از کوکی
local function extract_token(ctx, cookie_name)
    -- ۱) هدر Authorization: Bearer <token>
    local auth = core.request.header(ctx, "Authorization")
    if auth then
        local token = auth:match("^Bearer%s+(.+)$")
        if token then
            return token
        end
    end

    -- ۲) کوکی accessToken=<token>
    local cookie = core.request.header(ctx, "Cookie")
    if cookie then
        local token = cookie:match(cookie_name .. "=([^;]+)")
        if token then
            return token
        end
    end

    return nil
end

function _M.access(conf, ctx)
    -- IP واقعی کاربر (بعد از اعمال real_ip_from / real_ip_header در config.yaml)
    local client_ip = core.request.get_remote_client_ip(ctx)
    if client_ip then
        core.request.set_header(ctx, "X-Client-IP", client_ip)
    end

    for _, header_name in ipairs(FORWARDED_CLIENT_HEADERS) do
        local value = core.request.header(ctx, header_name)
        if value and value ~= "" then
            core.request.set_header(ctx, header_name, tostring(value))
        end
    end

    local token = extract_token(ctx, conf.cookie_name)
    if not token then
        core.log.warn("jwt-header-injector: no token found in Authorization or cookie")
        return
    end

    local obj = jwt:load_jwt(token)
    if not obj or not obj.payload then
        core.log.warn("jwt-header-injector: failed to load jwt")
        return
    end

    local payload = obj.payload

    if payload.userId then
        core.request.set_header(ctx, "X-User-Id", tostring(payload.userId))
    end

    if payload.deviceId then
        core.request.set_header(ctx, "X-Device-ID", tostring(payload.deviceId))
    end

    if payload.platform then
        core.request.set_header(ctx, "X-Platform-Id", tostring(payload.platform))
    end

    if payload.role then
        core.request.set_header(ctx, "X-User-Role", tostring(payload.role))
    end

    if payload.displayName then
        core.request.set_header(ctx, "X-User-Display-Name", tostring(payload.displayName))
    end

    if payload.exp then
        core.request.set_header(ctx, "X-Token-Expire-Time", tostring(payload.exp))
    end    
end

return _M