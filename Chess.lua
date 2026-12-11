-- Chess Duels | Delta (Fast Blitz Edition)
local Players = game:GetService("Players")
local HS = game:GetService("HttpService")
local UIS = game:GetService("UserInputService")
local PG = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

local ok, err = pcall(function()
if env.__CHESSHINT_STOP then pcall(env.__CHESSHINT_STOP) end

local alive, ON = true, true
local FILES = "abcdefgh"
local START_KEY = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
local SF_DEPTH = 12      -- глубина под 3-мин блиц (можно 9..12)
local CA_DEPTH = 10      -- глубина для chess-api.com
local POLL_DT = 0.05

local httpReq = request or http_request or (syn and syn.request) or (fluxus and fluxus.request)

local MAP = {
    ["115225807911302"] = "P", ["89764885361194"] = "N", ["80281927019132"] = "B", ["103391638779841"] = "R",
    ["118620401880741"] = "Q", ["115164967554779"] = "K",
    ["70452849677091"] = "p", ["136899428984320"] = "n", ["101214090182304"] = "b", ["110879867494108"] = "r",
    ["94821738771746"] = "q", ["139566358250123"] = "k",
}

local function colorOf(piece)
    return piece and (piece:byte() < 97 and "w" or "b") or nil
end

---------------------------------------------------------------- быстрое чтение доски (кэш подписей)
local cachedSq, rankLabels, fileLabels = nil, {}, {}

local function bindSquares(sq)
    if sq == cachedSq and #rankLabels > 0 and #fileLabels > 0 then return end
    cachedSq = sq
    table.clear(rankLabels)
    table.clear(fileLabels)
    for _, c in ipairs(sq:GetChildren()) do
        local r = c:FindFirstChild("Rank")
        if r and r:IsA("TextLabel") then rankLabels[#rankLabels + 1] = { lbl = r, cell = c } end
        local f = c:FindFirstChild("File")
        if f and f:IsA("TextLabel") then fileLabels[#fileLabels + 1] = { lbl = f, cell = c } end
    end
end

local function snapshot()
    local b = PG:FindFirstChild("ChessUI")
    for _, n in ipairs({ "Screen", "Root", "Board" }) do
        b = b and b:FindFirstChild(n)
    end
    if not b then return nil, "нет доски" end
    local sq, pcs = b:FindFirstChild("Squares"), b:FindFirstChild("Pieces")
    if not (sq and pcs) then return nil, "нет Squares / Pieces" end

    bindSquares(sq)
    local fx, ry, size = {}, {}, 44
    for i = 1, #rankLabels do
        local item = rankLabels[i]
        ry[item.lbl.Text] = item.cell.AbsolutePosition.Y
        size = item.cell.AbsoluteSize.X
    end
    for i = 1, #fileLabels do
        local item = fileLabels[i]
        fx[item.lbl.Text] = item.cell.AbsolutePosition.X
    end
    if not (ry["1"] and ry["8"] and fx.a and fx.h) then
        cachedSq = nil
        return nil, "нет подписей клеток"
    end

    local mine = (ry["1"] > ry["8"]) and "w" or "b"
    local cells, unknown = {}, nil
    local tol = size * 0.25 -- строже порог, чтобы не ждать лишний тик после анимации

    for _, p in ipairs(pcs:GetChildren()) do
        if p:IsA("ImageLabel") and p.Visible then
            local id = p.Image:match("%d+$")
            local x, y = p.AbsolutePosition.X, p.AbsolutePosition.Y
            local bf, bfd, br, brd
            for f, v in pairs(fx) do
                local d = math.abs(x - v)
                if not bfd or d < bfd then bf, bfd = f, d end
            end
            for r, v in pairs(ry) do
                local d = math.abs(y - v)
                if not brd or d < brd then br, brd = r, d end
            end
            if bfd > tol or brd > tol then
                return nil, "фигуры двигаются..."
            end
            local sym = MAP[id]
            if sym then cells[bf .. br] = sym else unknown = id end
        end
    end
    if unknown then return nil, "неизвестная фигура: " .. tostring(unknown) end
    return cells, mine, { fx = fx, ry = ry, size = size }
end

---------------------------------------------------------------- FEN и права рокировки
local castle = { K = true, Q = true, k = true, q = true }
local function resetCastle()
    castle.K, castle.Q, castle.k, castle.q = true, true, true, true
end

local function updateCastle(cells)
    if cells.e1 ~= "K" then castle.K, castle.Q = false, false end
    if cells.h1 ~= "R" then castle.K = false end
    if cells.a1 ~= "R" then castle.Q = false end
    if cells.e8 ~= "k" then castle.k, castle.q = false, false end
    if cells.h8 ~= "r" then castle.k = false end
    if cells.a8 ~= "r" then castle.q = false end
end

local function boardKey(cells)
    local rows = {}
    for r = 8, 1, -1 do
        local row, e = "", 0
        for i = 1, 8 do
            local ch = cells[FILES:sub(i, i) .. r]
            if ch then
                if e > 0 then row = row .. e; e = 0 end
                row = row .. ch
            else
                e = e + 1
            end
        end
        if e > 0 then row = row .. e end
        rows[#rows + 1] = row
    end
    return table.concat(rows, "/")
end

local function buildFen(key, turn)
    local c = (castle.K and "K" or "")
        .. (castle.Q and "Q" or "")
        .. (castle.k and "k" or "")
        .. (castle.q and "q" or "")
    return key .. " " .. turn .. " " .. (c == "" and "-" or c) .. " - 0 1"
end

---------------------------------------------------------------- быстрые HTTP-запросы + параллельные движки
local cache, cacheCount = {}, 0
local lichessMisses = 0
local requestId = 0

local function httpGetJson(url)
    local body
    if httpReq then
        local okr, res = pcall(httpReq, { Url = url, Method = "GET" })
        if not okr or not res then return nil end
        if res.StatusCode and res.StatusCode ~= 200 then return nil end
        body = res.Body
    else
        local okr, res = pcall(function() return game:HttpGet(url) end)
        if not okr then return nil end
        body = res
    end
    if not body or body == "" then return nil end
    local okj, data = pcall(HS.JSONDecode, HS, body)
    return okj and data or nil
end

local function httpPostJson(url, tbl)
    if not httpReq then return nil end
    local okr, res = pcall(httpReq, {
        Url = url,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HS:JSONEncode(tbl),
    })
    if not okr or not res then return nil end
    if res.StatusCode and res.StatusCode ~= 200 then return nil end
    if not res.Body or res.Body == "" then return nil end
    local okj, data = pcall(HS.JSONDecode, HS, res.Body)
    return okj and data or nil
end

local function askFast(f, reqId, onResult)
    local hit = cache[f]
    if hit then
        onResult(hit)
        return
    end

    local enc = HS:UrlEncode(f)
    local done, bestCount = false, 0
    local active = 0
    local caStarted, sfStarted = false, false

    local startChessApi, startStockfish

    local function finish(lines, isLichess)
        if not alive or not ON or reqId ~= requestId then return end
        if not lines or #lines == 0 then return end
        if done and not (isLichess and #lines > bestCount) then return end
        done = true
        bestCount = #lines
        if cacheCount > 200 then table.clear(cache); cacheCount = 0 end
        cache[f] = lines
        cacheCount = cacheCount + 1
        onResult(lines)
    end

    local function trackDone()
        active = active - 1
        if done or not alive or not ON or reqId ~= requestId then return end
        if active <= 0 then
            if httpReq and not caStarted then
                startChessApi()
            elseif not sfStarted then
                startStockfish()
            else
                onResult(nil)
            end
        end
    end

    startStockfish = function()
        if sfStarted or done or not alive or not ON or reqId ~= requestId then return end
        sfStarted = true
        active = active + 1
        task.spawn(function()
            local r2 = httpGetJson("https://stockfish.online/api/s/v2.php?fen=" .. enc .. "&depth=" .. SF_DEPTH)
            if r2 and r2.success and r2.bestmove then
                local mv = tostring(r2.bestmove):match("bestmove%s+([a-h][1-8][a-h][1-8][qrbn]?)")
                if mv then
                    local sc = r2.mate and ("#" .. tostring(r2.mate)) or string.format("%+.2f", tonumber(r2.evaluation) or 0)
                    finish({ { mv = mv, sc = sc, src = "sf d" .. SF_DEPTH } }, false)
                end
            end
            trackDone()
        end)
    end

    startChessApi = function()
        if caStarted or not httpReq or done or not alive or not ON or reqId ~= requestId then return end
        caStarted = true
        active = active + 1
        task.delay(0.55, startStockfish) -- подстраховка, если chess-api задумался
        task.spawn(function()
            local r = httpPostJson("https://chess-api.com/v1", {
                fen = f,
                depth = CA_DEPTH,
                maxThinkingTime = 50,
            })
            if r and not r.error then
                local mv = r.move or r.lan or (r.from and r.to and (r.from .. r.to .. (r.promotion or "")))
                if type(mv) == "string" and mv:match("^[a-h][1-8][a-h][1-8][qrbn]?$") then
                    local sc = r.mate and ("#" .. tostring(r.mate)) or string.format("%+.2f", tonumber(r.eval) or 0)
                    finish({ { mv = mv, sc = sc, src = "chess-api d" .. tostring(r.depth or CA_DEPTH) } }, false)
                end
            end
            trackDone()
        end)
    end

    if lichessMisses < 2 then
        active = active + 1
        if httpReq then
            task.delay(0.18, startChessApi)
        else
            task.delay(0.25, startStockfish)
        end
        task.spawn(function()
            local res = httpGetJson("https://lichess.org/api/cloud-eval?fen=" .. enc .. "&multiPv=2")
            if res and res.pvs and #res.pvs > 0 then
                local lines = {}
                for _, pv in ipairs(res.pvs) do
                    local mv = tostring(pv.moves):match("^([a-h][1-8][a-h][1-8][qrbn]?)")
                    if mv then
                        local sc = pv.mate and ("#" .. tostring(pv.mate)) or string.format("%+.2f", (pv.cp or 0) / 100)
                        lines[#lines + 1] = { mv = mv, sc = sc, src = "lichess d" .. tostring(res.depth or "?") }
                    end
                end
                if #lines > 0 then
                    lichessMisses = 0
                    finish(lines, true)
                else
                    lichessMisses = lichessMisses + 1
                end
            else
                lichessMisses = lichessMisses + 1
            end
            trackDone()
        end)
    elseif httpReq then
        startChessApi()
    else
        startStockfish()
    end
end

---------------------------------------------------------------- окно и подсветка
local function mk(c, p, par)
    local o = Instance.new(c)
    for k, v in pairs(p) do o[k] = v end
    o.Parent = par
    return o
end

local g = mk("ScreenGui", { Name = "ChessHint", ResetOnSpawn = false, DisplayOrder = 999 }, PG)
local ov = mk("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Active = false }, g)
local win = mk("Frame", {
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.new(0.5, 0, 0, 4),
    Size = UDim2.fromOffset(270, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = Color3.fromRGB(28, 30, 38),
    BackgroundTransparency = 0.1,
}, g)
mk("UICorner", { CornerRadius = UDim.new(0, 8) }, win)
mk("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, win)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }, win)

local tg = mk("TextButton", {
    Size = UDim2.new(1, 0, 0, 24),
    BackgroundColor3 = Color3.fromRGB(40, 120, 70),
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    Text = "Подсказки: ВКЛ",
    LayoutOrder = 1,
}, win)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, tg)

local txt = mk("TextLabel", {
    Size = UDim2.new(1, 0, 0, 64),
    BackgroundTransparency = 1,
    TextColor3 = Color3.fromRGB(230, 235, 245),
    Font = Enum.Font.GothamBold,
    TextSize = 13,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    LayoutOrder = 2,
    Text = "жду доску...",
}, win)

local function clearOv()
    for _, c in ipairs(ov:GetChildren()) do c:Destroy() end
end

local function box(name, geo, col, tr, stroke)
    local x, y = geo.fx[name:sub(1, 1)], geo.ry[name:sub(2, 2)]
    if not (x and y) then return end
    local f = mk("Frame", {
        Position = UDim2.fromOffset(x - ov.AbsolutePosition.X, y - ov.AbsolutePosition.Y),
        Size = UDim2.fromOffset(geo.size, geo.size),
        BackgroundColor3 = col,
        BackgroundTransparency = tr,
        BorderSizePixel = 0,
        Active = false,
    }, ov)
    if stroke then mk("UIStroke", { Color = col, Thickness = 3 }, f) end
end

local function render(lines, geo, who)
    clearOv()
    local head = "Твой ход (" .. (who == "w" and "белые" or "чёрные") .. ")"
    local out = { head }
    for i, l in ipairs(lines) do
        local promo = #l.mv >= 5 and ("=" .. l.mv:sub(5, 5):upper()) or ""
        out[#out + 1] = string.format("%d) %s → %s%s   %s", i, l.mv:sub(1, 2), l.mv:sub(3, 4), promo, l.sc)
        local col = i == 1 and Color3.fromRGB(60, 200, 90) or Color3.fromRGB(240, 200, 60)
        box(l.mv:sub(1, 2), geo, col, 0.7, true)
        box(l.mv:sub(3, 4), geo, col, 0.45, false)
    end
    out[#out + 1] = lines[1].src
    txt.Text = table.concat(out, "\n")
end

-- плавное перетаскивание панели (телефон + мышь)
local uisConns = {}
do
    local dragInput, sp, si
    txt.Active = true
    txt.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragInput = i
            sp = win.Position
            si = i.Position
        end
    end)
    uisConns[#uisConns + 1] = UIS.InputChanged:Connect(function(i)
        if dragInput and (i == dragInput or (dragInput.UserInputType == Enum.UserInputType.MouseButton1 and i.UserInputType == Enum.UserInputType.MouseMovement)) then
            local v = i.Position - si
            win.Position = UDim2.new(sp.X.Scale, sp.X.Offset + v.X, sp.Y.Scale, sp.Y.Offset + v.Y)
        end
    end)
    uisConns[#uisConns + 1] = UIS.InputEnded:Connect(function(i)
        if i == dragInput then dragInput = nil end
    end)
end

---------------------------------------------------------------- основной цикл: считаем только свои ходы
local prevCells, lastProc, retryAfter = nil, "", 0

tg.MouseButton1Click:Connect(function()
    ON = not ON
    tg.Text = "Подсказки: " .. (ON and "ВКЛ" or "ВЫКЛ")
    tg.BackgroundColor3 = ON and Color3.fromRGB(40, 120, 70) or Color3.fromRGB(120, 50, 50)
    requestId = requestId + 1
    if not ON then
        clearOv()
        txt.Text = "выкл"
    else
        prevCells, lastProc, retryAfter = nil, "", 0
    end
end)

task.spawn(function()
    while alive do
        task.wait(POLL_DT)
        local ok3, e3 = pcall(function()
            if not ON then return end
            local cells, mine, geo = snapshot()
            if not cells then
                if mine ~= "фигуры двигаются..." then
                    clearOv()
                    txt.Text = tostring(mine)
                    prevCells, lastProc, lichessMisses = nil, "", 0
                    resetCastle()
                end
                return
            end

            local key = boardKey(cells)
            if key == lastProc or os.clock() < retryAfter then return end

            local shouldCalc = false
            if key == START_KEY then
                resetCastle()
                lichessMisses = 0
                prevCells = table.clone(cells)
                lastProc = key
                if mine == "w" then
                    shouldCalc = true
                else
                    clearOv()
                    txt.Text = "ждём ход белых..."
                    return
                end
            elseif not prevCells then
                resetCastle()
                updateCastle(cells)
                prevCells = table.clone(cells)
                lastProc = key
                shouldCalc = true
            else
                -- Определяем, чья фигура встала на новую клетку
                local myLanded, oppLanded = false, false
                for sq, newP in pairs(cells) do
                    if prevCells[sq] ~= newP then
                        if colorOf(newP) == mine then myLanded = true else oppLanded = true end
                    end
                end
                if not myLanded and not oppLanded then return end -- кадр в середине взятия

                updateCastle(cells)
                prevCells = table.clone(cells)
                lastProc = key

                if myLanded and not oppLanded then
                    -- Сходил я: не тратим запрос, ждём ход соперника
                    requestId = requestId + 1
                    clearOv()
                    txt.Text = "ход соперника..."
                    return
                end
                shouldCalc = true
            end

            if shouldCalc then
                local f = buildFen(key, mine)
                requestId = requestId + 1
                local thisReq = requestId
                local capturedGeo = geo
                txt.Text = "считаю..."
                askFast(f, thisReq, function(lines)
                    if not alive or not ON or thisReq ~= requestId then return end
                    if not lines then
                        txt.Text = "нет ответа; повтор через 1.5 с"
                        lastProc = ""
                        retryAfter = os.clock() + 1.5
                    else
                        render(lines, capturedGeo, mine)
                    end
                end)
            end
        end)
        if not ok3 then
            txt.Text = "ошибка: " .. tostring(e3):sub(1, 90)
        end
    end
end)

env.__CHESSHINT_STOP = function()
    alive = false
    for _, c in ipairs(uisConns) do pcall(function() c:Disconnect() end) end
    pcall(function() g:Destroy() end)
end
end)

if not ok then
    local g = Instance.new("ScreenGui"); g.Parent = PG
    local t = Instance.new("TextLabel")
    t.Size = UDim2.new(1, 0, 0, 70); t.BackgroundColor3 = Color3.fromRGB(120, 30, 30); t.TextColor3 = Color3.new(1, 1, 1)
    t.TextWrapped = true; t.TextSize = 14; t.Text = "chess_hint ошибка: " .. tostring(err); t.Parent = g
    task.delay(40, function() g:Destroy() end)
end
