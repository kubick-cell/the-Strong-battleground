-- Chess Duels | Delta: два лучших хода, быстрая версия: параллельные запросы, кэш, предзагрузка, tablebase
local Players, HS = game:GetService("Players"), game:GetService("HttpService")
local PG = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

local ok, err = pcall(function()
if env.__CHESSHINT_STOP then pcall(env.__CHESSHINT_STOP) end
local alive, ON = true, true
local FILES = "abcdefgh"
local DEPTH = 11 -- глубина stockfish.online: меньше = быстрее (для блица 10-12 достаточно)
local geoC, geoT = nil, 0
-- картинки фигур из дампа: заглавные - белые, строчные - чёрные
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
    local fx, ry, size
    if geoC and os.clock() - geoT < 1.5 then
        fx, ry, size = geoC.fx, geoC.ry, geoC.size
    else
        fx, ry, size = {}, {}, 44
        for _, c in ipairs(sq:GetChildren()) do
            local r, f = c:FindFirstChild("Rank"), c:FindFirstChild("File")
            if r and r:IsA("TextLabel") then ry[r.Text] = c.AbsolutePosition.Y; size = c.AbsoluteSize.X end
            if f and f:IsA("TextLabel") then fx[f.Text] = c.AbsolutePosition.X end
        end
        if not (ry["1"] and ry["8"] and fx.a and fx.h) then return nil, "нет подписей клеток" end
        geoC, geoT = { fx = fx, ry = ry, size = size }, os.clock()
    end
    local mine = (ry["1"] > ry["8"]) and "w" or "b" -- кто внизу экрана, тот и я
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

-- Очередность: учитываем все 64 клетки, включая пустые клетки.
local prevCells, turn = nil, nil
local function colorOf(piece)
    if not piece then return nil end
    return piece:match("%u") and "w" or "b"
end
local function opposite(side) return side == "w" and "b" or "w" end
local function boardKey(cells)
    return fen(cells, "w"):match("^%S+")
end
local function isInitialPosition(cells)
    return boardKey(cells) == "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
end
local function updateTurn(cells, mine)
    if not prevCells then
        -- В начальной позиции очередь известна. При запуске посреди партии
        -- используем цвет игрока как начальное предположение.
        turn = isInitialPosition(cells) and "w" or mine
    else
        local removed, added = {w=0,b=0}, {w=0,b=0}
        for r = 1, 8 do
            for i = 1, 8 do
                local sq = FILES:sub(i, i) .. r
                local oldPiece, newPiece = prevCells[sq], cells[sq]
                if oldPiece ~= newPiece then
                    local a, b = colorOf(oldPiece), colorOf(newPiece)
                    if a then removed[a] = removed[a] + 1 end
                    if b then added[b] = added[b] + 1 end
                end
            end
        end
        local whiteMoved = removed.w > 0 and added.w > 0
        local blackMoved = removed.b > 0 and added.b > 0
        if whiteMoved and not blackMoved then
            turn = "b"
        elseif blackMoved and not whiteMoved then
            turn = "w"
        elseif whiteMoved and blackMoved then
            -- Между снимками успели пройти два хода: очередь вернулась
            -- к стороне, которая должна была ходить до этих двух ходов.
            -- Не переключаем её наугад.
        end
    end
    prevCells = table.clone(cells)
    return turn
end

---------------------------------------------------------------- движок: параллельные запросы, кэш, tablebase, предзагрузка
local cache, inflight, ncache = {}, {}, 0
local function countPieces(c) local n = 0; for _ in pairs(c) do n = n + 1 end; return n end
local function parseCloud(r)
    if not (r and r.pvs) then return end
    local l = {}
    for _, pv in ipairs(r.pvs) do
        local mv = tostring(pv.moves):match("^%S+")
        if mv then l[#l + 1] = { mv = mv, sc = pv.mate and ("#" .. pv.mate) or string.format("%+.2f", (pv.cp or 0) / 100), src = "lichess d" .. tostring(r.depth or "?") } end
    end
    return l
end
local function parseSF(r)
    if not (r and r.success) then return end
    local mv = tostring(r.bestmove):match("bestmove%s+(%S+)")
    if mv then return { { mv = mv, sc = r.mate and ("#" .. r.mate) or string.format("%+.2f", tonumber(r.evaluation) or 0), src = "stockfish d" .. DEPTH } } end
end
local TBW = { loss = "выигрыш", draw = "ничья", win = "проигрыш", ["cursed-win"] = "ничья*", ["blessed-loss"] = "ничья*" }
local function parseTB(r)
    if not (r and r.moves) then return end
    local l = {}
    for i = 1, math.min(2, #r.moves) do
        local m = r.moves[i]
        l[#l + 1] = { mv = m.uci, sc = "TB " .. (TBW[m.category] or tostring(m.category)), src = "tablebase" }
    end
    return l
end

-- три запроса одновременно; побеждает первый ответ (приоритет: tablebase > lichess > stockfish)
local function ask(f, n)
    if cache[f] then return cache[f], 0, true end
    if inflight[f] then -- этот же запрос уже летит (предзагрузка): ждём его, а не шлём второй
        local t = os.clock()
        while inflight[f] and not cache[f] and os.clock() - t < 8 do task.wait(0.02) end
        if cache[f] then return cache[f], os.clock() - t, true end
    end
    inflight[f] = true
    local t0 = os.clock()
    local out, cloud, tb, left = nil, nil, nil, 0
    local function go(url, parse, kind)
        left = left + 1
        task.spawn(function()
            local ok1, r = pcall(function() return HS:JSONDecode(game:HttpGet(url)) end)
            local l = ok1 and parse(r) or nil
            if l and #l > 0 then
                if kind == "c" then cloud = l elseif kind == "t" then tb = l end
                out = out or l
            end
            left = left - 1
        end)
    end
    local enc = HS:UrlEncode(f)
    go("https://lichess.org/api/cloud-eval?fen=" .. enc .. "&multiPv=2", parseCloud, "c")
    if n <= 7 then
        go("https://tablebase.lichess.org/standard?fen=" .. HS:UrlEncode((f:gsub("^(%S+ %S+) %S+ ", "%1 - "))), parseTB, "t")
    end
    go("https://stockfish.online/api/s/v2.php?fen=" .. enc .. "&depth=" .. DEPTH, parseSF, "s")
    while not out and left > 0 and os.clock() - t0 < 8 do task.wait(0.02) end
    if out and not cloud and not tb and left > 0 then -- у Lichess два хода: ждём его ещё чуть-чуть
        local t1 = os.clock()
        while not (cloud or tb) and left > 0 and os.clock() - t1 < 0.25 do task.wait(0.02) end
    end
    local res = tb or cloud or out
    if res then
        if ncache > 300 then cache, ncache = {}, 0 end
        cache[f] = res; ncache = ncache + 1
    end
    inflight[f] = nil
    return res or {}, os.clock() - t0, false
end

-- ход на копии доски (рокировка, взятие на проходе, превращение) - для предзагрузки
local function applyMove(cells, mv)
    local c = table.clone(cells)
    local from, to, promo = mv:sub(1, 2), mv:sub(3, 4), mv:sub(5, 5)
    local p = c[from]
    if not p then return nil end
    c[from] = nil
    if (p == "K" or p == "k") and math.abs(FILES:find(from:sub(1, 1)) - FILES:find(to:sub(1, 1))) == 2 then
        local r = from:sub(2, 2)
        if to:sub(1, 1) == "g" then c["f" .. r] = c["h" .. r]; c["h" .. r] = nil
        else c["d" .. r] = c["a" .. r]; c["a" .. r] = nil end
    end
    if (p == "P" or p == "p") and from:sub(1, 1) ~= to:sub(1, 1) and not cells[to] then c[to:sub(1, 1) .. from:sub(2, 2)] = nil end
    c[to] = (promo ~= "") and (p:match("%u") and promo:upper() or promo:lower()) or p
    return c
end
-- пока ты думаешь, заранее считаем позиции после двух лучших ходов: следующий ответ придёт из кэша
local function prefetch(cells, lines, who)
    for i = 1, math.min(2, #lines) do
        local c2 = applyMove(cells, lines[i].mv)
        if c2 then
            local f2 = fen(c2, opposite(who))
            if not cache[f2] and not inflight[f2] then task.spawn(function() ask(f2, countPieces(c2)) end) end
        end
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
local function render(lines, geo, who, ms, cached)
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
    out[#out + 1] = lines[1].src .. (cached and " · кэш" or string.format(" · %d мс", (ms or 0) * 1000))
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

---------------------------------------------------------------- цикл: быстрый опрос, анализ сразу после короткой стабилизации
local lastKey, stable, lastProc = "", 0, ""
local requestId, retryAfter = 0, 0
task.spawn(function()
    while alive do
        task.wait(0.10)
        local ok3, e3 = pcall(function()
            if not ON then return end
            local cells, mine, geo = snapshot()
            if not cells then
                if mine ~= "фигуры двигаются..." then clearOv(); txt.Text = tostring(mine) end
                return
            end
            local key = boardKey(cells)
            if key == lastKey then
                stable = stable + 1
            else
                lastKey, stable = key, 0
                requestId = requestId + 1
            end
            if stable >= 1 and key ~= lastProc and os.clock() >= retryAfter then
                lastProc = key
                local who = updateTurn(cells, mine)
                local f = fen(cells, who)
                requestId = requestId + 1
                local myReq = requestId
                if not cache[f] then txt.Text = "считаю..." end
                task.spawn(function()
                    local lines, ms, cached = ask(f, countPieces(cells))
                    if not alive or not ON or myReq ~= requestId then return end
                    if #lines == 0 then
                        txt.Text = "нет ответа; повтор через 1 с"
                        lastProc = ""
                        retryAfter = os.clock() + 1
                    else
                        render(lines, geo, who, ms, cached)
                        prefetch(cells, lines, who)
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
