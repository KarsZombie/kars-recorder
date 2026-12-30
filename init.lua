-- init.lua
-- Entry point do Kars Recorder
-- Lista FILES na ordem de carregamento

local BASE = "https://raw.githubusercontent.com/KarsZombie/kars-recorder/master/"

local FILES = {
    "core/theme.lua",
    "core/helpers.lua",
    "core/config.lua",
    "core/recorder.lua",
    "ui/components.lua",
    "ui/tabs.lua",
    "ui/window.lua",
    "main.lua",
}

local function fetch(path)
    local url = BASE .. path .. "?t=" .. tostring(os.time())
    local src = game:HttpGet(url)
    if not src or #src < 10 then error("Arquivo vazio: " .. path) end
    local chunk = loadstring(src, path)
    if not chunk then error("loadstring falhou: " .. path) end
    return chunk()
end

print("[KarsRecorder] Iniciando carregamento...")
for i, path in ipairs(FILES) do
    local ok, err = pcall(fetch, path)
    if not ok then
        warn("[KarsRecorder] Falha em " .. path .. ": " .. tostring(err))
        return
    end
    print("[KarsRecorder] (" .. i .. "/" .. #FILES .. ") " .. path .. " OK")
end
print("[KarsRecorder] Todos os módulos carregados.")
