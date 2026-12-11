--[[
    Chess Duels — chess_hint (clean rewrite)
    Движок: Lichess cloud-eval, fallback — stockfish.online
    Вывод: до 2 лучших ходов + подсветка клеток
]]

local Players     = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local LocalPlayer = Players.LocalPlayer
local PlayerGui   = LocalPlayer:WaitForChild("PlayerGui")
local env         = (getgenv and getgenv()) or _G

-- ---------------------------------------------------------------
--  Стоп предыдущего экземпляра
-- ---------------------------------------------------------------
if type(env.__CHESSHINT_STOP) == "function" then
    pcall(env.__CHESSHINT_STOP)
end

local alive       = true
local enabled     = true
local forcedTurn  = nil   -- nil | "w" | "b"

local FILES = "abcdefgh"

local PIECE_IDS = {
    ["115225807911302"] = "P", ["89764885361194"]  = "N",
    ["80281927019132"]  = "B", ["103391638779841"] = "R",
    ["118620401880741"] = "Q", ["115164967554779"] = "K",
    ["70452849677091"]  = "p", ["136899428984320"] = "n",
    ["101214090182304"] = "b", ["110879867494108"] = "r",
    ["94821738771746"]  = "q", ["139566358250123"] = "k",
}

-- ===============================================================
--  HTTP (game:HttpGet + обёртки экзекуторов)
-- ===============================================================

local function httpGet(url)
    local ok, r

    if game.HttpGet then
        ok, r = pcall(function() return game:HttpGet(url) end)
        if ok and r and r ~= "" then return r end
    end

    ok, r = pcall(function() return syn.request({ Url = url, Method = "GET" }).Body end)
    if ok and r and r ~= "" then return r end

    ok, r = pcall(function() return http_request({ Url = url, Method = "GET" }).Body end)
    if ok and r and r ~= "" then return r end

    ok, r = pcall(function() return request({ Url = url, Method = "GET" }).Body end)
    if ok and r and r ~= "" then return r end

    return nil
end

-- ===============================================================
--  Поиск и чтение доски
-- ===============================================================

local function findBoard()
    -- ищем любую GuiObject с именем Board, у которой есть Squares и Pieces
    for _, d in ipairs(PlayerGui:GetDescendants()) do
        if d:IsA("GuiObject") and d.Name == "Board" then
            local sq  = d:FindFirstChild("Squares")
            local pcs = d:FindFirstChild("Pieces")
            if sq and pcs and sq:IsA("GuiObject") and pcs:IsA("GuiObject") then
                return d
            end
        end
    end
    return nil
end

local function readBoard()
    local board = findBoard()
    if not board then return nil, "no-board" end

    local squares = board:FindFirstChild("Squares")
    local pieces  = board:FindFirstChild("Pieces")
    if not squares or not pieces then return nil, "no-parts" end

    local fileX, rankY = {}, {}
    local cellSize = 44

    for _, cell in ipairs(squares:GetChildren()) do
        if cell:IsA("GuiObject") then
            local rLbl = cell:FindFirstChild("Rank")
            local fLbl = cell:FindFirstChild("File")
            if rLbl and rLbl:IsA("TextLabel") then
                rankY[rLbl.Text] = cell.AbsolutePosition.Y
                if cell.AbsoluteSize.X > 0 then cellSize = cell.AbsoluteSize.X end
            end
            if fLbl and fLbl:IsA("TextLabel") then
                fileX[fLbl.Text] = cell.AbsolutePosition.X
            end
        end
    end

    for i = 1, 8 do
        if not fileX[FILES:sub(i, i)] then return nil, "labels-missing" end
    end
    for r = 1, 8 do
        if not rankY[tostring(r)] then return nil, "labels-missing" end
    end

    local cellMap  = {}
    local badId    = nil
    local tol      = cellSize * 0.4

    for _, p in ipairs(pieces:GetChildren()) do
        if p:IsA("ImageLabel") and p.Visible then
            local id = p.Image:match("(%d+)$")
            local ch = id and PIECE_IDS[id]
            if not ch then
                badId = id or "?"
            else
                local px, py = p.AbsolutePosition.X, p.AbsolutePosition.Y
                local bf, bfd, br, brd
                for f, x in pairs(fileX) do
                    local d = math.abs(x - px)
                    if not bfd or d < bfd then bf, bfd = f, d end
                end
                for r, y in pairs(rankY) do
                    local d = math.abs(y - py)
                    if not brd or d < brd then br, brd = r, d end
                end
                if bfd > tol or brd > tol then return nil, "pieces-moving" end
                cellMap[bf .. br] = ch
            end
        end
    end

    if badId then return nil, "unknown-piece:" .. tostring(badId) end

    local myColor = (rankY["1"] > rankY["8"]) and "w" or "b"
    return cellMap, myColor, { fileX = fileX, rankY = rankY, cellSize = cellSize }, board
end

-- ===============================================================
--  FEN
-- ===============================================================

local function placementOf(cells)
    local rows = {}
    for r = 8, 1, -1 do
        local row, empty = "", 0
        for i = 1, 8 do
            local ch = cells[FILES:sub(i, i) .. r]
            if ch then
                if empty > 0 then row = row .. empty; empty = 0 end
                row = row .. ch
            else
                empty = empty + 1
            end
        end
        if empty > 0 then row = row .. empty end
        rows[#rows + 1] = row
    end
    return table.concat(rows, "/")
end

local START_PLACEMENT = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"

local function fenFrom(cells, turn)
    local castling = ""
    if cells["e1"] == "K" then
        if cells["h1"] == "R" then castling = castling .. "K" end
        if cells["a1"] == "R" then castling = castling .. "Q" end
    end
    if cells["e8"] == "k" then
        if cells["h8"] == "r" then castling = castling .. "k" end
        if cells["a8"] == "r" then castling = castling .. "q" end
    end
    if castling == "" then castling = "-" end
    return placementOf(cells) .. " " .. turn .. " " .. castling .. " - 0 1"
end

-- ===============================================================
--  Определение очереди хода
-- ===============================================================

local prevCells   = nil
local currentTurn = nil

local function colorOf(ch)
    if not ch then return nil end
    if ch:match("^%u") then return "w" else return "b" end
end

local function updateTurn(cells, myColor, board)
    if forcedTurn then return forcedTurn end

    -- сильный сигнал: у игрока выбрана фигура (показывается ConfirmHint)
    local isSelecting = false
    if board then
        local h = board:FindFirstChild("ConfirmHint")
        if h and h:IsA("TextLabel") and h.Visible
           and h.Text and h.Text ~= "" then
            isSelecting = true
        end
    end

    if not prevCells then
        if placementOf(cells) == START_PLACEMENT then
            currentTurn = "w"
        else
            currentTurn = myColor
        end
    else
        local removed = { w = 0, b = 0 }
        local added   = { w = 0, b = 0 }
        for r = 1, 8 do
            for i = 1, 8 do
                local sq = FILES:sub(i, i) .. r
                local oldP, newP = prevCells[sq], cells[sq]
                if oldP ~= newP then
                    local oc, nc = colorOf(oldP), colorOf(newP)
                    if oc then removed[oc] = removed[oc] + 1 end
                    if nc then added[nc] = added[nc] + 1 end
                end
            end
        end
        local wMoved = removed.w > 0 or added.w > 0
        local bMoved = removed.b > 0 or added.b > 0
        if wMoved and not bMoved then
            currentTurn = "b"
        elseif bMoved and not wMoved then
            currentTurn = "w"
        elseif isSelecting then
            currentTurn = myColor
        end
        -- оба сдвинулись / ни один — оставляем как было
    end

    prevCells = {}
    for k, v in pairs(cells) do prevCells[k] = v end
    return currentTurn
end

-- ===============================================================
--  Движок
-- ===============================================================

local function queryLichess(fen)
    local url = "https://lichess.org/api/cloud-eval?fen="
        .. HttpService:UrlEncode(fen) .. "&multiPv=2"
    local body = httpGet(url)
    if not body or body == "" then return nil end

    local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
    if not ok or type(data) ~= "table" or not data.pvs then return nil end

    local out = {}
    for _, pv in ipairs(data.pvs) do
        local mv = tostring(pv.moves or ""):match("^(%S+)")
        if mv then
            local score
            if pv.mate then
                score = "#" .. tostring(pv.mate)
            else
                score = string.format("%+.2f", (pv.cp or 0) / 100)
            end
            out[#out + 1] = {
                move   = mv,
                score  = score,
                source = "lichess d" .. tostring(data.depth or "?"),
            }
        end
    end
    if #out == 0 then return nil end
    return out
end

local function queryStockfish(fen)
    local url = "https://stockfish.online/api/s/v2.php?fen="
        .. HttpService:UrlEncode(fen) .. "&depth=12"
    local body = httpGet(url)
    if not body or body == "" then return nil end

    local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
    if not ok or type(data) ~= "table" or not data.success then return nil end

    local mv = tostring(data.bestmove or ""):match("bestmove%s+(%S+)")
    if not mv then return nil end

    local score
    if data.mate then
        score = "#" .. tostring(data.mate)
    else
        score = string.format("%+.2f", tonumber(data.evaluation) or 0)
    end
    return { { move = mv, score = score, source = "stockfish.online" } }
end

local function getHints(fen)
    local lichess = queryLichess(fen)
    if lichess and #lichess > 0 then return lichess end
    return queryStockfish(fen) or {}
end

-- ===============================================================
--  UI
-- ===============================================================

local function mk(class, props, parent)
    local inst = Instance.new(class)
    for k, v in pairs(props) do inst[k] = v end
    inst.Parent = parent
    return inst
end

local screenGui = mk("ScreenGui", {
    Name = "ChessHintFast",
    ResetOnSpawn = false,
    DisplayOrder = 999,
    IgnoreGuiInset = true,
}, PlayerGui)

local overlay = mk("Frame", {
    Size = UDim2.fromScale(1, 1),
    BackgroundTransparency = 1,
    Active = false,
    ZIndex = 5,
}, screenGui)

local panel = mk("Frame", {
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.new(0.5, 0, 0, 6),
    Size = UDim2.fromOffset(300, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundColor3 = Color3.fromRGB(24, 26, 34),
    BackgroundTransparency = 0.05,
    BorderSizePixel = 0,
    ZIndex = 10,
}, screenGui)
mk("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
mk("UIStroke", { Color = Color3.fromRGB(60, 65, 80), Thickness = 1 }, panel)
mk("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, panel)
mk("UIPadding", {
    PaddingLeft   = UDim.new(0, 8),
    PaddingRight  = UDim.new(0, 8),
    PaddingTop    = UDim.new(0, 6),
    PaddingBottom = UDim.new(0, 6),
}, panel)

local btnRow = mk("Frame", {
    Size = UDim2.new(1, 0, 0, 26),
    BackgroundTransparency = 1,
    LayoutOrder = 1,
}, panel)

local toggleBtn = mk("TextButton", {
    Size = UDim2.new(0.58, -2, 1, 0),
    BackgroundColor3 = Color3.fromRGB(40, 140, 70),
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 12,
    Text = "Подсказки: ВКЛ",
    AutoButtonColor = false,
}, btnRow)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, toggleBtn)

local flipBtn = mk("TextButton", {
    Size = UDim2.new(0.42, -2, 1, 0),
    Position = UDim2.new(0.58, 2, 0, 0),
    BackgroundColor3 = Color3.fromRGB(60, 90, 150),
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 11,
    Text = "Ход: авто",
    AutoButtonColor = false,
}, btnRow)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, flipBtn)

local statusLabel = mk("TextLabel", {
    Size = UDim2.new(1, 0, 0, 0),
    AutomaticSize = Enum.AutomaticSize.Y,
    BackgroundTransparency = 1,
    TextColor3 = Color3.fromRGB(220, 230, 245),
    Font = Enum.Font.Gotham,
    TextSize = 13,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top,
    LayoutOrder = 2,
    Text = "Инициализация…",
}, panel)

-- перетаскивание панели за statusLabel
do
    local dragging, startPos, startPanelPos
    statusLabel.Active = true
    statusLabel.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch
        or input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true
            startPos = input.Position
            startPanelPos = panel.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    statusLabel.InputChanged:Connect(function(input)
        if not dragging then return end
        if input.UserInputType ~= Enum.UserInputType.Touch
        and input.UserInputType ~= Enum.UserInputType.MouseMovement then return end
        local delta = input.Position - startPos
        panel.Position = UDim2.new(
            startPanelPos.X.Scale, startPanelPos.X.Offset + delta.X,
            startPanelPos.Y.Scale, startPanelPos.Y.Offset + delta.Y
        )
    end)
end

local function clearOverlay()
    for _, c in ipairs(overlay:GetChildren()) do c:Destroy() end
end

local function drawHighlight(sq, geo, color, alpha, stroked)
    local file, rank = sq:sub(1, 1), sq:sub(2, 2)
    local x, y = geo.fileX[file], geo.rankY[rank]
    if not x or not y then return end
    local abs = overlay.AbsolutePosition
    local frame = mk("Frame", {
        Position = UDim2.fromOffset(x - abs.X, y - abs.Y),
        Size = UDim2.fromOffset(geo.cellSize, geo.cellSize),
        BackgroundColor3 = color,
        BackgroundTransparency = alpha,
        BorderSizePixel = 0,
        ZIndex = 6,
    }, overlay)
    if stroked then
        mk("UIStroke", { Color = color, Thickness = 2 }, frame)
    end
end

local function renderHints(hints, geo, turn)
    clearOverlay()
    if #hints == 0 then
        statusLabel.Text = "Ход " .. (turn == "w" and "белых" or "чёрных")
            .. "\nнет ответа движка"
        return
    end

    local lines = { "Ход " .. (turn == "w" and "белых" or "чёрных") .. " (оценка для белых)" }
    for i, h in ipairs(hints) do
        local from, to = h.move:sub(1, 2), h.move:sub(3, 4)
        lines[#lines + 1] = string.format("%d) %s→%s   %s", i, from, to, h.score)
        local col = (i == 1) and Color3.fromRGB(70, 220, 100) or Color3.fromRGB(255, 200, 60)
        drawHighlight(from, geo, col, 0.65, true)
        drawHighlight(to,   geo, col, 0.40, false)
    end
    lines[#lines + 1] = hints[1].source
    statusLabel.Text = table.concat(lines, "\n")
end

-- ===============================================================
--  Кнопки
-- ===============================================================

local lastProcessedHash = ""
local retryAt           = 0

toggleBtn.MouseButton1Click:Connect(function()
    enabled = not enabled
    toggleBtn.Text = "Подсказки: " .. (enabled and "ВКЛ" or "ВЫКЛ")
    toggleBtn.BackgroundColor3 = enabled
        and Color3.fromRGB(40, 140, 70)
        or Color3.fromRGB(150, 50, 50)
    if not enabled then
        clearOverlay()
        statusLabel.Text = "Выключено"
        lastProcessedHash = ""
    else
        lastProcessedHash = ""
        retryAt = 0
        statusLabel.Text = "Считаю…"
    end
end)

flipBtn.MouseButton1Click:Connect(function()
    if forcedTurn == nil then forcedTurn = "w"
    elseif forcedTurn == "w" then forcedTurn = "b"
    else forcedTurn = nil end
    flipBtn.Text = "Ход: "
        .. (forcedTurn == "w" and "бел" or forcedTurn == "b" and "чёр" or "авто")
    lastProcessedHash = ""
    retryAt = 0
end)

-- ===============================================================
--  Основной цикл
-- ===============================================================

local lastHash     = ""
local stableCount  = 0
local requestToken = 0

task.spawn(function()
    while alive do
        task.wait(0.08)

        if enabled then
            local ok, err = pcall(function()
                local cells, myColor, geo, board = readBoard()
                if not cells then
                    if err ~= "pieces-moving" then
                        clearOverlay()
                        statusLabel.Text = "Ожидание доски…"
                    end
                    return
                end

                local hash = placementOf(cells)
                if hash == lastHash then
                    stableCount = stableCount + 1
                else
                    lastHash    = hash
                    stableCount = 0
                    requestToken = requestToken + 1  -- инвалидируем старый запрос
                end

                if stableCount >= 1
                   and hash ~= lastProcessedHash
                   and tick() >= retryAt then
                    lastProcessedHash = hash

                    local turnNow = updateTurn(cells, myColor, board)
                    local fenStr  = fenFrom(cells, turnNow)

                    requestToken = requestToken + 1
                    local myToken = requestToken

                    statusLabel.Text = "Анализ…"

                    task.spawn(function()
                        local hints = getHints(fenStr)

                        if not alive or not enabled            then return end
                        if myToken ~= requestToken            then return end
                        if hash ~= lastHash                    then return end

                        local freshCells, _, freshGeo = readBoard()
                        if not freshCells
                           or placementOf(freshCells) ~= hash
                        then
                            return
                        end

                        if #hints == 0 then
                            statusLabel.Text = "Нет ответа движка\nповтор через 2 с"
                            lastProcessedHash = ""
                            retryAt = tick() + 2
                            return
                        end

                        renderHints(hints, freshGeo or geo, turnNow)
                    end)
                end
            end)

            if not ok and alive and statusLabel and statusLabel.Parent then
                statusLabel.Text = "Ошибка: " .. tostring(err):sub(1, 100)
            end
        end
    end
end)

env.__CHESSHINT_STOP = function()
    alive = false
    pcall(function() screenGui:Destroy() end)
end
