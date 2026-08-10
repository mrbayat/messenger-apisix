local core = require("apisix.core")
local cjson = require("cjson.safe")

local plugin_name = "body-contact-extractor"

local schema = {
    type = "object",
    properties = {
        header_name = {
            type = "string",
            default = "X-OTP-Contact"
        }
    },
}

local _M = {
    version = 0.1,
    priority = 2600,   -- runs BEFORE jwt-header-injector (2400) and limit-count (1002)
    name = plugin_name,
    schema = schema,
}

function _M.check_schema(conf)
    return core.schema.check(schema, conf)
end

function _M.access(conf, ctx)
    -- only parse POST/PUT with JSON content-type
    local content_type = core.request.header(ctx, "Content-Type") or ""
    if not content_type:find("application/json", 1, true) then
        return
    end

    local body, err = core.request.get_body()
    if not body then
        core.log.warn("body-contact-extractor: failed to read body: ", err)
        return
    end

    local data = cjson.decode(body)
    if not data then
        return
    end

    local contact = data.contact
    if contact and type(contact) == "string" and #contact > 0 then
        core.request.set_header(ctx, conf.header_name, contact)
    end
end

return _M