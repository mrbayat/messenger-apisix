local core = require("apisix.core")
local redis = require("resty.redis")
local ngx = ngx

local plugin_name = "auth-session"

local schema = {
    type = "object",
    properties = {
        redis_host = { type = "string", description = "Redis host" },
        redis_port = { type = "integer", description = "Redis port", default = 6379 },
        redis_password = { type = "string", description = "Redis password", nullable = true },
        redis_db = { type = "integer", description = "Redis DB index", default = 0 },
        session_prefix = { type = "string", description = "Prefix for session key", default = "session:" },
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
    return core.schema.check(schema, conf)
end

local function connect_to_redis(conf)
    local red = redis:new()
    red:set_timeout(1000)

    local ok, err = red:connect(conf.redis_host, conf.redis_port)
    if not ok then
        return nil, "failed to connect to Redis: " .. (err or "unknown")
    end

    if conf.redis_password and conf.redis_password ~= "" then
        local ok2, err2 = red:auth(conf.redis_password)
        if not ok2 then
            return nil, "failed to authenticate Redis: " .. (err2 or "unknown")
        end
    end

    if conf.redis_db and conf.redis_db > 0 then
        local ok3, err3 = red:select(conf.redis_db)
        if not ok3 then
            return nil, "failed to select Redis DB: " .. (err3 or "unknown")
        end
    end

    return red
end

local function get_session_id()
    local cookie = ngx.var.http_cookie
    if not cookie then return nil end
    local session_id = cookie:match("sessionId=([^;]+)")
    return session_id
end

function _M.access(conf, ctx)
    local session_id = get_session_id()

    if not session_id or session_id == "" then
        return core.response.exit(401, { message = "Unauthorized" })
    end

    local red, err = connect_to_redis(conf)
    if not red then
        core.log.error(err)
        return core.response.exit(500, { message = "Internal server error" })
    end

    local key = conf.session_prefix .. session_id
    local data, err2 = red:get(key)

    if not data or data == ngx.null then
        return core.response.exit(401, { message = "Unauthorized" })
    end

    local ok, session_data = pcall(core.json.decode, data)
    if not ok or type(session_data) ~= "table" then
        return core.response.exit(401, { message = "Unauthorized" })
    end

    local userId = session_data.userId
    local roles = session_data.roles
    local platform = session_data.platform

    if not userId or type(userId) ~= "string" then
        return core.response.exit(401, { message = "Unauthorized" })
    end

    if not roles or type(roles) ~= "table" then
        roles = {}
    end

    ngx.req.set_header("X-User-Id", userId)
    ngx.req.set_header("X-Platform-Id", platform)
    ngx.req.set_header("X-User-Roles", table.concat(roles, ","))

    local ok_close, err_close = red:set_keepalive(10000, 100)
    if not ok_close then
        core.log.warn("failed to set Redis keepalive: ", err_close)
    end
end

return _M
