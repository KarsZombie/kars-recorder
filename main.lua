-- main.lua
-- Responsabilidade: monta a aba Recorder, liga a UI com a lógica
-- Depende de: todos os módulos acima

local Theme = _G.RecTheme
local C = _G.RecComponents
local Tabs = _G.RecTabs
local Window = _G.RecWindow
local R = _G.Recorder

local Sidebar = Window.Sidebar
local Content = Window.Content

local TabRec = Tabs.Create(Sidebar, Content, "Recorder")
local order = 0
local function nextOrder() order = order + 1; return order end

C.Label(TabRec, "Nome da gravação", nextOrder())
local nameBox = C.TextBox(TabRec, "Rec_...", nextOrder(), 30)

local recBtn = C.Button(TabRec, "Gravar", nextOrder(), function()
    if R.IsRecording() then
        local id = R.StopRecording()
        if id then
            status("Gravado: " .. id, false)
            refreshList()
        else
            status("Nada gravado.", true)
        end
        recBtn.Text = "Gravar"
    else
        local name = nameBox.Text
        if not name or name == "" then name = "Rec_" .. os.date("%H%M%S") end
        if R.StartRecording(name) then
            status("Gravando... clique em Gravar para parar.", false)
            recBtn.Text = "Parar Gravação"
        else
            status("Não foi possível iniciar (já gravando ou reproduzindo).", true)
        end
    end
end)

local status = C.Status(TabRec, nextOrder())

C.Label(TabRec, "Gravações salvas", nextOrder())

local listFrame = Instance.new("Frame")
listFrame.Size = UDim2.new(1, 0, 0, 160)
listFrame.BackgroundColor3 = Theme.Surface
listFrame.BorderSizePixel = 0
listFrame.LayoutOrder = nextOrder()
listFrame.Parent = TabRec
_G.RecCorner(listFrame, 6)
_G.RecStroke(listFrame, Theme.Stroke, 1)

local listLayout = Instance.new("UIListLayout")
listLayout.Padding = UDim.new(0, 4)
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Parent = listFrame

local listPad = Instance.new("UIPadding")
listPad.PaddingTop = UDim.new(0, 6)
listPad.PaddingLeft = UDim.new(0, 6)
listPad.PaddingRight = UDim.new(0, 6)
listPad.PaddingBottom = UDim.new(0, 6)
listPad.Parent = listFrame

local listScroll = Instance.new("ScrollingFrame")
listScroll.Size = UDim2.new(1, 0, 1, 0)
listScroll.BackgroundTransparency = 1
listScroll.BorderSizePixel = 0
listScroll.ScrollBarThickness = 2
listScroll.ScrollBarImageColor3 = Theme.Accent
listScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
listScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
listScroll.Parent = listFrame

local scrollLayout = Instance.new("UIListLayout")
scrollLayout.Padding = UDim.new(0, 4)
scrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
scrollLayout.Parent = listScroll

local function refreshList()
    for _, v in ipairs(listScroll:GetChildren()) do
        if v:IsA("Frame") or v:IsA("TextLabel") then v:Destroy() end
    end

    local list = R.List()
    if #list == 0 then
        local empty = Instance.new("TextLabel")
        empty.Size = UDim2.new(1, 0, 0, 30)
        empty.BackgroundTransparency = 1
        empty.Text = "Nenhuma gravação salva."
        empty.Font = Theme.Font
        empty.TextSize = 10
        empty.TextColor3 = Theme.SubText
        empty.Parent = listScroll
        return
    end

    for i, item in ipairs(list) do
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, 0, 0, 30)
        row.BackgroundColor3 = Theme.SurfaceHover
        row.BorderSizePixel = 0
        row.LayoutOrder = i
        row.Parent = listScroll
        _G.RecCorner(row, 5)

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -70, 1, 0)
        lbl.Position = UDim2.new(0, 8, 0, 0)
        lbl.BackgroundTransparency = 1
        lbl.Text = item.id .. "  (" .. string.format("%.1fs", item.duration or 0) .. ")"
        lbl.Font = Theme.Font
        lbl.TextSize = 10
        lbl.TextColor3 = Theme.Text
        lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.Parent = row

        local playBtn = Instance.new("TextButton")
        playBtn.Size = UDim2.new(0, 30, 0, 22)
        playBtn.Position = UDim2.new(1, -66, 0.5, -11)
        playBtn.BackgroundColor3 = Theme.AccentDark
        playBtn.Text = "▶"
        playBtn.Font = Theme.FontBold
        playBtn.TextSize = 11
        playBtn.TextColor3 = Theme.Text
        playBtn.BorderSizePixel = 0
        playBtn.Parent = row
        _G.RecCorner(playBtn, 4)
        playBtn.MouseButton1Click:Connect(function()
            if R.IsPlaying() then
                R.StopPlayback()
                status("Playback parado.", false)
            else
                if R.Play(item.id) then
                    status("Reproduzindo: " .. item.id, false)
                else
                    status("Não foi possível reproduzir.", true)
                end
            end
        end)

        local delBtn = Instance.new("TextButton")
        delBtn.Size = UDim2.new(0, 30, 0, 22)
        delBtn.Position = UDim2.new(1, -32, 0.5, -11)
        delBtn.BackgroundColor3 = Theme.Danger
        delBtn.Text = "X"
        delBtn.Font = Theme.FontBold
        delBtn.TextSize = 11
        delBtn.TextColor3 = Theme.Text
        delBtn.BorderSizePixel = 0
        delBtn.Parent = row
        _G.RecCorner(delBtn, 4)
        delBtn.MouseButton1Click:Connect(function()
            if R.Delete(item.id) then
                status("Deletado: " .. item.id, false)
                refreshList()
            else
                status("Falha ao deletar.", true)
            end
        end)
    end
end

refreshList()
status("Pronto.", false)

print("[KarsRecorder] GUI carregada.")
