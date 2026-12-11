-- Chess Duels | Delta: быстрые подсказки (Lichess + chess-api.com, кэш)
local Players, HS = game:GetService("Players"), game:GetService("HttpService")
local PG = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

local ok, err = pcall(function()
if env.__CHESSHINT_STOP then pcall(env.__CHESSHINT_STOP) end
local alive, ON = true, true
local FILES = "abcdefgh"
local MAP = {
    ["115225807911302"] = "P", ["89764885361194"] = "N", ["80281927019132"] = "B", ["103391638779841"] = "R",
    ["118620401880741"] = "Q", ["115164967554779"] = "K",
    ["70452849677091"] = "p", ["136899428984320"] = "n", ["101214090182304"] = "b", ["110879867494108"] = "r",
    ["94821738771746"] = "q", ["139566358250123"] = "k" }

---------------------------------------------------------------- чтение доски
local function snapshot()
    local b = PG:FindFirstChild("ChessUI")
    for _, n in ipairs({ "Screen", "Root", "Board" }) do b = b and b:FindFirstChild(n) end
    if not b then return nil, "нет доски" end
    local sq, pcs = b:FindFirstChild("Squares"), b:FindFirstChild("Pieces")
    if not (sq and pcs) then return nil, "нет Squares / Pieces" end
    local fx, ry, size = {}, {}, 44
    for _, c in ipairs(sq:GetChildren()) do
        local r, f = c:FindFirstChild("Rank"), c:FindFirstChild("File")
        if r and r:IsA("TextLabel") then ry[r.Text] = c.AbsolutePosition.Y; size = c.AbsoluteSize.X end
        if f and f:IsA("TextLabel") then fx[f.Text] = c.AbsolutePosition.X end
    end
    if not (ry["1"] and ry["8"] and fx.a and fx.h) then return nil, "нет подписей клеток" end
    local mine = (ry["1"] > ry["8"]) and "w" or "b"
    local cells, unknown = {}, nil
    for _, p in ipairs(pcs:GetChildren()) do
        if p:IsA("ImageLabel") and p.Visible then
            local id = p.Image:match("%d+$")
            local x, y = p.AbsolutePosition.X, p.AbsolutePosition.Y
            local bf, bfd, br, brd
            for f, v in pairs(fx) do local d = math.abs(x - v); if not bfd or d < bfd then bf, bfd = f, d end end
            for r, v in pairs(ry) do local d = math.abs(y - v); if not brd or d < brd then br, brd = r, d end end
            if bfd > size * 0.4 or brd > size * 0.4 then return nil, "фигуры двигаются..." end
            if MAP[id] then cells[bf .. br] = MAP[id] else unknown = id end
        end
    end
    if unknown then return nil, "неизвестная фигура: " .. tostring(unknown) end
    return cells, mine, { fx = fx, ry = ry, size = size }
end

local function fen(cells, turn)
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
    local c = ""
    if cells.e1 == "K" then
        if cells.h1 == "R" then c = c .. "K" end
        if cells.a1 == "R" then c = c .. "Q" end
    end
    if cells.e8 == "k" then
        if cells.h8 == "r" then c = c .. "k" end
        if cells.a8 == "r" then c = c .. "q" end
    end
    return table.concat(rows, "/") .. " " .. turn .. " " .. (c == "" and "-" or c) .. " - 0 1"
end

local prevCells, turn = nil, nil
local function colorOf(piece) if not piece then return nil end return piece:match("%u") and "w" or "b" end
local function boardKey(cells) return fen(cells, "w"):match("^%S+") end
local function isInitialPosition(cells)
    return boardKey(cells) == "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
end
local function updateTurn(cells, mine)
    if not prevCells then
        turn = isInitialPosition(cells) and "w" or mine
    else
        local removed, added = { w = 0, b = 0 }, { w = 0, b = 0 }
        for sq, oldPiece in pairs(prevCells) do
            local newPiece = cells[sq]
            if oldPiece ~= newPiece then
                local a, b = colorOf(oldPiece), colorOf(newPiece)
                if a then removed[a] = removed[a] + 1 end
                if b then added[b] = added[b] + 1 end
            end
        end
        for sq, newPiece in pairs(cells) do
            if prevCells[sq] == nil then
                local b = colorOf(newPiece)
                if b then added[b] = added[b] + 1 end
            end
        end
        local whiteMoved = removed.w > 0 and added.w > 0
        local blackMoved = removed.b > 0 and added.b > 0
        if whiteMoved and not blackMoved then turn = "b"
        elseif blackMoved and not whiteMoved then turn = "w" end
    end
    prevCells = table.clone(cells)
    return turn
end

---------------------------------------------------------------- движок: Lichess → chess-api.com
local function ask(f)
    local result, done = nil, false

    -- 1. Lichess cloud-eval: мгновенно, пока идёт теория
    task.spawn(function()
        local ok1, res = pcall(function()
            return HS:JSONDecode(game:HttpGet(
                "https://lichess.org/api/cloud-eval?fen=" .. HS:UrlEncode(f) .. "&multiPv=2"
            ))
        end)
        if ok1 and res and res.pvs and not done then
            local lines = {}
            for _, pv in ipairs(res.pvs) do
                local mv = tostring(pv.moves):match("^%S+")
                if mv then
                    lines[#lines + 1] = {
                        mv = mv,
                        sc = pv.mate and ("#" .. pv.mate) or string.format("%+.2f", (pv.cp or 0) / 100),
                        src = "lichess d" .. tostring(res.depth or "?")
                    }
                end
            end
            if #lines > 0 and not done then result, done = lines, true end
        end
    end)

    -- ждём Lichess максимум 0.8с
    local t0 = os.clock()
    while not done and os.clock() - t0 < 0.8 do task.wait(0.02) end
    if done then return result end

    -- 2. chess-api.com: Stockfish без ключа, быстрее stockfish.online
    task.spawn(function()
        local ok2, res = pcall(function()
            return HS:HttpPost(
                "https://chess-api.com/v1",
                HS:JSONEncode({ fen = f, depth = 12 }),
                Enum.HttpContentType.ApplicationJson
            )
        end)
        if ok2 and res and not done then
            local dec = type(res) == "string" and HS:JSONDecode(res) or res
            if dec and dec.move and not done then
                -- поддержка разных вариантов формата ответа
                local sc
                if dec.mate then
                    sc = "#" .. tostring(dec.mate)
                elseif dec.eval ~= nil then
                    sc = string.format("%+.2f", tonumber(dec.eval) or 0)
                elseif dec.centipawns ~= nil then
                    sc = string.format("%+.2f", (tonumber(dec.centipawns) or 0) / 100)
                else
                    sc = "?"
                end
                result = { { mv = tostring(dec.move):sub(1, 4), sc = sc, src = "chess-api d12" } }
                done = true
            end
        end
    end)

    -- ждём fallback максимум 3с
    t0 = os.clock()
    while not done and os.clock() - t0 < 3 do task.wait(0.02) end
    return result or {}
end

-- кэш по полному FEN (включая очередь)
local cache = {}
local function cachedAsk(f)
    local hit = cache[f]
    if hit then return hit end
    local lines = ask(f)
    if #lines > 0 then
        cache[f] = lines
        local n = 0; for _ in pairs(cache) do n = n + 1 end
        if n > 128 then for k in pairs(cache) do cache[k] = nil; break end end
    end
    return lines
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
local win = mk("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 4), Size = UDim2.fromOffset(270, 0),
    AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Color3.fromRGB(28, 30, 38), BackgroundTransparency = 0.1 }, g)
mk("UICorner", { CornerRadius = UDim.new(0, 8) }, win)
mk("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, win)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }, win)
local tg = mk("TextButton", { Size = UDim2.new(1, 0, 0, 24), BackgroundColor3 = Color3.fromRGB(40, 120, 70), TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold, TextSize = 12, Text = "Подсказки: ВКЛ", LayoutOrder = 1 }, win)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, tg)
local txt = mk("TextLabel", { Size = UDim2.new(1, 0, 0, 64), BackgroundTransparency = 1, TextColor3 = Color3.fromRGB(230, 235, 245),
    Font = Enum.Font.GothamBold, TextSize = 13, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, LayoutOrder = 2, Text = "жду доску..." }, win)

local function clearOv() for _, c in ipairs(ov:GetChildren()) do c:Destroy() end end
tg.MouseButton1Click:Connect(function()
    ON = not ON
    tg.Text = "Подсказки: " .. (ON and "ВКЛ" or "ВЫКЛ")
    tg.BackgroundColor3 = ON and Color3.fromRGB(40, 120, 70) or Color3.fromRGB(120, 50, 50)
    if not ON then clearOv(); txt.Text = "выкл" end
end)

local function box(name, geo, col, tr, stroke)
    local x, y = geo.fx[name:sub(1, 1)], geo.ry[name:sub(2, 2)]
    if not (x and y) then return end
    local f = mk("Frame", { Position = UDim2.fromOffset(x - ov.AbsolutePosition.X, y - ov.AbsolutePosition.Y), Size = UDim2.fromOffset(geo.size, geo.size),
        BackgroundColor3 = col, BackgroundTransparency = tr, BorderSizePixel = 0, Active = false }, ov)
    if stroke then mk("UIStroke", { Color = col, Thickness = 3 }, f) end
end
local function render(lines, geo, who)
    clearOv()
    local head = "Ход: " .. (who == "w" and "белые" or "чёрные") .. "  (оценка за белых)"
    if #lines == 0 then txt.Text = head .. "\nнет ответа от движка"; return end
    local out = { head }
    for i, l in ipairs(lines) do
        out[#out + 1] = string.format("%d) %s → %s   %s", i, l.mv:sub(1, 2), l.mv:sub(3, 4), l.sc)
        local col = i == 1 and Color3.fromRGB(60, 200, 90) or Color3.fromRGB(240, 200, 60)
        box(l.mv:sub(1, 2), geo, col, 0.7, true)
        box(l.mv:sub(3, 4), geo, col, 0.45, false)
    end
    out[#out + 1] = lines[1].src
    txt.Text = table.concat(out, "\n")
end

-- перетаскивание панели
do
    local d, sp, si
    txt.Active = true
    txt.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            d = true; sp = win.Position; si = i.Position
            i.Changed:Connect(function() if i.UserInputState == Enum.UserInputState.End then d = false end end)
        end
    end)
    txt.InputChanged:Connect(function(i)
        if d and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
            local v = i.Position - si
            win.Position = UDim2.new(sp.X.Scale, sp.X.Offset + v.X, sp.Y.Scale, sp.Y.Offset + v.Y)
        end
    end)
end

---------------------------------------------------------------- цикл: опрос 0.05с
local lastKey, stable, lastProc = "", 0, ""
local requestId, retryAfter = 0, 0
task.spawn(function()
    while alive do
        task.wait(0.05)
        local ok3, e3 = pcall(function()
            if not ON then return end
            local cells, mine, geo = snapshot()
            if not cells then
                if mine ~= "фигуры двигаются..." then clearOv(); txt.Text = tostring(mine) end
                return
            end

            local key = boardKey(cells)
            if key == lastKey then stable = stable + 1 else lastKey, stable = key, 0; requestId = requestId + 1 end

            if stable >= 1 and key ~= lastProc and os.clock() >= retryAfter then
                lastProc = key
                local who = updateTurn(cells, mine)
                local f = fen(cells, who)
                requestId = requestId + 1
                local thisRequest = requestId
                local capturedGeo = geo
                txt.Text = "считаю..."
                task.spawn(function()
                    local lines = cachedAsk(f)
                    if not alive or not ON or thisRequest ~= requestId or key ~= lastKey then return end
                    local freshCells = snapshot()
                    if not freshCells or boardKey(freshCells) ~= key then return end
                    if #lines == 0 then
                        txt.Text = "нет ответа от движка; повтор через 2 с"
                        lastProc = ""
                        retryAfter = os.clock() + 2
                    else
                        render(lines, capturedGeo, who)
                    end
                end)
            end
        end)
        if not ok3 then txt.Text = "ошибка чтения доски: " .. tostring(e3):sub(1, 90) end
    end
end)

env.__CHESSHINT_STOP = function()
    alive = false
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
