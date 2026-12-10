-- Chess Duels | Delta: Stockfish 19 + Lichess Cloud Eval + подсветка клеток
local Players, HS = game:GetService("Players"), game:GetService("HttpService")
local PG = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

local ok, err = pcall(function()
if env.__CHESSHINT_STOP then pcall(env.__CHESSHINT_STOP) end
local alive, ON = true, true
local FILES = "abcdefgh"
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
    local fx, ry, size = {}, {}, 44
    for _, c in ipairs(sq:GetChildren()) do
        local r, f = c:FindFirstChild("Rank"), c:FindFirstChild("File")
        if r and r:IsA("TextLabel") then ry[r.Text] = c.AbsolutePosition.Y; size = c.AbsoluteSize.X end
        if f and f:IsA("TextLabel") then fx[f.Text] = c.AbsolutePosition.X end
    end
    if not (ry["1"] and ry["8"] and fx.a and fx.h) then return nil, "нет подписей клеток" end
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

local castlingRights = nil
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
    local c = castlingRights
    if c == nil then
        c = ""
        if cells.e1 == "K" then
            if cells.h1 == "R" then c = c .. "K" end
            if cells.a1 == "R" then c = c .. "Q" end
        end
        if cells.e8 == "k" then
            if cells.h8 == "r" then c = c .. "k" end
            if cells.a8 == "r" then c = c .. "q" end
        end
    end
    return table.concat(rows, "/") .. " " .. turn .. " " .. (c == "" and "-" or c) .. " - 0 1"
end

-- Очередь хода: определяем цвет реально переместившейся фигуры,
-- а не первую изменившуюся клетку (pairs() не гарантирует порядок).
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
local function detectMover(oldCells, newCells)
    -- Считаем исчезнувшие и появившиеся фигуры отдельно по цветам.
    -- Это устойчивее к pairs() и корректно обрабатывает взятия,
    -- превращения пешки и рокировку.
    local moved = { w = false, b = false }
    local removed = { w = 0, b = 0 }
    local added = { w = 0, b = 0 }
    for r = 1, 8 do
        for i = 1, 8 do
            local sq = FILES:sub(i, i) .. r
            local oldPiece, newPiece = oldCells[sq], newCells[sq]
            if oldPiece ~= newPiece then
                local oldSide, newSide = colorOf(oldPiece), colorOf(newPiece)
                if oldSide then removed[oldSide] = removed[oldSide] + 1 end
                if newSide then added[newSide] = added[newSide] + 1 end
            end
        end
    end
    for _, side in ipairs({ "w", "b" }) do
        moved[side] = removed[side] > 0 and added[side] > 0
    end
    if moved.w and moved.b then return "both" end -- между снимками успели сделать два хода
    if moved.w then return "w" end
    if moved.b then return "b" end
    return nil -- не угадываем очередь по случайному изменению доски
end
local function initializeCastling(cells)
    local c = ""
    if cells.e1 == "K" and cells.h1 == "R" then c = c .. "K" end
    if cells.e1 == "K" and cells.a1 == "R" then c = c .. "Q" end
    if cells.e8 == "k" and cells.h8 == "r" then c = c .. "k" end
    if cells.e8 == "k" and cells.a8 == "r" then c = c .. "q" end
    castlingRights = c
end
local function updateCastling(oldCells, newCells)
    local c = castlingRights or ""
    if oldCells.e1 == "K" and newCells.e1 ~= "K" then c = c:gsub("K", ""):gsub("Q", "") end
    if oldCells.e8 == "k" and newCells.e8 ~= "k" then c = c:gsub("k", ""):gsub("q", "") end
    if oldCells.h1 == "R" and newCells.h1 ~= "R" then c = c:gsub("K", "") end
    if oldCells.a1 == "R" and newCells.a1 ~= "R" then c = c:gsub("Q", "") end
    if oldCells.h8 == "r" and newCells.h8 ~= "r" then c = c:gsub("k", "") end
    if oldCells.a8 == "r" and newCells.a8 ~= "r" then c = c:gsub("q", "") end
    castlingRights = c
end
local function updateTurn(cells, mine)
    if not prevCells then
        -- Если скрипт запустили с самого начала партии, белые ходят первыми.
        -- При запуске посреди партии точную очередь без истории ходов узнать нельзя.
        turn = isInitialPosition(cells) and "w" or mine
        initializeCastling(cells)
    else
        local mover = detectMover(prevCells, cells)
        if mover == "w" or mover == "b" then
            turn = opposite(mover)
        elseif mover == "both" then
            -- За время между снимками прошли оба хода; очередь вернулась
            -- к той же стороне, которая должна была ходить до них.
        end
        -- Если изменение нельзя уверенно классифицировать, сохраняем
        -- последнюю известную очередь вместо случайного переключения.
        updateCastling(prevCells, cells)
    end
    prevCells = table.clone(cells)
    return turn
end

---------------------------------------------------------------- движок: Stockfish 19 + Lichess Cloud Eval
local function timedCall(fn, timeout)
    local done, result, err = false, nil, nil
    task.spawn(function()
        local okCall, value = pcall(fn)
        if okCall then result = value else err = value end
        done = true
    end)
    local started = os.clock()
    while not done and os.clock() - started < timeout do task.wait(0.1) end
    if not done then return nil, "тайм-аут запроса" end
    if err then return nil, tostring(err) end
    return result
end

local function httpPostJson(url, body)
    local req = (syn and syn.request) or http_request or request
    if type(req) ~= "function" then
        error("эксплойтер не поддерживает HTTP POST")
    end
    local response = req({
        Url = url,
        Method = "POST",
        Headers = { ["Content-Type"] = "application/json", ["Accept"] = "application/json" },
        Body = HS:JSONEncode(body)
    })
    if not response then error("пустой HTTP-ответ") end
    local status = response.StatusCode or response.Status or 200
    if tonumber(status) and tonumber(status) >= 400 then
        error("HTTP " .. tostring(status))
    end
    local raw = response.Body or response.body
    if type(raw) ~= "string" or raw == "" then error("пустое тело ответа") end
    return HS:JSONDecode(raw)
end

local function stockfish19(f)
    local data = httpPostJson("https://chess-api.com/v1", {
        fen = f, variants = 1, depth = 18, maxThinkingTime = 100
    })
    if type(data) ~= "table" then error("Stockfish вернул неверный формат") end
    if type(data.fen) == "string" and data.fen ~= f then
        error("Stockfish вернул ответ для другой позиции")
    end
    local lines = {}
    local mv = data.lan or data.move
    if type(mv) == "string" and mv:match("^[a-h][1-8][a-h][1-8][qrbn]?$") then
        local eval = tonumber(data.eval)
        local score = data.mate and ("#" .. tostring(data.mate))
            or (eval and string.format("%+.2f", eval) or "оценка нет")
        lines[#lines + 1] = { mv = mv, sc = score, src = "Stockfish 19 d" .. tostring(data.depth or "?") }
    end
    if #lines > 0 then return lines end
    error(data.text or "Stockfish 19 не вернул ход")
end

local function lichessCloud(f)
    local raw = game:HttpGet("https://lichess.org/api/cloud-eval?fen=" .. HS:UrlEncode(f) .. "&multiPv=2")
    local res = HS:JSONDecode(raw)
    if not (res and type(res.pvs) == "table") then error("позиции нет в базе Lichess") end
    local lines = {}
    for _, pv in ipairs(res.pvs) do
        local mv = type(pv.moves) == "string" and pv.moves:match("^%S+")
        if mv and mv:match("^[a-h][1-8][a-h][1-8][qrbn]?$") then
            lines[#lines + 1] = {
                mv = mv,
                sc = pv.mate and ("#" .. tostring(pv.mate)) or string.format("%+.2f", (tonumber(pv.cp) or 0) / 100),
                src = "Lichess Cloud d" .. tostring(res.depth or "?")
            }
        end
    end
    if #lines == 0 then error("Lichess не вернул допустимый ход") end
    return lines
end

local function ask(f)
    -- Сначала актуальный Stockfish 19. Если сервис недоступен, пробуем
    -- облачную базу Lichess; ошибки одного источника не ломают весь цикл.
    local result, err = timedCall(function() return stockfish19(f) end, 22)
    if result and #result > 0 then return result end
    local fallback, err2 = timedCall(function() return lichessCloud(f) end, 12)
    if fallback and #fallback > 0 then return fallback end
    return {}, "Stockfish: " .. tostring(err or "ошибка") .. " | Lichess: " .. tostring(err2 or "ошибка")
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
local function render(lines, geo, who, errText)
    clearOv()
    local head = "Ход: " .. (who == "w" and "белые" or "чёрные") .. "  (оценка за белых)"
    if #lines == 0 then txt.Text = head .. "\n" .. tostring(errText or "движок не вернул ход"); return end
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

---------------------------------------------------------------- цикл: ждём стабильную позицию, затем считаем только её
local lastKey, stable, lastProc = "", 0, ""
local requestId = 0
local retryAfter = 0
local function currentBoardKey()
    local c = snapshot()
    if not c then return nil end
    return boardKey(c)
end

task.spawn(function()
    while alive do
        task.wait(0.05)
        local ok3, e3 = pcall(function()
            if not ON then return end
            local cells, mine, geo = snapshot()
            if not cells then
                if mine ~= "фигуры двигаются..." then
                    clearOv()
                    txt.Text = tostring(mine)
                end
                return
            end

            local key = boardKey(cells)
            if key == lastKey then
                stable = stable + 1
            else
                lastKey, stable = key, 0
                requestId = requestId + 1 -- отменяем ответы для старой позиции
            end

            -- Быстрый опрос позволяет заметить ход игрока до ответа бота.
            -- Несколько одинаковых снимков подряд дают защиту от анимации.
            if stable >= 2 and key ~= lastProc and os.clock() >= retryAfter then
                lastProc = key
                local who = updateTurn(cells, mine)
                local f = fen(cells, who)
                requestId = requestId + 1
                local myRequest = requestId
                local capturedGeo = geo
                txt.Text = "считаю позицию..."
                task.spawn(function()
                    local lines, errText = ask(f)
                    if not alive or not ON or myRequest ~= requestId or key ~= lastKey then return end
                    -- Перед показом повторно проверяем, что игра всё ещё на той же позиции.
                    local freshKey = currentBoardKey()
                    if freshKey == nil then
                        lastProc = ""
                        retryAfter = os.clock() + 1
                        return
                    end
                    if freshKey ~= key then return end
                    if #lines == 0 then
                        txt.Text = "ход не получен; повторю через пару секунд\n" .. tostring(errText)
                        lastProc = "" -- разрешаем повторить запрос для той же позиции
                        retryAfter = os.clock() + 2
                    else
                        render(lines, capturedGeo, who, errText)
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
