local core = require("apisix.core")
local ngx = ngx

local plugin_name = "validate-otp-request"

local schema = {
    type = "object",
    properties = {},
    title = "validate-otp-request",
    description = "Validate OTP request contact number",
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

function _M.access(conf, ctx)
    local method = ngx.req.get_method()
    local path = ctx.var.uri
    
    if method ~= "POST" or path ~= "/api/auth/v1/otp/send" then
        return
    end
    
    ngx.req.read_body()
    local body = ngx.req.get_body_data()
    
    if not body or body == "" then
        return core.response.exit(400, {error = "Invalid contact number"})
    end
    
    local ok, json_body = pcall(core.json.decode, body)
    if not ok or type(json_body) ~= "table" then
        return core.response.exit(400, {error = "Invalid contact number"})
    end
    
    local contact = json_body.contact
    
    if not contact then
        return core.response.exit(400, {error = "Invalid contact number"})
    end
    
    if not isValidContact(contact) then
        return core.response.exit(400, {error = "Invalid contact number"})
    end
end

return _M

