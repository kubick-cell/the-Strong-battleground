-- The Strongest Battlegrounds | Delta (Android): авто-блок, ESP, M1 после блока / после дэша
local Players, RS, UIS, GS = game:GetService("Players"), game:GetService("RunService"), game:GetService("UserInputService"), game:GetService("GuiService")
local HS = game:GetService("HttpService")
local VIM
pcall(function() VIM = game:GetService("VirtualInputManager") end)
local LP = Players.LocalPlayer
local PG = LP:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G
if env.__TSB_STOP then pcall(env.__TSB_STOP) end
local alive, conns = true, {}
local function conn(c) conns[#conns + 1] = c; return c end

local gui = Instance.new("ScreenGui")
gui.Name = "TSBMenu"; gui.ResetOnSpawn = false; gui.DisplayOrder = 999; gui.Parent = PG
local fold = Instance.new("Folder"); fold.Parent = gui
env.__TSB_STOP = function()
    alive = false
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    pcall(function() gui:Destroy() end)
end

local CFG = { block = true, esp = true, m1blk = false, m1dash = false, onlyTarget = false, log = false, target = "", method = "key",
    range = 18, react = 0.05, hold = 0.6, hitWin = 0.35, hitRange = 9, m1delay = 0.12, dashSpd = 50, dashHold = 1.0, minPrio = 2 }
local FILE = "tsb_cfg.json"
pcall(function()
    if isfile and isfile(FILE) then
        for k, v in pairs(HS:JSONDecode(readfile(FILE))) do if type(v) == type(CFG[k]) then CFG[k] = v end end
    end
end)
local function save() pcall(function() writefile(FILE, HS:JSONEncode(CFG)) end) end

local stat
local function say(t) if stat then stat.Text = t end end

---------------------------------------------------------------- вспомогательное
local function root(p) local c = p.Character; return c and c:FindFirstChild("HumanoidRootPart") end
local function hum(p) local c = p.Character; return c and c:FindFirstChildOfClass("Humanoid") end
local function relation(p) -- расстояние до врага и смотрит ли он на меня (1 = прямо на меня)
    local a, b = root(p), root(LP)
    if not (a and b) then return 1e9, -1 end
    local d = b.Position - a.Position
    local m = d.Magnitude
    return m, m > 0 and a.CFrame.LookVector:Dot(d.Unit) or 1
end

---------------------------------------------------------------- нажатия: key / touch / click
local bcache = {}
local function findBtn(kind, words) -- кнопка экранного интерфейса по имени/тексту
    local c = bcache[kind]
    if c and c.b.Parent and os.clock() - c.t < 4 then return c.b end
    for _, d in ipairs(PG:GetDescendants()) do
        if d:IsA("GuiButton") and not d:IsDescendantOf(gui) then
            local n = (d.Name .. (d:IsA("TextButton") and d.Text or "")):lower()
            for _, w in ipairs(words) do
                if n:find(w, 1, true) then bcache[kind] = { b = d, t = os.clock() }; return d end
            end
        end
    end
end
local function center(b)
    local p = b.AbsolutePosition + b.AbsoluteSize / 2
    local sg = b:FindFirstAncestorOfClass("ScreenGui")
    local i = (sg and not sg.IgnoreGuiInset) and GS:GetGuiInset() or Vector2.zero
    return p.X + i.X, p.Y + i.Y
end
local function act(kind, down) -- kind: "block" | "m1"
    if not VIM then return end
    if CFG.method == "key" then
        if kind == "block" then
            pcall(function() VIM:SendKeyEvent(down, Enum.KeyCode.F, false, game) end)
        else
            local v = workspace.CurrentCamera.ViewportSize
            pcall(function() VIM:SendMouseButtonEvent(v.X / 2, v.Y / 2, 0, down, game, 0) end)
        end
        return
    end
    local b = findBtn(kind, kind == "block" and { "block", "блок" } or { "m1", "punch", "attack", "удар" })
    if not b then say("нет кнопки: " .. kind); return end
    local x, y = center(b)
    if CFG.method == "touch" then pcall(function() VIM:SendTouchEvent(77, down and 0 or 2, x, y) end)
    else pcall(function() VIM:SendMouseButtonEvent(x, y, 0, down, game, 0) end) end
end

local blocking, blockUntil, lastM1 = false, 0, 0
local function startBlock(dur)
    blockUntil = math.max(blockUntil, os.clock() + dur)
    if blocking then return end
    blocking = true
    act("block", true)
    task.spawn(function()
        while os.clock() < blockUntil and alive do task.wait(0.03) end
        act("block", false)
        blocking = false
    end)
end
local function m1once() -- ровно один удар: блок отпускаем, через m1delay бьём
    if os.clock() - lastM1 < 0.4 then return end
    lastM1 = os.clock()
    blockUntil = 0
    task.delay(CFG.m1delay, function()
        act("m1", true); task.wait(0.05); act("m1", false)
        say("M1 после блока")
    end)
end

---------------------------------------------------------------- реакция на атаки
local seen, dashAt, lastPos = {}, {}, {}
local function onAnim(p, track)
    local ok, id = pcall(function() return track.Animation.AnimationId end)
    id = ok and id or "?"
    local prio = track.Priority.Value
    if CFG.log then
        local s = seen[id] or { n = 0, p = prio, who = p.Name }
        s.n = s.n + 1; seen[id] = s
    end
    if not CFG.block or track.Looped or prio < CFG.minPrio then return end
    local isTarget = CFG.target ~= "" and p.Name == CFG.target
    if CFG.onlyTarget and CFG.target ~= "" and not isTarget then return end
    local d, f = relation(p)
    if d > CFG.range or f < 0.2 then return end
    task.delay(CFG.react * (0.7 + math.random() * 0.6), function() startBlock(CFG.hold) end)
    say("блок: " .. p.Name)
    local afterDash = CFG.m1dash and isTarget and dashAt[p] and os.clock() - dashAt[p] < CFG.dashHold + 1
    if CFG.m1blk or afterDash then
        local h = hum(LP)
        local hp0 = h and h.Health or 0
        task.delay(CFG.hitWin, function()
            local d2 = relation(p)
            local h2 = hum(LP)
            -- ударил именно в блок: враг рядом, наше здоровье не упало, блок держим
            if blocking and d2 <= CFG.hitRange and h2 and h2.Health >= hp0 - 0.5 then
                dashAt[p] = nil
                m1once()
            end
        end)
    end
end

conn(RS.Heartbeat:Connect(function(dt) -- дэш цели: резкий рывок в мою сторону
    if not (CFG.m1dash and CFG.target ~= "") then return end
    local p = Players:FindFirstChild(CFG.target)
    local r = p and root(p)
    if not r then return end
    local prev = lastPos[p]
    lastPos[p] = r.Position
    if not prev or dt <= 0 then return end
    local d, f = relation(p)
    if (r.Position - prev).Magnitude / dt > CFG.dashSpd and d <= CFG.range * 1.6 and f > 0.3 and os.clock() - (dashAt[p] or 0) > 1.2 then
        dashAt[p] = os.clock()
        startBlock(CFG.dashHold)
        say("дэш: " .. p.Name)
    end
end))

---------------------------------------------------------------- ESP
local esp = {}
local function clearEsp(p)
    local e = esp[p]
    if e then for _, o in ipairs(e) do pcall(function() o:Destroy() end) end end
    esp[p] = nil
end
local function makeEsp(p)
    clearEsp(p)
    if not CFG.esp or p == LP or not p.Character then return end
    local col = (p.Name == CFG.target) and Color3.fromRGB(255, 60, 60) or Color3.fromRGB(80, 160, 255)
    local hl = Instance.new("Highlight")
    hl.Adornee = p.Character; hl.FillColor = col; hl.FillTransparency = 0.6; hl.OutlineColor = col
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop; hl.Parent = fold
    local bb = Instance.new("BillboardGui")
    bb.Adornee = p.Character:FindFirstChild("Head"); bb.Size = UDim2.fromOffset(140, 18)
    bb.StudsOffset = Vector3.new(0, 2.5, 0); bb.AlwaysOnTop = true; bb.Parent = fold
    local t = Instance.new("TextLabel")
    t.Size = UDim2.fromScale(1, 1); t.BackgroundTransparency = 1; t.TextColor3 = col; t.TextStrokeTransparency = 0.4
    t.Font = Enum.Font.GothamBold; t.TextSize = 12; t.Text = p.Name; t.Parent = bb
    esp[p] = { hl, bb, t }
end
local function rebuildEsp()
    for p in pairs(esp) do clearEsp(p) end
    for _, p in ipairs(Players:GetPlayers()) do makeEsp(p) end
end
task.spawn(function()
    while alive do
        task.wait(0.5)
        for p, e in pairs(esp) do
            pcall(function()
                local a, b = root(p), root(LP)
                e[3].Text = string.format("%s [%d]", p.Name, (a and b) and (a.Position - b.Position).Magnitude or 0)
            end)
        end
    end
end)

local refreshList = function() end
local function hook(p)
    if p == LP then return end
    local function setup(c)
        makeEsp(p)
        task.spawn(function()
            local h = c:WaitForChild("Humanoid", 5)
            local a = h and (h:FindFirstChildOfClass("Animator") or h:WaitForChild("Animator", 5))
            if a then conn(a.AnimationPlayed:Connect(function(t) onAnim(p, t) end)) end
        end)
    end
    if p.Character then setup(p.Character) end
    conn(p.CharacterAdded:Connect(setup))
    conn(p.CharacterRemoving:Connect(function() clearEsp(p) end))
end
for _, p in ipairs(Players:GetPlayers()) do hook(p) end
conn(Players.PlayerAdded:Connect(function(p) hook(p); refreshList() end))
conn(Players.PlayerRemoving:Connect(function(p) clearEsp(p); refreshList() end))

---------------------------------------------------------------- меню
local function mk(c, p, par)
    local o = Instance.new(c)
    for k, v in pairs(p) do o[k] = v end
    o.Parent = par
    return o
end
local BG, BTN, TXT = Color3.fromRGB(28, 30, 38), Color3.fromRGB(48, 52, 66), Color3.fromRGB(235, 235, 240)
local BLUE, GREEN, RED = Color3.fromRGB(60, 110, 230), Color3.fromRGB(40, 120, 70), Color3.fromRGB(120, 50, 50)
local ord = 0
local function nx() ord = ord + 1; return ord end
local function rc(o, r) mk("UICorner", { CornerRadius = UDim.new(0, r or 6) }, o) end
local function drag(handle, target, onTap)
    local d, moved, sp, si
    handle.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            d = true; moved = false; sp = target.Position; si = i.Position
            i.Changed:Connect(function()
                if i.UserInputState == Enum.UserInputState.End then
                    if d and not moved and onTap then onTap() end
                    d = false
                end
            end)
        end
    end)
    conn(UIS.InputChanged:Connect(function(i)
        if d and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
            local v = i.Position - si
            if v.Magnitude > 8 then moved = true end
            if moved then target.Position = UDim2.new(sp.X.Scale, sp.X.Offset + v.X, sp.Y.Scale, sp.Y.Offset + v.Y) end
        end
    end))
end

local root_ = mk("Frame", { Size = UDim2.fromOffset(250, 26), Position = UDim2.fromOffset(56, 40), AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = BG, BorderSizePixel = 0, Visible = false }, gui)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3) }, root_)
rc(root_, 8)
local title = mk("TextLabel", { Size = UDim2.new(1, 0, 0, 26), BackgroundColor3 = BLUE, Active = true, Text = "  The Strongest BG",
    TextColor3 = TXT, Font = Enum.Font.GothamBold, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left }, root_)
rc(title, 8)
local function tb(txt, x, fs, fn)
    local b = mk("TextButton", { Size = UDim2.fromOffset(26, 26), Position = UDim2.new(1, x, 0, 0), BackgroundTransparency = 1,
        Text = txt, TextColor3 = TXT, TextSize = fs, Font = Enum.Font.GothamBold }, title)
    b.MouseButton1Click:Connect(fn)
end
tb("✕", -26, 14, function() env.__TSB_STOP() end)
tb("–", -52, 18, function() root_.Visible = false end)
drag(title, root_)

local body = mk("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = 1 }, root_)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3) }, body)
mk("UIPadding", { PaddingLeft = UDim.new(0, 5), PaddingRight = UDim.new(0, 5), PaddingBottom = UDim.new(0, 5) }, body)
local tabs = mk("Frame", { Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1, LayoutOrder = nx() }, body)
local pages, tbtns = {}, {}
local function show(n)
    for k, p in pairs(pages) do p.Visible = (k == n) end
    for k, b in pairs(tbtns) do b.BackgroundColor3 = (k == n) and BLUE or BTN end
end
local function page(key, label, idx, scroll)
    local b = mk("TextButton", { Size = UDim2.new(0.5, -2, 1, 0), Position = UDim2.new((idx - 1) / 2, 0, 0, 0), BackgroundColor3 = BTN,
        Text = label, TextColor3 = TXT, Font = Enum.Font.GothamBold, TextSize = 12 }, tabs)
    rc(b)
    b.MouseButton1Click:Connect(function() show(key) end)
    tbtns[key] = b
    local p
    if scroll then
        p = mk("ScrollingFrame", { Size = UDim2.new(1, 0, 0, 230), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4,
            AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), LayoutOrder = nx(), Visible = false }, body)
    else
        p = mk("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = nx(), Visible = false }, body)
    end
    mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 3) }, p)
    pages[key] = p
    return p
end
local pMain, pSet = page("main", "Главная", 1), page("set", "Настройки", 2, true)

local function button(par, textFn, fn, colFn)
    local b = mk("TextButton", { Size = UDim2.new(1, 0, 0, 24), BackgroundColor3 = BTN, TextColor3 = TXT, Font = Enum.Font.Gotham,
        TextSize = 12, TextScaled = true, LayoutOrder = nx() }, par)
    mk("UITextSizeConstraint", { MaxTextSize = 12 }, b)
    mk("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }, b)
    rc(b)
    local function upd() b.Text = textFn(); if colFn then b.BackgroundColor3 = colFn() end end
    upd()
    b.MouseButton1Click:Connect(function() fn(); upd() end)
    return b
end
local grid = mk("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, LayoutOrder = nx() }, pMain)
mk("UIGridLayout", { CellSize = UDim2.new(0.5, -2, 0, 26), CellPadding = UDim2.fromOffset(4, 4), SortOrder = Enum.SortOrder.LayoutOrder }, grid)
local function toggle(name, key, after)
    button(grid, function() return name .. ": " .. (CFG[key] and "ВКЛ" or "ВЫКЛ") end,
        function() CFG[key] = not CFG[key]; save(); if after then after() end end,
        function() return CFG[key] and GREEN or RED end)
end
toggle("Авто-блок", "block")
toggle("ESP", "esp", rebuildEsp)
toggle("M1 после блока", "m1blk")
toggle("M1 после дэша", "m1dash")
toggle("Только цель", "onlyTarget")
toggle("Лог ID анимаций", "log")

-- выбор цели списком
local listF
local tbtn = button(pMain, function() return "Цель: " .. (CFG.target == "" and "все игроки" or CFG.target) end,
    function() listF.Visible = not listF.Visible end)
listF = mk("ScrollingFrame", { Size = UDim2.new(1, 0, 0, 110), BackgroundColor3 = BG, Visible = false, ScrollBarThickness = 4,
    AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), LayoutOrder = nx() }, pMain)
mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }, listF)
refreshList = function()
    for _, c in ipairs(listF:GetChildren()) do if c:IsA("TextButton") then c:Destroy() end end
    local function item(name, val)
        local b = mk("TextButton", { Size = UDim2.new(1, -6, 0, 22), BackgroundColor3 = (CFG.target == val) and BLUE or BTN, Text = name,
            TextColor3 = TXT, Font = Enum.Font.Gotham, TextSize = 12 }, listF)
        rc(b, 5)
        b.MouseButton1Click:Connect(function()
            CFG.target = val; save(); listF.Visible = false
            tbtn.Text = "Цель: " .. (val == "" and "все игроки" or val)
            rebuildEsp(); refreshList()
        end)
    end
    item("Все игроки", "")
    for _, p in ipairs(Players:GetPlayers()) do if p ~= LP then item(p.DisplayName .. " (@" .. p.Name .. ")", p.Name) end end
end
refreshList()

local MS = { key = "touch", touch = "click", click = "key" }
button(pMain, function() return "Нажатия: " .. CFG.method:upper() end, function() CFG.method = MS[CFG.method] or "key"; save() end)
button(pMain, function() return "Копировать лог анимаций" end, function()
    local L = {}
    for id, s in pairs(seen) do L[#L + 1] = string.format("%s | x%d | prio %d | %s", id, s.n, s.p, s.who) end
    table.sort(L)
    local ok = pcall(function() setclipboard(table.concat(L, "\n")) end)
    say(ok and ("скопировано: " .. #L) or "нет setclipboard")
end)
stat = mk("TextLabel", { Size = UDim2.new(1, 0, 0, 26), BackgroundTransparency = 1, TextColor3 = Color3.fromRGB(170, 200, 255),
    Font = Enum.Font.Gotham, TextSize = 12, TextWrapped = true, Text = "готово", LayoutOrder = nx() }, pMain)

-- настройки: ползунок + поле для своего числа
local sl, active = {}, nil
local function slider(label, key, lo, hi, step, fmt, minV, maxV)
    local row = mk("Frame", { Size = UDim2.new(1, -6, 0, 42), BackgroundTransparency = 1, Active = true, LayoutOrder = nx() }, pSet)
    local lbl = mk("TextLabel", { Size = UDim2.new(1, -60, 0, 20), BackgroundTransparency = 1, TextColor3 = TXT, Font = Enum.Font.Gotham,
        TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = label }, row)
    local box = mk("TextBox", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(56, 20),
        BackgroundColor3 = BTN, TextColor3 = TXT, Font = Enum.Font.GothamBold, TextSize = 12, ClearTextOnFocus = true, Text = "" }, row)
    rc(box, 5)
    local track = mk("Frame", { Position = UDim2.new(0, 8, 0, 32), Size = UDim2.new(1, -16, 0, 6), BackgroundColor3 = BTN, BorderSizePixel = 0 }, row)
    rc(track, 3)
    local fill = mk("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = BLUE, BorderSizePixel = 0 }, track)
    rc(fill, 3)
    local knob = mk("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 0, 0.5, 0), Size = UDim2.fromOffset(18, 18),
        BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, ZIndex = 2 }, track)
    rc(knob, 9)
    local function refresh()
        local t = math.clamp((CFG[key] - lo) / (hi - lo), 0, 1)
        fill.Size = UDim2.new(t, 0, 1, 0); knob.Position = UDim2.new(t, 0, 0.5, 0)
        if not box:IsFocused() then box.Text = string.format(fmt, CFG[key]) end
    end
    local function setX(x)
        local w = track.AbsoluteSize.X
        if w <= 0 then return end
        local v = math.floor((lo + (hi - lo) * math.clamp((x - track.AbsolutePosition.X) / w, 0, 1)) / step + 0.5) * step
        CFG[key] = tonumber(string.format("%.3f", math.clamp(v, lo, hi)))
        refresh()
    end
    local hit = mk("Frame", { Position = UDim2.new(0, 0, 0, 24), Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, Active = true, ZIndex = 3 }, row)
    hit.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then active = setX; setX(i.Position.X) end
    end)
    box.FocusLost:Connect(function()
        local v = tonumber((box.Text:gsub(",", ".")))
        if v then CFG[key] = math.clamp(v, minV, maxV); save() end
        refresh()
    end)
    refresh()
end
conn(UIS.InputChanged:Connect(function(i)
    if active and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then active(i.Position.X) end
end))
conn(UIS.InputEnded:Connect(function(i)
    if active and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1) then active = nil; save() end
end))
slider("Дистанция реакции, студы", "range", 5, 40, 1, "%d", 3, 100)
slider("Реакция (задержка блока), с", "react", 0, 0.3, 0.01, "%.2f", 0, 2)
slider("Удержание блока, с", "hold", 0.2, 1.5, 0.05, "%.2f", 0.1, 5)
slider("Окно удара в блок, с", "hitWin", 0.1, 0.8, 0.05, "%.2f", 0.05, 3)
slider("Дистанция 
