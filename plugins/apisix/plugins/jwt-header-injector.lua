--
-- jwt-header-injector
--
-- Turns the claims of the JWT that `jwt-auth` has ALREADY VERIFIED into
-- trusted identity headers for upstream services (X-User-Id, ...).
--
-- Security contract:
--   * Identity headers sent by the client are always removed first, so an
--     upstream can trust them unconditionally.
--   * Claims are read only from `ctx.jwt_auth_payload`, i.e. the token whose
--     signature jwt-auth validated (requires `"store_in_ctx": true` on
--     jwt-auth). The token is never re-parsed here, so there is no way for the
--     verified token and the injected identity to come from different places.
--   * Without a verified payload (public routes) the plugin only strips.
--
local core = require("apisix.core")
local headers_util = require("messenger.headers")
local ipairs = ipairs

local plugin_name = "jwt-header-injector"

-- claim name -> upstream header
local CLAIM_HEADERS = {
    { claim = "userId",      header = "X-User-Id" },
    { claim = "deviceId",    header = "X-Device-ID" },
    { claim = "platform",    header = "X-Platform-Id" },
    { claim = "role",        header = "X-User-Role" },
    { claim = "displayName", header = "X-User-Display-Name" },
    { claim = "exp",         header = "X-Token-Expire-Time" },
}

local CLIENT_IP_HEADER = "X-Client-IP"
local MAX_HEADER_VALUE_LEN = 512

-- Headers owned by the gateway: never accepted from the client.
local GATEWAY_OWNED = { CLIENT_IP_HEADER }
for _, item in ipairs(CLAIM_HEADERS) do
    GATEWAY_OWNED[#GATEWAY_OWNED + 1] = item.header
end
local GATEWAY_OWNED_SET = headers_util.name_set(GATEWAY_OWNED)

local schema = {
    type = "object",
    properties = {
        preserve_client_headers = {
            description = "gateway-owned headers the client may still send on "
                          .. "this route (unauthenticated endpoints only, where "
                          .. "the value is self-declared by nature)",
            type = "array",
            items = { type = "string", minLength = 1 },
            uniqueItems = true,
        },
    },
}

local _M = {
    version = 0.2,
    priority = 2400, -- after jwt-auth (2510), before limit-* (~1000)
    name = plugin_name,
    schema = schema,
}


function _M.check_schema(conf)
    local ok, err = core.schema.check(schema, conf)
    if not ok then
        return false, err
    end

    for _, name in ipairs(conf.preserve_client_headers or {}) do
        local c = headers_util.canonical(name)
        if not GATEWAY_OWNED_SET[c] then
            return false, "preserve_client_headers: '" .. name
                          .. "' is not a gateway-owned header"
        end
        if c == "x-user-id" or c == "x-user-role" or c == "x-client-ip" then
            return false, "preserve_client_headers: '" .. name
                          .. "' can never be accepted from the client"
        end
    end

    return true
end


local keep_cache = core.lrucache.new({ ttl = 300, count = 256 })

local function keep_set(conf)
    if not conf.preserve_client_headers then
        return nil
    end
    return keep_cache(conf, nil, headers_util.name_set, conf.preserve_client_headers)
end


function _M.access(conf, ctx)
    local payload = ctx.jwt_auth_payload

    -- 1) drop anything the client tried to assert about its own identity.
    --    On authenticated requests nothing is preserved.
    headers_util.strip(ctx, GATEWAY_OWNED_SET, (not payload) and keep_set(conf) or nil)

    -- 2) real client IP (after real_ip_from / real_ip_header are applied)
    local client_ip = core.request.get_remote_client_ip(ctx)
    if client_ip then
        core.request.set_header(ctx, CLIENT_IP_HEADER, client_ip)
    end

    -- 3) identity from the verified token only
    if not payload then
        return
    end

    for _, item in ipairs(CLAIM_HEADERS) do
        local value = headers_util.sanitize(payload[item.claim], MAX_HEADER_VALUE_LEN)
        if value then
            core.request.set_header(ctx, item.header, value)
        end
    end
end


return _M
