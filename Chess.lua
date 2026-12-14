-- Chess Duels | Delta: 3 хода (зелёный / жёлтый / фиолетовый) + Lichess/TB/Stockfish d10 + экспорт PGN
local Players, HS = game:GetService("Players"), game:GetService("HttpService")
local PG = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G
local clipFn = setclipboard or toclipboard or (Clipboard and Clipboard.set)

local ok, err = pcall(function()
if env.__CHESSHINT_STOP then pcall(env.__CHESSHINT_STOP) end
local alive, ON = true, true
local FILES = "abcdefgh"
local DEPTH = 10 -- глубину не трогаем
local geoC, geoT = nil, 0

-- картинки фигур из дампа: заглавные - белые, строчные - чёрные
local MAP = {
    ["115225807911302"] = "P", ["89764885361194"] = "N", ["80281927019132"] = "B", ["103391638779841"] = "R",
    ["118620401880741"] = "Q", ["115164967554779"] = "K",
    ["70452849677091"] = "p", ["136899428984320"] = "n", ["101214090182304"] = "b", ["110879867494108"] = "r",
    ["94821738771746"] = "q", ["139566358250123"] = "k" }

local MOVE_COLORS = {
    Color3.fromRGB(60, 200, 90),   -- 1: зелёный (лучший)
    Color3.fromRGB(240, 200, 60),  -- 2: жёлтый (хуже лучшего)
    Color3.fromRGB(175, 95, 245),  -- 3: фиолетовый (ещё вариант / неточность)
}
local MOVE_HEX = { "#5CE07A", "#F5D042", "#C585FF" }

local function findPath(root, names)
    local cur = root
    for _, n in ipairs(names) do
        cur = cur and cur:FindFirstChild(n)
    end
    return cur
end

---------------------------------------------------------------- чтение доски
local function snapshot()
    local b = findPath(PG, { "ChessUI", "Screen", "Root", "Board" })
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

-- Очередность хода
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
        end
    end
    prevCells = table.clone(cells)
    return turn
end

---------------------------------------------------------------- экспорт PGN из MoveList
local function readPlayerBar(root, barName)
    local frame = findPath(root, { barName, "Info", "Frame" })
    if not frame then return "?", nil end
    local nameLbl = frame:FindFirstChild("Name")
    local detLbl = frame:FindFirstChild("Detail")
    local name = (nameLbl and nameLbl:IsA("TextLabel") and nameLbl.Text ~= "") and nameLbl.Text or "?"
    name = name:gsub('"', "'"):gsub("[\r\n]+", " ")
    local elo = (detLbl and detLbl:IsA("TextLabel")) and detLbl.Text:match("%d+") or nil
    return name, elo
end

local function isBottomWhite(root)
    if geoC and geoC.ry and geoC.ry["1"] and geoC.ry["8"] then
        return geoC.ry["1"] > geoC.ry["8"]
    end
    local sq = findPath(root, { "Board", "Squares" })
    if sq then
        local y1, y8
        for _, c in ipairs(sq:GetChildren()) do
            local r = c:FindFirstChild("Rank")
            if r and r:IsA("TextLabel") then
                if r.Text == "1" then y1 = c.AbsolutePosition.Y
                elseif r.Text == "8" then y8 = c.AbsolutePosition.Y end
            end
        end
        if y1 and y8 then return y1 > y8 end
    end
    return true
end

local function buildPGN()
    local root = findPath(PG, { "ChessUI", "Screen", "Root" })
    local ml = findPath(root, { "Panel", "Game", "MoveList" })
    if not ml then return nil, "Нет списка" end

    local plys = {}
    for _, d in ipairs(ml:GetDescendants()) do
        local num = d.Name:match("^Ply(%d+)$")
        if num and (not d:IsA("GuiObject") or d.Visible) then
            local n = tonumber(num)
            if not plys[n] then plys[n] = d end
        end
    end

    local nums = {}
    for n in pairs(plys) do nums[#nums + 1] = n end
    table.sort(nums)
    if #nums == 0 then return nil, "Нет ходов" end

    local moves = {}
    for _, n in ipairs(nums) do
        local plyObj = plys[n]
        local txtObj, raw = nil, nil
        for _, c in ipairs(plyObj:GetChildren()) do
            if (c:IsA("TextLabel") or c:IsA("TextButton")) and c.Visible then
                local s = tostring(c.Text or ""):gsub("^%s+", ""):gsub("%s+$", "")
                if s ~= "" then txtObj, raw = c, s; break end
            end
        end
        if raw then
            local prefix, promo = "", nil
            local txtOrd = txtObj and txtObj.LayoutOrder or 2
            for _, c in ipairs(plyObj:GetChildren()) do
                if (c:IsA("ImageLabel") or c:IsA("ImageButton")) and c.Visible then
                    local id = tostring(c.Image or ""):match("%d+$")
                    local piece = id and MAP[id]
                    if piece then
                        local up = piece:upper()
                        if up ~= "P" then
                            if c.LayoutOrder < txtOrd then
                                prefix = up
                            elseif c.LayoutOrder > txtOrd then
                                promo = up
                            end
                        end
                    end
                end
            end
            if prefix ~= "" and not raw:match("^[KQRBN]") and not raw:match("^O%-O") then
                raw = prefix .. raw
            end
            if promo and not raw:find("=[QRBN]") then
                local base, suf = raw:match("^(.-)([+#]?)$")
                if base:sub(-1) == "=" then
                    raw = base .. promo .. suf
                else
                    raw = base .. "=" .. promo .. suf
                end
            end
            moves[#moves + 1] = raw
        end
    end

    if #moves == 0 then return nil, "Нет ходов" end

    local topName, topElo = readPlayerBar(root, "TopBar")
    local botName, botElo = readPlayerBar(root, "BottomBar")
    local botW = isBottomWhite(root)
    local wName, wElo = botW and botName or topName, botW and botElo or topElo
    local bName, bElo = botW and topName or botName, botW and topElo or botElo

    local result = "*"
    if moves[#moves]:sub(-1) == "#" then
        result = (#moves % 2 == 1) and "1-0" or "0-1"
    end

    local okDate, dateStr = pcall(os.date, "%Y.%m.%d")
    local headers = {
        '[Event "Chess Duels"]',
        '[Site "Roblox"]',
        '[Date "' .. (okDate and dateStr or "????.??.??") .. '"]',
        '[White "' .. wName .. '"]',
        '[Black "' .. bName .. '"]',
    }
    if wElo then headers[#headers + 1] = '[WhiteElo "' .. wElo .. '"]' end
    if bElo then headers[#headers + 1] = '[BlackElo "' .. bElo .. '"]' end
    headers[#headers + 1] = '[Result "' .. result .. '"]'

    local body = {}
    for i = 1, #moves, 2 do
        local num = math.floor((i + 1) / 2)
        if moves[i + 1] then
            body[#body + 1] = string.format("%d. %s %s", num, moves[i], moves[i + 1])
        else
            body[#body + 1] = string.format("%d. %s", num, moves[i])
        end
    end

    return table.concat(headers, "\n") .. "\n\n" .. table.concat(body, " ") .. " " .. result, #moves
end

---------------------------------------------------------------- локальный подбор 2-го и 3-го ходов (для stockfish.online)
local P2N = { P = 1, N = 2, B = 3, R = 4, Q = 5, K = 6, p = -1, n = -2, b = -3, r = -4, q = -5, k = -6 }
local PVAL = { 100, 320, 330, 500, 900, 20000 }
local KNIGHT_D = { {1,2},{2,1},{-1,2},{-2,1},{1,-2},{2,-1},{-1,-2},{-2,-1} }
local KING_D = { {1,0},{-1,0},{0,1},{0,-1},{1,1},{1,-1},{-1,1},{-1,-1} }
local ORTHO_D = { {1,0},{-1,0},{0,1},{0,-1} }
local DIAG_D = { {1,1},{1,-1},{-1,1},{-1,-1} }

local function sqToStr(sq)
    local f = (sq - 1) % 8 + 1
    local r = math.floor((sq - 1) / 8) + 1
    return FILES:sub(f, f) .. tostring(r)
end

local function cellsToBoard(cells)
    local bd = table.create(64, 0)
    for sqName, ch in pairs(cells) do
        local f = FILES:find(sqName:sub(1, 1), 1, true)
        local r = tonumber(sqName:sub(2, 2))
        local code = P2N[ch]
        if f and r and code then
            bd[(r - 1) * 8 + f] = code
        end
    end
    return bd
end

local function isAttacked(bd, sq, byWhite)
    local f = (sq - 1) % 8 + 1
    local r = math.floor((sq - 1) / 8) + 1
    local s = byWhite and 1 or -1

    local pr = byWhite and (r - 1) or (r + 1)
    if pr >= 1 and pr <= 8 then
        if f > 1 and bd[(pr - 1) * 8 + (f - 1)] == s then return true end
        if f < 8 and bd[(pr - 1) * 8 + (f + 1)] == s then return true end
    end
    local kn = 2 * s
    for i = 1, 8 do
        local nf, nr = f + KNIGHT_D[i][1], r + KNIGHT_D[i][2]
        if nf >= 1 and nf <= 8 and nr >= 1 and nr <= 8 and bd[(nr - 1) * 8 + nf] == kn then return true end
    end
    local kg = 6 * s
    for i = 1, 8 do
        local nf, nr = f + KING_D[i][1], r + KING_D[i][2]
        if nf >= 1 and nf <= 8 and nr >= 1 and nr <= 8 and bd[(nr - 1) * 8 + nf] == kg then return true end
    end
    local rk, qn = 4 * s, 5 * s
    for i = 1, 4 do
        local df, dr = ORTHO_D[i][1], ORTHO_D[i][2]
        local nf, nr = f + df, r + dr
        while nf >= 1 and nf <= 8 and nr >= 1 and nr <= 8 do
            local p = bd[(nr - 1) * 8 + nf]
            if p ~= 0 then
                if p == rk or p == qn then return true end
                break
            end
            nf = nf + df; nr = nr + dr
        end
    end
    local bs = 3 * s
    for i = 1, 4 do
        local df, dr = DIAG_D[i][1], DIAG_D[i][2]
        local nf, nr = f + df, r + dr
        while nf >= 1 and nf <= 8 and nr >= 1 and nr <= 8 do
            local p = bd[(nr - 1) * 8 + nf]
            if p ~= 0 then
                if p == bs or p == qn then return true end
                break
            end
            nf = nf + df; nr = nr + dr
        end
    end
    return false
end

local function findKing(bd, isWhite)
    local target = isWhite and 6 or -6
    for sq = 1, 64 do
        if bd[sq] == target then return sq end
    end
    return nil
end

local function genPseudo(bd, isWhite, capOnly, allowCastle)
    local moves = {}
    local s = isWhite and 1 or -1
    for sq = 1, 64 do
        local p = bd[sq]
        if (isWhite and p > 0) or ((not isWhite) and p < 0) then
            local pt = math.abs(p)
            local f = (sq - 1) % 8 + 1
            local r = math.floor((sq - 1) / 8) + 1
            if pt == 1 then
                local dir = isWhite and 1 or -1
                local nr = r + dir
                local promoRank = isWhite and 8 or 1
                if nr >= 1 and nr <= 8 then
                    local tsq = (nr - 1) * 8 + f
                    if bd[tsq] == 0 and (not capOnly or nr == promoRank) then
                        moves[#moves + 1] = { from = sq, to = tsq, promo = (nr == promoRank) and (5 * s) or nil, ord = (nr == promoRank) and 850 or 0 }
                        if not capOnly and r == (isWhite and 2 or 7) then
                            local tsq2 = (r + 2 * dir - 1) * 8 + f
                            if bd[tsq2] == 0 then
                                moves[#moves + 1] = { from = sq, to = tsq2, ord = 5 }
                            end
                        end
                    end
                    for _, df in ipairs({ -1, 1 }) do
                        local nf = f + df
                        if nf >= 1 and nf <= 8 then
                            local csq = (nr - 1) * 8 + nf
                            local tgt = bd[csq]
                            if (isWhite and tgt < 0) or ((not isWhite) and tgt > 0) then
                                moves[#moves + 1] = { from = sq, to = csq, promo = (nr == promoRank) and (5 * s) or nil, ord = PVAL[math.abs(tgt)] * 10 - 100 }
                            end
                        end
                    end
                end
            elseif pt == 2 then
                for i = 1, 8 do
                    local nf, nr = f + KNIGHT_D[i][1], r + KNIGHT_D[i][2]
                    if nf >= 1 and nf <= 8 and nr >= 1 and nr <= 8 then
                        local tsq = (nr - 1) * 8 + nf
                        local tgt = bd[tsq]
                        if tgt == 0 then
                            if not capOnly then moves[#moves + 1] = { from = sq, to = tsq, ord = 2 } end
                        elseif (isWhite and tgt < 0) or ((not isWhite) and tgt > 0) then
                            moves[#moves + 1] = { from = sq, to = tsq, ord = PVAL[math.abs(tgt)] * 10 - 320 }
                        end
                    end
                end
            elseif pt == 6 then
                for i = 1, 8 do
                    local nf, nr = f + KING_D[i][1], r + KING_D[i][2]
                    if nf >= 1 and nf <= 8 and nr >= 1 and nr <= 8 then
                        local tsq = (nr - 1) * 8 + nf
                        local tgt = bd[tsq]
                        if tgt == 0 then
                            if not capOnly then moves[#moves + 1] = { from = sq, to = tsq, ord = 0 } end
                        elseif (isWhite and tgt < 0) or ((not isWhite) and tgt > 0) then
                            moves[#moves + 1] = { from = sq, to = tsq, ord = PVAL[math.abs(tgt)] * 10 - 600 }
                        end
                    end
                end
                if allowCastle and not capOnly then
                    if isWhite and sq == 5 and not isAttacked(bd, 5, false) then
                        if bd[8] == 4 and bd[6] == 0 and bd[7] == 0 and not isAttacked(bd, 6, false) and not isAttacked(bd, 7, false) then
                            moves[#moves + 1] = { from = 5, to = 7, castle = 1, ord = 35 }
                        end
                        if bd[1] == 4 and bd[2] == 0 and bd[3] == 0 and bd[4] == 0 and not isAttacked(bd, 4, false) and not isAttacked(bd, 3, false) then
                            moves[#moves + 1] = { from = 5, to = 3, castle = 2, ord = 30 }
                        end
                    elseif (not isWhite) and sq == 61 and not isAttacked(bd, 61, true) then
                        if bd[64] == -4 and bd[62] == 0 and bd[63] == 0 and not isAttacked(bd, 62, true) and not isAttacked(bd, 63, true) then
                            moves[#moves + 1] = { from = 61, to = 63, castle = 3, ord = 35 }
                        end
                        if bd[57] == -4 and bd[58] == 0 and bd[59] == 0 and bd[60] == 0 and not isAttacked(bd, 60, true) and not isAttacked(bd, 59, true) then
                            moves[#moves + 1] = { from = 61, to = 59, castle = 4, ord = 30 }
                        end
                    end
                end
            else
                local dirs = (pt == 3) and DIAG_D or ((pt == 4) and ORTHO_D or KING_D)
                for i = 1, #dirs do
                    local df, dr = dirs[i][1], dirs[i][2]
                    local nf, nr = f + df, r + dr
                    while nf >= 1 and nf <= 8 and nr >= 1 and nr <= 8 do
                        local tsq = (nr - 1) * 8 + nf
                        local tgt = bd[tsq]
                        if tgt == 0 then
                            if not capOnly then moves[#moves + 1] = { from = sq, to = tsq, ord = 1 } end
                        else
                            if (isWhite and tgt < 0) or ((not isWhite) and tgt > 0) then
                                moves[#moves + 1] = { from = sq, to = tsq, ord = PVAL[math.abs(tgt)] * 10 - PVAL[pt] }
                            end
                            break
                        end
                        nf = nf + df; nr = nr + dr
                    end
                end
            end
        end
    end
    return moves
end

local function doMove(bd, m)
    local moved, cap = bd[m.from], bd[m.to]
    bd[m.from] = 0
    bd[m.to] = m.promo or moved
    if m.castle == 1 then bd[6] = bd[8]; bd[8] = 0
    elseif m.castle == 2 then bd[4] = bd[1]; bd[1] = 0
    elseif m.castle == 3 then bd[62] = bd[64]; bd[64] = 0
    elseif m.castle == 4 then bd[60] = bd[57]; bd[57] = 0 end
    return moved, cap
end

local function undoMove(bd, m, moved, cap)
    bd[m.from] = moved
    bd[m.to] = cap
    if m.castle == 1 then bd[8] = bd[6]; bd[6] = 0
    elseif m.castle == 2 then bd[1] = bd[4]; bd[4] = 0
    elseif m.castle == 3 then bd[64] = bd[62]; bd[62] = 0
    elseif m.castle == 4 then bd[57] = bd[60]; bd[60] = 0 end
end

local function evalStatic(bd)
    local score, nonPawns = 0, 0
    for sq = 1, 64 do
        local p = bd[sq]
        if p ~= 0 then
            local pt = math.abs(p)
                    
