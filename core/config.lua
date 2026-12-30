-- core/config.lua
-- Responsabilidade: persistência de config e gravações em JSON
-- Depende de: HttpService, writefile/isfile

local HttpService = game:GetService("HttpService")
local CONFIG_FILE = "kars-recorder-config.json"

_G.RecConfig = {}

function _G.RecConfig.Load()
    if not isfile or not isfile(CONFIG_FILE) then return { recordings = {} } end
    local ok, data = pcall(function()
        return HttpService:JSONDecode(readfile(CONFIG_FILE))
    end)
    if ok and type(data) == "table" then
        data.recordings = data.recordings or {}
        return data
    end
    return { recordings = {} }
end

function _G.RecConfig.Save(data)
    if not writefile then return false end
    local ok = pcall(function()
        writefile(CONFIG_FILE, HttpService:JSONEncode(data))
    end)
    return ok
end

function _G.RecConfig.Delete()
    if not delfile then return false end
    return pcall(function() delfile(CONFIG_FILE) end)
end
