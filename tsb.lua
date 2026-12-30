local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HS = game:GetService("HttpService")

local LP = Players.LocalPlayer
local PG = LP:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

if env.__WASD_STOP then
    pcall(env.__WASD_STOP)
end

local CFG_FILE = "wasd_ctrl_cfg.json"
local CFG = {
    noAutoJump = true,
    hideTouch = true,
    showWASD = true,
    showJump = true,
    showSL = true,
    hideFab = true,
    trans = 0.25,
    menuX = 0.5, menuY = 0.30,
    fabX = 0.06, fabY = 0.14,
    wasdX = 0.15, wasdY = 0.72,
    jmpX = 0.88, jmpY = 0.78,
    slX = 0.88, slY = 0.56,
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

local held = { W = false, A = false, S = false, D = false, J = false }
local wasMoving = false
local slOn = false
local moveMode = false
local savedTouchEn = nil

local function getHum()
    local ch = LP.Character
    return ch and ch:FindFirstChildOfClass("Humanoid"), ch and ch:FindFirstChild("HumanoidRootPart")
end

local function applyAutoJump(ch)
    if not alive or not ch then return end
    local hum = ch:WaitForChild("Humanoid", 5)
    if not hum then return end
    if CFG.noAutoJump then hum.AutoJumpEnabled = false end
    bind(hum:GetPropertyChangedSignal("AutoJumpEnabled"), function()
        if alive and CFG.noAutoJump and hum.AutoJumpEnabled then
            hum.AutoJumpEnabled = false
        end
    end)
end

if LP.Character then task.spawn(applyAutoJump, LP.Character) end
bind(LP.CharacterAdded, function(ch)
    task.wait(0.1)
    applyAutoJump(ch)
end)

local function applyTouchGui()
    local tg = PG:FindFirstChild("TouchGui")
    if not tg or not tg:IsA("ScreenGui") then return end
    if CFG.hideTouch then
        if savedTouchEn == nil then savedTouchEn = tg.Enabled end
        tg.Enabled = false
    elseif savedTouchEn ~= nil then
        tg.Enabled = savedTouchEn
        savedTouchEn = nil
    end
end

applyTouchGui()
bind(PG.ChildAdded, function(ch)
    if ch.Name == "TouchGui" then
        task.defer(applyTouchGui)
    end
end)

local function setShiftLock(state)
    slOn = state
    local hum = getHum()
    if hum and not slOn then
        hum.AutoRotate = true
        hum.CameraOffset = Vector3.zero
    end
end

bind(RunService.RenderStepped, function()
    if not alive then return end
    local hum, hrp = getHum()
    if not hum then return end

    local mx = (held.D and 1 or 0) - (held.A and 1 or 0)
    local mz = (held.S and 1 or 0) - (held.W and 1 or 0)
    if mx ~= 0 or mz ~= 0 then
        local dir = Vector3.new(mx, 0, mz)
        if dir.Magnitude > 1 then dir = dir.Unit end
        hum:Move(dir, true)
        wasMoving = true
    elseif wasMoving then
        hum:Move(Vector3.zero, true)
        wasMoving = false
    end

    if held.J then
        hum.Jump = true
    end

    if slOn and hrp then
        local cam = workspace.CurrentCamera
        if cam then
            hum.AutoRotate = false
            hum.CameraOffset = Vector3.new(1.75, 0, 0)
            local lv = cam.CFrame.LookVector
            local flat = Vector3.new(lv.X, 0, lv.Z)
            if flat.Magnitude > 0.01 then
                hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + flat)
            end
        end
    end
end)
local gui = Instance.new("ScreenGui")
gui.Name = "WasdCtrlGui"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999
local old = PG:FindFirstChild("WasdCtrlGui")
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
local GREEN = Color3.fromRGB(40, 130, 75)
local RED = Color3.fromRGB(130, 50, 50)
local GOLD = Color3.fromRGB(210, 165, 45)

local function vpSize()
    local c = workspace.CurrentCamera
    return (c and c.ViewportSize) or Vector2.new(1000, 600)
end

local function makeDrag(hit, target, kx, ky, onTap, onlyMoveMode)
    local inp, sp, si, moved
    hit.InputBegan:Connect(function(i)
        if onlyMoveMode and not moveMode then return end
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
                local nx = math.clamp(sp.X.Scale + d.X / math.max(1, vp.X), 0.04, 0.96)
                local ny = math.clamp(sp.Y.Scale + d.Y / math.max(1, vp.Y), 0.05, 0.95)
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

-- Прицел по центру экрана для Shift-Lock
local cross = mk("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(6, 6),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BorderSizePixel = 0,
    Visible = false,
}, gui)
round(cross, 3)
mk("UIStroke", { Color = Color3.new(0, 0, 0), Thickness = 1.5 }, cross)

-- Кнопки управления (WASD, Прыжок, Shift-Lock)
local ctrlBtns, ctrlStrokes = {}, {}

local function makeCtrlBtn(parent, txt, pos, size)
    local b = mk("TextButton", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = pos,
        Size = size,
        BackgroundColor3 = BG,
        TextColor3 = TXT,
        Font = Enum.Font.GothamBold,
        TextSize = 18,
        Text = txt,
        AutoButtonColor = false,
    }, parent)
    round(b, 10)
    local st = mk("UIStroke", { Color = TXT, Thickness = 1.5, Transparency = 0.4 }, b)
    ctrlBtns[#ctrlBtns + 1] = b
    ctrlStrokes[#ctrlStrokes + 1] = st
    return b
end

local wasdBox = mk("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(CFG.wasdX, CFG.wasdY),
    Size = UDim2.fromOffset(162, 108),
    BackgroundTransparency = 1,
}, gui)

local bW = makeCtrlBtn(wasdBox, "W", UDim2.new(0.5, 0, 0, 25), UDim2.fromOffset(50, 50))
local bA = makeCtrlBtn(wasdBox, "A", UDim2.new(0.5, -54, 0, 79), UDim2.fromOffset(50, 50))
local bS = makeCtrlBtn(wasdBox, "S", UDim2.new(0.5, 0, 0, 79), UDim2.fromOffset(50, 50))
local bD = makeCtrlBtn(wasdBox, "D", UDim2.new(0.5, 54, 0, 79), UDim2.fromOffset(50, 50))

local jmpBtn = makeCtrlBtn(gui, "JMP", UDim2.fromScale(CFG.jmpX, CFG.jmpY), UDim2.fromOffset(62, 62))
local slBtn = makeCtrlBtn(gui, "SL", UDim2.fromScale(CFG.slX, CFG.slY), UDim2.fromOffset(54, 54))

local function bindHold(btn, key)
    local activeInp = nil
    btn.InputBegan:Connect(function(i)
        if moveMode then return end
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            activeInp = i
            held[key] = true
        end
    end)
    bind(UIS.InputEnded, function(i)
        if activeInp == i then
            activeInp = nil
            held[key] = false
        end
    end)
end

bindHold(bW, "W"); bindHold(bA, "A"); bindHold(bS, "S"); bindHold(bD, "D"); bindHold(jmpBtn, "J")

for _, b in ipairs({ bW, bA, bS, bD }) do
    makeDrag(b, wasdBox, "wasdX", "wasdY", nil, true)
end
makeDrag(jmpBtn, jmpBtn, "jmpX", "jmpY", nil, true)
makeDrag(slBtn, slBtn, "slX", "slY", nil, true)

local applyVisuals

slBtn.InputBegan:Connect(function(i)
    if moveMode then return end
    if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
        setShiftLock(not slOn)
        applyVisuals()
    end
end)

-- Перетаскиваемое меню настроек
local root = mk("Frame", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(CFG.menuX, CFG.menuY),
    Size = UDim2.fromOffset(230, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = BG,
    BorderSizePixel = 0,
    Visible = true,
}, gui)
round(root, 8)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }, root)

local title = mk("TextLabel", {
    Size = UDim2.new(1, 0, 0, 28),
    BackgroundColor3 = BLUE,
    Active = true,
    Text = "  Управление (тяни)",
    TextColor3 = TXT,
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    TextXAlignment = Enum.TextXAlignment.Left,
    LayoutOrder = 0,
}, root)
round(title, 8)
makeDrag(title, root, "menuX", "menuY", nil, false)

local function tbtn(txt, x)
    return mk("TextButton", {
        Size = UDim2.fromOffset(26, 28),
        Position = UDim2.new(1, x, 0, 0),
        BackgroundTransparency = 1,
        Text = txt,
        TextColor3 = TXT,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
    }, title)
end
local closeBtn = tbtn("✕", -26)
local minBtn = tbtn("–", -52)

local body = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundTransparency = 1,
    LayoutOrder = 1,
}, root)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) }, body)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, body)

-- Кнопка сворачивания (невидима при свёрнутом меню, если включено)
local fab = mk("TextButton", {
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(CFG.fabX, CFG.fabY),
    Size = UDim2.fromOffset(42, 42),
    BackgroundColor3 = BLUE,
    Text = "M",
    TextColor3 = TXT,
    Font = Enum.Font.GothamBold,
    TextSize = 18,
    AutoButtonColor = false,
    ZIndex = 20,
}, gui)
round(fab, 21)
local fabStroke = mk("UIStroke", { Color = TXT, Thickness = 1.5, Transparency = 0.4 }, fab)

local function syncFab()
    if (not root.Visible) and CFG.hideFab then
        fab.BackgroundTransparency = 1
        fab.TextTransparency = 1
        fabStroke.Transparency = 1
    else
        fab.BackgroundTransparency = 0.2
        fab.TextTransparency = 0
        fabStroke.Transparency = 0.4
    end
end

makeDrag(fab, fab, "fabX", "fabY", function()
    root.Visible = not root.Visible
    syncFab()
end, false)

minBtn.MouseButton1Click:Connect(function() root.Visible = false; syncFab() end)
closeBtn.MouseButton1Click:Connect(function() env.__WASD_STOP() end)

local order = 0
local function nextO() order = order + 1; return order end

local function addBtn(parent, txtFn, fn, colFn, sz)
    local b = mk("TextButton", {
        Size = sz or UDim2.new(1, 0, 0, 26),
        BackgroundColor3 = BTN,
        TextColor3 = TXT,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        LayoutOrder = nextO(),
    }, parent)
    round(b, 6)
    local function upd()
        b.Text = txtFn()
        if colFn then b.BackgroundColor3 = colFn() end
    end
    upd()
    b.MouseButton1Click:Connect(function() fn(); upd() end)
    return b, upd
end

addBtn(body,
    function() return "Автопрыжок: " .. (CFG.noAutoJump and "ВЫКЛ" or "ВКЛ") end,
    function()
        CFG.noAutoJump = not CFG.noAutoJump
        saveCfg()
        local hum = getHum()
        if hum then hum.AutoJumpEnabled = not CFG.noAutoJump end
    end,
    function() return CFG.noAutoJump and GREEN or RED end)

addBtn(body,
    function() return "Родной джойстик: " .. (CFG.hideTouch and "СКРЫТ" or "ВИДЕН") end,
    function() CFG.hideTouch = not CFG.hideTouch; saveCfg(); applyTouchGui() end,
    function() return CFG.hideTouch and GREEN or BTN end)

local row = mk("Frame", { Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, LayoutOrder = nextO() }, body)
mk("UIGridLayout", { CellSize = UDim2.new(1 / 3, -3, 1, 0), CellPadding = UDim2.fromOffset(4, 0) }, row)
addBtn(row, function() return "WASD" end, function() CFG.showWASD = not CFG.showWASD; saveCfg(); applyVisuals() end, function() return CFG.showWASD and GREEN or RED end)
addBtn(row, function() return "Прыжок" end, function() CFG.showJump = not CFG.showJump; saveCfg(); applyVisuals() end, function() return CFG.showJump and GREEN or RED end)
addBtn(row, function() return "ShiftLock" end, function() CFG.showSL = not CFG.showSL; if not CFG.showSL then setShiftLock(false) end; saveCfg(); applyVisuals() end, function() return CFG.showSL and GREEN or RED end)

-- Ползунок прозрачности (0%–100%)
local slRow = mk("Frame", { Size = UDim2.new(1, 0, 0, 38), BackgroundTransparency = 1, LayoutOrder = nextO() }, body)
local slLbl = mk("TextLabel", {
    Size = UDim2.new(1, 0, 0, 18),
    BackgroundTransparency = 1,
    TextColor3 = TXT,
    Font = Enum.Font.Gotham,
    TextSize = 12,
    TextXAlignment = Enum.TextXAlignment.Left,
}, slRow)
local track = mk("Frame", { Position = UDim2.new(0, 6, 0, 24), Size = UDim2.new(1, -12, 0, 8), BackgroundColor3 = BTN, BorderSizePixel = 0 }, slRow)
round(track, 4)
local fill = mk("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = BLUE, BorderSizePixel = 0 }, track)
round(fill, 4)
local hit = mk("Frame", { Position = UDim2.new(0, 0, 0, 16), Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Active = true }, slRow)

local dragSl = false
local function setTransFromX(x)
    local w = track.AbsoluteSize.X
    if w <= 0 then return end
    CFG.trans = math.floor(math.clamp((x - track.AbsolutePosition.X) / w, 0, 1) * 20 + 0.5) / 20
    applyVisuals()
end
hit.InputBegan:Connect(function(i)
    if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
        dragSl = true; setTransFromX(i.Position.X)
    end
end)
bind(UIS.InputChanged, function(i)
    if dragSl and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
        setTransFromX(i.Position.X)
    end
end)
bind(UIS.InputEnded, function(i)
    if dragSl and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1) then
        dragSl = false; saveCfg()
    end
end)

addBtn(body,
    function() return "Двигать кнопки: " .. (moveMode and "ВКЛ" or "ВЫКЛ") end,
    function() moveMode = not moveMode; applyVisuals() end,
    function() return moveMode and GOLD or BTN end)

addBtn(body,
    function() return "Скрывать кнопку M: " .. (CFG.hideFab and "ВКЛ" or "ВЫКЛ") end,
    function() CFG.hideFab = not CFG.hideFab; saveCfg(); syncFab() end,
    function() return CFG.hideFab and GREEN or BTN end)

applyVisuals = function()
    wasdBox.Visible = CFG.showWASD
    jmpBtn.Visible = CFG.showJump
    slBtn.Visible = CFG.showSL
    cross.Visible = slOn and CFG.showSL

    local tr = moveMode and math.min(CFG.trans, 0.35) or math.clamp(CFG.trans, 0, 1)
    for i, b in ipairs(ctrlBtns) do
        b.BackgroundTransparency = tr
        b.TextTransparency = tr
        b.BackgroundColor3 = (b == slBtn and slOn) and GREEN or BG
        local st = ctrlStrokes[i]
        st.Color = moveMode and GOLD or TXT
        st.Transparency = (tr >= 0.99) and 1 or math.clamp(tr + 0.25, 0, 1)
    end
    fill.Size = UDim2.new(CFG.trans, 0, 1, 0)
    slLbl.Text = "Прозрачность кнопок: " .. math.floor(CFG.trans * 100 + 0.5) .. "%"
end

applyVisuals()
syncFab()

env.__WASD_STOP = function()
    alive = false
    setShiftLock(false)
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    table.clear(conns)
    local hum = getHum()
    if hum then hum.AutoJumpEnabled = true end
    if savedTouchEn ~= nil then
        local tg = PG:FindFirstChild("TouchGui")
        if tg and tg:IsA("ScreenGui") then tg.Enabled = savedTouchEn end
    end
    pcall(function() if gui and gui.Parent then gui:Destroy() end end)
end
