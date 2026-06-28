local core = require("apisix.core")
local redis = require("resty.redis")
local ngx = ngx

local plugin_name = "auth-session"

local schema = {
    type = "object",
    properties = {
        redis_host = { type = "string" },
        redis_port = { type = "integer", default = 6379 },
        redis_password = { type = "string", nullable = true },
        redis_db = { type = "integer", default = 0 },
        session_prefix = { type = "string", default = "auth:session:" },
    },
    required = { "redis_host" },
    additionalProperties = false
}

local _M = {
    version = 0.1,
    priority = 3000,
    name = plugin_name,
    schema = schema,
}

function _M.check_schema(conf)
    core.log.debug("[auth-session] checking schema")
    return core.schema.check(schema, conf)
end

local function connect_to_redis(conf)
    core.log.debug("[auth-session] connecting to redis: ",
        conf.redis_host, ":", conf.redis_port)

    local red = redis:new()
    red:set_timeout(1000)

    local ok, err = red:connect(conf.redis_host, conf.redis_port)
    if not ok then
        return nil, "connect failed: " .. (err or "unknown")
    end

    if conf.redis_password and conf.redis_password ~= "" then
        core.log.debug("[auth-session] authenticating redis")
        local ok2, err2 = red:auth(conf.redis_password)
        if not ok2 then
            return nil, "auth failed: " .. (err2 or "unknown")
        end
    end

    if conf.redis_db and conf.redis_db > 0 then
        core.log.debug("[auth-session] selecting redis db: ", conf.redis_db)
        local ok3, err3 = red:select(conf.redis_db)
        if not ok3 then
            return nil, "select db failed: " .. (err3 or "unknown")
        end
    end

    return red
end

local function get_session_id()
    local cookie = ngx.var.http_cookie
    core.log.debug("[auth-session] raw cookie: ", cookie)

    if not cookie then
        return nil
    end

    local session_id = cookie:match("sessionId=([^;]+)")
    core.log.debug("[auth-session] extracted sessionId: ", session_id)

    return session_id
end

function _M.access(conf, ctx)
    core.log.debug("[auth-session] access phase started")

    local session_id = get_session_id()
    if not session_id or session_id == "" then
        core.log.info("[auth-session] missing sessionId")
        return core.response.exit(401, { message = "Unauthorized" })
    end

    local red, err = connect_to_redis(conf)
    if not red then
        core.log.error("[auth-session] redis error: ", err)
        return core.response.exit(500, { message = "Internal server error" })
    end

    local key = conf.session_prefix .. session_id
    core.log.debug("[auth-session] redis get key: ", key)

    local data, err2 = red:get(key)
    if err2 then
        core.log.error("[auth-session] redis get failed: ", err2)
    end

    if not data or data == ngx.null then
        core.log.info("[auth-session] session not found in redis")
        red:set_keepalive(10000, 100)
        return core.response.exit(401, { message = "Unauthorized" })
    end

    core.log.debug("[auth-session] raw session data: ", data)

    local ok, session_data = pcall(core.json.decode, data)
    if not ok then
        core.log.warn("[auth-session] json decode failed")
        red:set_keepalive(10000, 100)
        return core.response.exit(401, { message = "Unauthorized" })
    end

    local userId = session_data.userId
    local deviceId = session_data.deviceId
    local role = session_data.roles or ""
    local platform = session_data.platform

    if not userId then
        core.log.warn("[auth-session] missing userId in session")
        red:set_keepalive(10000, 100)
        return core.response.exit(401, { message = "Unauthorized" })
    end

    if not deviceId then
        core.log.warn("[auth-session] missing deviceId in session")
        red:set_keepalive(10000, 100)
        return core.response.exit(401, { message = "Unauthorized" })
    end

    -- Read App Version Code from incoming request header
    local app_version_code = ngx.var.http_x_app_version_code

    core.log.info("[auth-session] authenticated user: ", userId)

    ngx.req.set_header("X-User-Id", userId)
    ngx.req.set_header("X-Device-Id", deviceId)
    ngx.req.set_header("X-Platform-Id", platform or "")
    ngx.req.set_header("X-App-Version-Code", app_version_code or "")
    ngx.req.set_header("X-User-Role", role)
    ngx.req.set_header("X-Session-Id", session_id)

    core.log.debug("[auth-session] headers injected")

    local ok_close, err_close = red:set_keepalive(10000, 100)
    if not ok_close then
        core.log.warn("[auth-session] redis keepalive failed: ", err_close)
    end
end

return _M