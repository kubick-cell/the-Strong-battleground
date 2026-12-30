local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local HS = game:GetService("HttpService")
local VIM = nil
pcall(function() VIM = game:GetService("VirtualInputManager") end)

local LP = Players.LocalPlayer
local PG = LP:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

if env.__PC_MOUSE_STOP then
    pcall(env.__PC_MOUSE_STOP)
end

local CFG_FILE = "pc_mouse_cfg.json"
local CFG = {
    mouseMode = true,
    showCursor = true,
    autoHideCursor = false,
    showPill = true,
    cursorSize = 20,
    cursorTrans = 0,
    uiTrans = 0.2,
    sens = 1.3,
    menuX = 0.50, menuY = 0.38,
    fabX = 0.06, fabY = 0.14,
    pillX = 0.16, pillY = 0.14,
}

pcall(function()
    if isfile and isfile(CFG_FILE) then
        local t = HS:JSONDecode(readfile(CFG_FILE))
        if type(t) == "table" then
            for k, v in pairs(CFG) do
                if type(t[k]) == type(v) then CFG[k] = t[k] end
            end
        end
    end
end)

local function saveCfg()
    pcall(function()
        if writefile then writefile(CFG_FILE, HS:JSONEncode(CFG)) end
    end)
end

local alive = true
local conns = {}
local function bind(sig, fn)
    local c = sig:Connect(fn)
    conns[#conns + 1] = c
    return c
end

local function vpSize()
    local c = workspace.CurrentCamera
    return (c and c.ViewportSize) or Vector2.new(1000, 600)
end

local origMouseIcon = true
pcall(function() origMouseIcon = UIS.MouseIconEnabled end)

local gui = Instance.new("ScreenGui")
gui.Name = "PcMouseGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
pcall(function() gui.ScreenInsets = Enum.ScreenInsets.None end)
pcall(function() gui.ClipToDeviceSafeArea = false end)
gui.DisplayOrder = 1000
local old = PG:FindFirstChild("PcMouseGui")
if old then old:Destroy() end
gui.Parent = PG

local function mk(cls, props, parent)
    local o = Instance.new(cls)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end
local function round(p, r)
    mk("UICorner", { CornerRadius = UDim.new(0, r or 8) }, p)
end

local BG = Color3.fromRGB(28, 30, 38)
local BTN = Color3.fromRGB(48, 52, 66)
local TXT = Color3.fromRGB(240, 240, 245)
local BLUE = Color3.fromRGB(60, 110, 230)
local GREEN = Color3.fromRGB(40, 135, 80)
local RED = Color3.fromRGB(135, 50, 50)

-- Невидимый тачпад на весь экран (активен только в режиме мышки)
local pad = mk("TextButton", {
    Name = "TouchPad",
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    Text = "",
    AutoButtonColor = false,
    Active = true,
    ZIndex = 1,
    Visible = CFG.mouseMode,
}, gui)

-- Маленький ПК-курсор
local vp0 = vpSize()
local cx, cy = vp0.X * 0.5, vp0.Y * 0.5

local cursor = mk("ImageLabel", {
    Name = "PcCursor",
    AnchorPoint = Vector2.new(0.35, 0.25),
    Position = UDim2.fromOffset(cx, cy),
    Size = UDim2.fromOffset(CFG.cursorSize, CFG.cursorSize),
    BackgroundTransparency = 1,
    Image = "rbxasset://textures/Cursors/KeyboardMouse/ArrowCursor.png",
    ImageTransparency = CFG.cursorTrans,
    Active = false,
    ZIndex = 100,
    Visible = true,
}, gui)

-- Реальная экранная точка кончика нашей стрелки + автокалибровка сдвига
local calX, calY = 0, 0
local function getCursorScreenPos()
    local tl = GuiService:GetGuiInset()
    local ap = cursor.AbsolutePosition
    local as = cursor.AbsoluteSize
    local an = cursor.AnchorPoint
    local offX = (gui.AbsolutePosition.X < -1) and tl.X or 0
    local offY = (gui.AbsolutePosition.Y < -1) and tl.Y or 0
    return ap.X + as.X * an.X + offX, ap.Y + as.Y * an.Y + offY
end

local clicking = false
local function clickAtCursor(fingerPos)
    if clicking or not alive then return end
    clicking = true
    pad.Visible = false
    pcall(function() UIS.MouseIconEnabled = false end)

    pcall(function()
        if not VIM then return end
        local tx, ty = getCursorScreenPos()
        local vx, vy = tx + calX, ty + calY
        VIM:SendMouseMoveEvent(vx, vy, game)
        RunService.RenderStepped:Wait()

        -- Проверяем, куда реально встала мышь Roblox, и правим сдвиг, если он есть
        local tl = GuiService:GetGuiInset()
        local fScreen = fingerPos and Vector2.new(fingerPos.X + tl.X, fingerPos.Y + tl.Y) or Vector2.new(-9999, -9999)
        local ml = UIS:GetMouseLocation()
        if (ml.X > 0 or ml.Y > 0) and (ml - fScreen).Magnitude > 4 then
            local ex, ey = tx - ml.X, ty - ml.Y
            if (math.abs(ex) > 1.5 or math.abs(ey) > 1.5) and math.abs(ex) < 500 and math.abs(ey) < 500 then
                calX = calX + ex
                calY = calY + ey
                vx, vy = tx + calX, ty + calY
                VIM:SendMouseMoveEvent(vx, vy, game)
                RunService.RenderStepped:Wait()
            end
        end

        VIM:SendMouseButtonEvent(vx, vy, 0, true, game, 0)
        task.wait(0.04)
        VIM:SendMouseButtonEvent(vx, vy, 0, false, game, 0)
    end)

    RunService.RenderStepped:Wait()
    if alive then
        pad.Visible = CFG.mouseMode
        pcall(function() UIS.MouseIconEnabled = not CFG.mouseMode and origMouseIcon or false end)
    end
    clicking = false
end

do
    local padInp, startPos, lastPos, startTime, moved = nil, nil, nil, 0, false
    pad.InputBegan:Connect(function(i)
        if not CFG.mouseMode or padInp then return end
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            padInp = i
            startPos = i.Position
            lastPos = i.Position
            startTime = os.clock()
            moved = false
        end
    end)
    bind(UIS.InputChanged, function(i)
        if not padInp or i ~= padInp then return end
        local d = i.Position - lastPos
        lastPos = i.Position
        if (i.Position - startPos).Magnitude > 8 then moved = true end
        local vp = vpSize()
        cx = math.clamp(cx + d.X * CFG.sens, 0, vp.X)
        cy = math.clamp(cy + d.Y * CFG.sens, 0, vp.Y)
        cursor.Position = UDim2.fromOffset(cx, cy)
        if VIM then
            local tx, ty = getCursorScreenPos()
            pcall(function()
                UIS.MouseIconEnabled = false
                VIM:SendMouseMoveEvent(tx + calX, ty + calY, game)
            end)
        end
    end)
    bind(UIS.InputEnded, function(i)
        if padInp == i then
            local wasTap = (not moved) and (os.clock() - startTime < 0.35)
            local fp = i.Position
            padInp = nil
            if wasTap and CFG.mouseMode then
                task.spawn(clickAtCursor, fp)
            end
        end
    end)
end

local function makeDrag(hit, target, kx, ky, onTap)
    local inp, sp, si, moved
    hit.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            inp, sp, si, moved = i, target.Position, i.Position, false
        end
    end)
    bind(UIS.InputChanged, function(i)
        if not inp then return end
        local isT = inp.UserInputType == Enum.UserInputType.Touch and i == inp
        local isM = inp.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseMovement
        if isT or isM then
            local d = i.Position - si
            if d.Magnitude > 6 then moved = true end
            if moved then
                local vp = vpSize()
                local nx = math.clamp(sp.X.Scale + d.X / math.max(1, vp.X), 0.03, 0.97)
                local ny = math.clamp(sp.Y.Scale + d.Y / math.max(1, vp.Y), 0.04, 0.96)
                target.Position = UDim2.fromScale(nx, ny)
            end
        end
    end)
    bind(UIS.InputEnded, function(i)
        if inp == i then
            if moved then
                CFG[kx] = tonumber(string.format("%.4f", target.Position.X.Scale))
                CFG[ky] = tonumber(string.format("%.4f", target.Position.Y.Scale))
                saveCfg()
            elseif onTap then
                onTap()
            end
            inp = nil
        end
    end)
end
-- Плавающая кнопка меню (M) и быстрый тумблер режима (Мышь / Роблокс)
local fab = mk("TextButton", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(CFG.fabX, CFG.fabY),
    Size = UDim2.fromOffset(38, 38),
    BackgroundColor3 = BLUE,
    Text = "M",
    TextColor3 = TXT,
    Font = Enum.Font.GothamBold,
    TextSize = 16,
    AutoButtonColor = false,
    ZIndex = 20,
}, gui)
round(fab, 19)
local fabStroke = mk("UIStroke", { Color = TXT, Thickness = 1.5, Transparency = 0.4 }, fab)

local pill = mk("TextButton", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(CFG.pillX, CFG.pillY),
    Size = UDim2.fromOffset(92, 34),
    BackgroundColor3 = GREEN,
    Text = "Мышь: ВКЛ",
    TextColor3 = TXT,
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    AutoButtonColor = false,
    ZIndex = 20,
}, gui)
round(pill, 10)
local pillStroke = mk("UIStroke", { Color = TXT, Thickness = 1.5, Transparency = 0.4 }, pill)

-- Перетаскиваемое меню настроек
local root = mk("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(CFG.menuX, CFG.menuY),
    Size = UDim2.fromOffset(236, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = BG,
    BorderSizePixel = 0,
    Active = true,
    ZIndex = 30,
    Visible = true,
}, gui)
round(root, 8)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }, root)

local title = mk("TextLabel", {
    Size = UDim2.new(1, 0, 0, 26),
    BackgroundColor3 = BLUE,
    Active = true,
    Text = "  ПК-мышка (тяни)",
    TextColor3 = TXT,
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left,
    LayoutOrder = 0,
    ZIndex = 31,
}, root)
round(title, 8)
makeDrag(title, root, "menuX", "menuY", nil)

local function tbtn(txt, x)
    return mk("TextButton", {
        Size = UDim2.fromOffset(26, 26),
        Position = UDim2.new(1, x, 0, 0),
        BackgroundTransparency = 1,
        Text = txt,
        TextColor3 = TXT,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
        ZIndex = 32,
    }, title)
end
local closeBtn = tbtn("✕", -26)
local minBtn = tbtn("–", -52)

local body = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundTransparency = 1,
    LayoutOrder = 1,
    ZIndex = 31,
}, root)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }, body)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, body)

local order, upds = 0, {}
local function nextO() order = order + 1; return order end

local function addBtn(txtFn, fn, colFn)
    local b = mk("TextButton", {
        Size = UDim2.new(1, 0, 0, 25),
        BackgroundColor3 = BTN,
        TextColor3 = TXT,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        LayoutOrder = nextO(),
        ZIndex = 32,
    }, body)
    round(b, 6)
    local function upd()
        b.Text = txtFn()
        if colFn then b.BackgroundColor3 = colFn() end
    end
    upds[#upds + 1] = upd
    b.MouseButton1Click:Connect(function() fn(); for _, u in ipairs(upds) do u() end end)
    return b
end

local activeSlider = nil
local function addSlider(label, key, lo, hi, step, fmt)
    local row = mk("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = nextO(), ZIndex = 32 }, body)
    local lbl = mk("TextLabel", {
        Size = UDim2.new(1, 0, 0, 16),
        BackgroundTransparency = 1,
        TextColor3 = TXT,
        Font = Enum.Font.Gotham,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        ZIndex = 32,
    }, row)
    local track = mk("Frame", { Position = UDim2.new(0, 6, 0, 22), Size = UDim2.new(1, -12, 0, 8), BackgroundColor3 = BTN, BorderSizePixel = 0, ZIndex = 32 }, row)
    round(track, 4)
    local fill = mk("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = BLUE, BorderSizePixel = 0, ZIndex = 33 }, track)
    round(fill, 4)
    local hit = mk("Frame", { Position = UDim2.new(0, 0, 0, 14), Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, Active = true, ZIndex = 34 }, row)

    local function upd()
        local t = math.clamp((CFG[key] - lo) / (hi - lo), 0, 1)
        fill.Size = UDim2.new(t, 0, 1, 0)
        lbl.Text = label .. ": " .. fmt(CFG[key])
    end
    upds[#upds + 1] = upd

    local function setX(x)
        local w = track.AbsoluteSize.X
        if w <= 0 then return end
        local t = math.clamp((x - track.AbsolutePosition.X) / w, 0, 1)
        local v = math.floor((lo + (hi - lo) * t) / step + 0.5) * step
        CFG[key] = tonumber(string.format("%.3f", math.clamp(v, lo, hi)))
        for _, u in ipairs(upds) do u() end
    end
    hit.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            activeSlider = setX; setX(i.Position.X)
        end
    end)
end

bind(UIS.InputChanged, function(i)
    if activeSlider and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
        activeSlider(i.Position.X)
    end
end)
bind(UIS.InputEnded, function(i)
    if activeSlider and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1) then
        activeSlider = nil; saveCfg()
    end
end)

local function syncAll()
    if not clicking then pad.Visible = CFG.mouseMode end
    pcall(function() UIS.MouseIconEnabled = (not CFG.mouseMode) and origMouseIcon or false end)

    cursor.Size = UDim2.fromOffset(CFG.cursorSize, CFG.cursorSize)
    cursor.ImageTransparency = math.clamp(CFG.cursorTrans, 0, 1)
    cursor.Visible = CFG.showCursor and (not CFG.autoHideCursor or CFG.mouseMode)

    pill.Visible = CFG.showPill
    pill.Text = CFG.mouseMode and "Мышь: ВКЛ" or "Роблокс"
    pill.BackgroundColor3 = CFG.mouseMode and GREEN or RED

    local tr = math.clamp(CFG.uiTrans, 0, 1)
    local stTr = (tr >= 0.99) and 1 or math.clamp(tr + 0.25, 0, 1)
    fab.BackgroundTransparency = tr
    fab.TextTransparency = tr
    fabStroke.Transparency = stTr
    pill.BackgroundTransparency = tr
    pill.TextTransparency = tr
    pillStroke.Transparency = stTr
end
upds[#upds + 1] = syncAll

local function toggleMode()
    CFG.mouseMode = not CFG.mouseMode
    saveCfg()
    for _, u in ipairs(upds) do u() end
end

makeDrag(fab, fab, "fabX", "fabY", function() root.Visible = not root.Visible end)
makeDrag(pill, pill, "pillX", "pillY", toggleMode)
minBtn.MouseButton1Click:Connect(function() root.Visible = false end)
closeBtn.MouseButton1Click:Connect(function() env.__PC_MOUSE_STOP() end)

addBtn(
    function() return CFG.mouseMode and "Управление: МЫШКОЙ" or "Управление: РОБЛОКС" end,
    toggleMode,
    function() return CFG.mouseMode and GREEN or RED end)

addBtn(
    function() return "Курсор: " .. (CFG.showCursor and "ВИДЕН" or "СКРЫТ") end,
    function() CFG.showCursor = not CFG.showCursor; saveCfg() end,
    function() return CFG.showCursor and GREEN or RED end)

addBtn(
    function() return "Скрывать курсор в Роблоксе: " .. (CFG.autoHideCursor and "ДА" or "НЕТ") end,
    function() CFG.autoHideCursor = not CFG.autoHideCursor; saveCfg() end,
    function() return CFG.autoHideCursor and BLUE or BTN end)

addBtn(
    function() return "Тумблер на экране: " .. (CFG.showPill and "ВКЛ" or "ВЫКЛ") end,
    function() CFG.showPill = not CFG.showPill; saveCfg() end,
    function() return CFG.showPill and GREEN or RED end)

addSlider("Прозрачность кнопок", "uiTrans", 0, 1, 0.05, function(v) return math.floor(v * 100 + 0.5) .. "%" end)
addSlider("Прозрачность курсора", "cursorTrans", 0, 1, 0.05, function(v) return math.floor(v * 100 + 0.5) .. "%" end)
addSlider("Размер курсора", "cursorSize", 12, 48, 2, function(v) return math.floor(v + 0.5) .. " px" end)
addSlider("Скорость мышки", "sens", 0.5, 3.0, 0.1, function(v) return string.format("%.1fx", v) end)

for _, u in ipairs(upds) do u() end

env.__PC_MOUSE_STOP = function()
    alive = false
    pcall(function() UIS.MouseIconEnabled = origMouseIcon end)
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    table.clear(conns)
    pcall(function() if gui and gui.Parent then gui:Destroy() end end)
end
