-- Chess Duels | Delta: 3 хода + Lichess/TB/Stockfish d10 + экспорт PGN + вечный кэш
local Players, HS = game:GetService("Players"), game:GetService("HttpService")
local PG = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G
local clipFn = setclipboard or toclipboard or (Clipboard and Clipboard.set)

local ok, err = pcall(function()
if env.__CHESSHINT_STOP then pcall(env.__CHESSHINT_STOP) end
local alive, ON = true, true
local FILES = "abcdefgh"
local DEPTH = 10
local geoC, geoT = nil, 0

local MAP = {
    ["115225807911302"] = "P", ["89764885361194"] = "N", ["80281927019132"] = "B", ["103391638779841"] = "R",
    ["118620401880741"] = "Q", ["115164967554779"] = "K",
    ["70452849677091"] = "p", ["136899428984320"] = "n", ["101214090182304"] = "b", ["110879867494108"] = "r",
    ["94821738771746"] = "q", ["139566358250123"] = "k" }

local MOVE_COLORS = {
    Color3.fromRGB(60, 200, 90),   -- 1: зелёный (лучший)
    Color3.fromRGB(240, 200, 60),  -- 2: жёлтый
    Color3.fromRGB(175, 95, 245),  -- 3: фиолетовый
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

---------------------------------------------------------------- локальный подбор 2-го и 3-го ходов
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
        if f and r and code then bd[(r - 1) * 8 + f] = code end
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
                            if bd[tsq2] == 0 then moves[#moves + 1] = { from = sq, to = tsq2, ord = 5 } end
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
            if pt >= 2 and pt <= 5 then nonPawns = nonPawns + 1 end
        end
    end
    local endgame = (nonPawns <= 6)
    for sq = 1, 64 do
        local p = bd[sq]
        if p ~= 0 then
            local pt = math.abs(p)
            local s = (p > 0) and 1 or -1
            local f = (sq - 1) % 8 + 1
            local r = math.floor((sq - 1) / 8) + 1
            local rr = (p > 0) and r or (9 - r)
            local cf = 3.5 - math.abs(f - 4.5)
            local cr = 3.5 - math.abs(r - 4.5)
            local bonus = 0
            if pt == 1 then
                bonus = (rr - 2) * 8 + cf * 5
                if rr >= 6 then bonus = bonus + (rr - 5) * 20 end
            elseif pt == 2 then
                bonus = (cf + cr) * 8 - ((f == 1 or f == 8) and 15 or 0)
            elseif pt == 3 then
                bonus = (cf + cr) * 5 + (rr == 1 and -10 or 5)
            elseif pt == 4 then
                bonus = (rr == 7 and 22 or 0) + cf * 4
            elseif pt == 5 then
                bonus = (cf + cr) * 3
            elseif pt == 6 then
                if endgame then
                    bonus = (cf + cr) * 10
                else
                    bonus = (rr == 1 and 18 or -15) + ((f == 7 or f == 2 or f == 3) and 14 or 0) - cf * 6
                end
            end
            score = score + s * (PVAL[pt] + bonus)
        end
    end
    return score
end

local function qualityTag(lossCp)
    if lossCp <= 25 then return "отличный"
    elseif lossCp <= 75 then return "хороший"
    elseif lossCp <= 165 then return "неточность"
    else return "слабее" end
end

local function evalToCp(line)
    if line.cp then return line.cp end
    if line.mate then
        local m = tonumber(line.mate)
        if m then return (m > 0) and (10000 - m * 10) or (-10000 - m * 10) end
    end
    return nil
end

local function labelLines(lines, who)
    if #lines == 0 then return lines end
    local bestCp = evalToCp(lines[1])
    for i, l in ipairs(lines) do
        if i == 1 then
            if not l.tag then l.tag = "лучший" end
        elseif not l.tag and bestCp then
            local cp = evalToCp(l)
            if cp then
                local loss = (who == "w") and (bestCp - cp) or (cp - bestCp)
                l.tag = qualityTag(math.max(0, loss))
            end
        end
    end
    return lines
end

local function fillAltMoves(lines, cells, who)
    if not cells or #lines == 0 or #lines >= 3 then return lines end
    local bd = cellsToBoard(cells)
    local isWhite = (who == "w")
    if not findKing(bd, isWhite) then return lines end

    local nodes = 0
    local function qsearch(whiteTurn, alpha, beta, qd)
        nodes = nodes + 1
        local stand = evalStatic(bd)
        if not whiteTurn then stand = -stand end
        if stand >= beta then return beta end
        if stand > alpha then alpha = stand end
        if qd <= 0 or nodes > 14000 then return alpha end

        local caps = genPseudo(bd, whiteTurn, true, false)
        table.sort(caps, function(a, b) return a.ord > b.ord end)
        for i = 1, #caps do
            local m = caps[i]
            local moved, cap = doMove(bd, m)
            local ksq = findKing(bd, whiteTurn)
            if ksq and not isAttacked(bd, ksq, not whiteTurn) then
                local sc = -qsearch(not whiteTurn, -beta, -alpha, qd - 1)
                undoMove(bd, m, moved, cap)
                if sc >= beta then return beta end
                if sc > alpha then alpha = sc end
            else
                undoMove(bd, m, moved, cap)
            end
        end
        return alpha
    end

    local function alphabeta(whiteTurn, d, alpha, beta)
        if d <= 0 or nodes > 14000 then return qsearch(whiteTurn, alpha, beta, 3) end
        local mvs = genPseudo(bd, whiteTurn, false, false)
        table.sort(mvs, function(a, b) return a.ord > b.ord end)
        local legal = 0
        for i = 1, #mvs do
            local m = mvs[i]
            local moved, cap = doMove(bd, m)
            local ksq = findKing(bd, whiteTurn)
            if ksq and not isAttacked(bd, ksq, not whiteTurn) then
                legal = legal + 1
                local sc = -alphabeta(not whiteTurn, d - 1, -beta, -alpha)
                undoMove(bd, m, moved, cap)
                if sc >= beta then return beta end
                if sc > alpha then alpha = sc end
            else
                undoMove(bd, m, moved, cap)
            end
        end
        if legal == 0 then
            local ksq = findKing(bd, whiteTurn)
            if ksq and isAttacked(bd, ksq, not whiteTurn) then return -19000 - d end
            return 0
        end
        return alpha
    end

    local existing = {}
    for _, l in ipairs(lines) do existing[l.mv:sub(1, 4)] = true end

    local rootMoves = genPseudo(bd, isWhite, false, true)
    table.sort(rootMoves, function(a, b) return a.ord > b.ord end)

    local sfKey, sfLocal, cands = lines[1].mv:sub(1, 4), nil, {}
    for i = 1, #rootMoves do
        local m = rootMoves[i]
        local moved, cap = doMove(bd, m)
        local ksq = findKing(bd, isWhite)
        if ksq and not isAttacked(bd, ksq, not isWhite) then
            local sc = -alphabeta(not isWhite, 1, -30000, 30000)
            undoMove(bd, m, moved, cap)
            local uci = sqToStr(m.from) .. sqToStr(m.to) .. (m.promo and "q" or "")
            local k4 = uci:sub(1, 4)
            if k4 == sfKey then
                sfLocal = sc
            elseif not existing[k4] then
                cands[#cands + 1] = { mv = uci, localSc = sc }
            end
        else
            undoMove(bd, m, moved, cap)
        end
    end

    table.sort(cands, function(a, b) return a.localSc > b.localSc end)
    if #cands == 0 then return lines end

    local refLocal = sfLocal or cands[1].localSc
    local baseCp, prevDrop, added = lines[1].cp, 0, false

    for i = 1, #cands do
        if #lines >= 3 then break end
        local c = cands[i]
        local drop = math.max(prevDrop + 15, refLocal - c.localSc)
        prevDrop = drop
        local scStr
        if baseCp then
            local estCp = isWhite and (baseCp - drop) or (baseCp + drop)
            scStr = string.format("~%+.2f", estCp / 100)
        else
            local whiteLocal = isWhite and c.localSc or -c.localSc
            scStr = string.format("~%+.2f", whiteLocal / 100)
        end
        lines[#lines + 1] = { mv = c.mv, sc = scStr, tag = qualityTag(drop), src = lines[1].src, isAlt = true }
        added = true
    end

    if added and not lines[1].src:find("+alt", 1, true) then
        lines[1].src = lines[1].src .. "+alt"
    end
    return lines
end

---------------------------------------------------------------- вечный кэш на диске (LRU) + движок
local CACHE_FILE, MAX_CACHE, CACHE_CUT = "chess_hint_cache.json", 10000, 1000
local isfileFn, readfileFn, writefileFn = isfile, readfile, writefile
local cache, cacheUse, inflight = {}, {}, {}
local cacheCount, cacheTick = 0, 0
local dirty, saveScheduled = false, false

if isfileFn and readfileFn then
    local okEx, exists = pcall(isfileFn, CACHE_FILE)
    if okEx and exists then
        local okR, raw = pcall(readfileFn, CACHE_FILE)
        if okR and type(raw) == "string" and raw ~= "" then
            local okD, dec = pcall(function() return HS:JSONDecode(raw) end)
            if okD and type(dec) == "table" and type(dec.d) == "table" then
                cache = dec.d
                if type(dec.u) == "table" then
                    cacheUse = dec.u
                    cacheTick = tonumber(dec.s) or 0
                elseif type(dec.o) == "table" then
                    -- авто-миграция со старого FIFO-кэша
                    for i, k in ipairs(dec.o) do
                        if cache[k] then cacheUse[k] = i end
                    end
                    cacheTick = #dec.o
                end
                for k in pairs(cache) do
                    cacheCount = cacheCount + 1
                    local u = cacheUse[k]
                    if not u then
                        cacheTick = cacheTick + 1
                        cacheUse[k] = cacheTick
                    elseif u > cacheTick then
                        cacheTick = u
                    end
                end
                for k in pairs(cacheUse) do
                    if not cache[k] then cacheUse[k] = nil end
                end
            end
        end
    end
end

local function flushCache()
    saveScheduled = false
    if not dirty or not writefileFn then return end
    dirty = false
    pcall(function()
        writefileFn(CACHE_FILE, HS:JSONEncode({ s = cacheTick, u = cacheUse, d = cache }))
    end)
end

local function touchCache(f)
    cacheTick = cacheTick + 1
    cacheUse[f] = cacheTick
    dirty = true
end

local function putCache(f, res)
    local isNew = (cache[f] == nil)
    cache[f] = res
    cacheTick = cacheTick + 1
    cacheUse[f] = cacheTick
    if isNew then
        cacheCount = cacheCount + 1
        if cacheCount > MAX_CACHE then
            local keys = table.create(cacheCount)
            for k in pairs(cache) do keys[#keys + 1] = k end
            table.sort(keys, function(a, b)
                return (cacheUse[a] or 0) < (cacheUse[b] or 0)
            end)
            local cut = math.min(CACHE_CUT, #keys)
            for i = 1, cut do
                local oldK = keys[i]
                cache[oldK] = nil
                cacheUse[oldK] = nil
            end
            cacheCount = cacheCount - cut
        end
    end
    dirty = true
    if writefileFn and not saveScheduled then
        saveScheduled = true
        task.delay(3, function()
            if saveScheduled then flushCache() end
        end)
    end
        end

        

local function countPieces(c) local n = 0; for _ in pairs(c) do n = n + 1 end; return n end

local function parseCloud(r)
    if not (r and r.pvs) then return end
    local l = {}
    for i = 1, math.min(3, #r.pvs) do
        local pv = r.pvs[i]
        local mv = tostring(pv.moves):match("^%S+")
        if mv then
            l[#l + 1] = {
                mv = mv, cp = pv.cp, mate = pv.mate,
                sc = pv.mate and ("#" .. pv.mate) or string.format("%+.2f", (pv.cp or 0) / 100),
                src = "lichess d" .. tostring(r.depth or "?")
            }
        end
    end
    return l
end

local function parseSF(r)
    if not (r and r.success) then return end
    local mv = tostring(r.bestmove):match("bestmove%s+(%S+)")
    if mv then
        local ev = tonumber(r.evaluation)
        return { {
            mv = mv,
            cp = (not r.mate and ev) and math.floor(ev * 100 + 0.5) or nil,
            mate = r.mate,
            sc = r.mate and ("#" .. r.mate) or string.format("%+.2f", ev or 0),
            src = "stockfish d" .. DEPTH
        } }
    end
end

local TBW = { loss = "выигрыш", draw = "ничья", win = "проигрыш", ["cursed-win"] = "ничья*", ["blessed-loss"] = "ничья*" }
local function parseTB(r)
    if not (r and r.moves) then return end
    local l = {}
    for i = 1, math.min(3, #r.moves) do
        local m = r.moves[i]
        l[#l + 1] = {
            mv = m.uci,
            sc = "TB " .. (TBW[m.category] or tostring(m.category)),
            tag = (i == 1) and "лучший" or (i == 2 and "2-й" or "3-й"),
            src = "tablebase"
        }
    end
    return l
end

local function ask(f, n, isPrefetch, cells, who)
    if cache[f] then touchCache(f); return cache[f], 0, true end
    if inflight[f] then
        local t = os.clock()
        while inflight[f] and not cache[f] and os.clock() - t < 8 do task.wait(0.02) end
        if cache[f] then touchCache(f); return cache[f], os.clock() - t, true end
            end
            
    inflight[f] = true
    local t0 = os.clock()
    local out, cloud, tb, left = nil, nil, nil, 0
    local enc = HS:UrlEncode(f)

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

    go("https://lichess.org/api/cloud-eval?fen=" .. enc .. "&multiPv=3", parseCloud, "c")
    if n <= 7 then
        go("https://tablebase.lichess.org/standard?fen=" .. HS:UrlEncode((f:gsub("^(%S+ %S+) %S+ ", "%1 - "))), parseTB, "t")
    end
    if not isPrefetch then
        go("https://stockfish.online/api/s/v2.php?fen=" .. enc .. "&depth=" .. DEPTH, parseSF, "s")
    end

    while not out and left > 0 and os.clock() - t0 < 8 do task.wait(0.02) end
    if out and not cloud and not tb and left > 0 then
        local t1 = os.clock()
        while not (cloud or tb) and left > 0 and os.clock() - t1 < 0.15 do task.wait(0.02) end
    end

    local res = tb or cloud or out
    if res and #res > 0 then
        labelLines(res, who or "w")
        if #res < 3 and cells and who and res[1].src ~= "tablebase" then
            pcall(fillAltMoves, res, cells, who)
        end
        putCache(f, res)
    end
    inflight[f] = nil
    return res or {}, os.clock() - t0, false
end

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

local function prefetch(cells, lines, who)
    if not lines[1] then return end
    local c2 = applyMove(cells, lines[1].mv)
    if c2 then
        local nxt = opposite(who)
        local f2 = fen(c2, nxt)
        if not cache[f2] and not inflight[f2] then
            task.spawn(function() ask(f2, countPieces(c2), true, c2, nxt) end)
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
local win = mk("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 4), Size = UDim2.fromOffset(286, 0),
    AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Color3.fromRGB(28, 30, 38), BackgroundTransparency = 0.1 }, g)
mk("UICorner", { CornerRadius = UDim.new(0, 8) }, win)
mk("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, win)
mk("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }, win)

local btnRow = mk("Frame", { Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1, LayoutOrder = 1 }, win)
local tg = mk("TextButton", { Size = UDim2.new(0.57, -2, 1, 0), Position = UDim2.new(0, 0, 0, 0),
    BackgroundColor3 = Color3.fromRGB(40, 120, 70), TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold, TextSize = 12, Text = "Подсказки: ВКЛ" }, btnRow)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, tg)

local pgnBtn = mk("TextButton", { Size = UDim2.new(0.43, -2, 1, 0), Position = UDim2.new(0.57, 2, 0, 0),
    BackgroundColor3 = Color3.fromRGB(55, 95, 165), TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold, TextSize = 12, Text = "Копир. PGN" }, btnRow)
mk("UICorner", { CornerRadius = UDim.new(0, 6) }, pgnBtn)

local txt = mk("TextLabel", { Size = UDim2.new(1, 0, 0, 88), BackgroundTransparency = 1, TextColor3 = Color3.fromRGB(230, 235, 245),
    Font = Enum.Font.GothamBold, TextSize = 12, RichText = true, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, LayoutOrder = 2, Text = "жду доску..." }, win)

local function clearOv() for _, c in ipairs(ov:GetChildren()) do c:Destroy() end end
tg.MouseButton1Click:Connect(function()
    ON = not ON
    tg.Text = "Подсказки: " .. (ON and "ВКЛ" or "ВЫКЛ")
    tg.BackgroundColor3 = ON and Color3.fromRGB(40, 120, 70) or Color3.fromRGB(120, 50, 50)
    if not ON then clearOv(); txt.Text = "выкл" end
end)

local pgnResetId = 0
pgnBtn.MouseButton1Click:Connect(function()
    pgnResetId = pgnResetId + 1
    local myId = pgnResetId
    local pgn, info = buildPGN()
    if not pgn then
        pgnBtn.Text = info or "Нет ходов"
        pgnBtn.BackgroundColor3 = Color3.fromRGB(140, 60, 60)
    elseif clipFn then
        local okClip = pcall(clipFn, pgn)
        if okClip then
            pgnBtn.Text = "PGN ✓ (" .. tostring(info) .. ")"
            pgnBtn.BackgroundColor3 = Color3.fromRGB(40, 120, 70)
        else
            pgnBtn.Text = "Ошибка буф."
            pgnBtn.BackgroundColor3 = Color3.fromRGB(140, 60, 60)
        end
    else
        print(pgn)
        pgnBtn.Text = "В консоль"
        pgnBtn.BackgroundColor3 = Color3.fromRGB(140, 110, 40)
    end
    task.delay(2, function()
        if alive and myId == pgnResetId and pgnBtn and pgnBtn.Parent then
            pgnBtn.Text = "Копир. PGN"
            pgnBtn.BackgroundColor3 = Color3.fromRGB(55, 95, 165)
        end
    end)
end)

local BADGE_POS = {
    UDim2.new(0, 2, 0, 2),
    UDim2.new(1, -15, 0, 2),
    UDim2.new(1, -15, 1, -15),
}

local function box(name, geo, col, tr, stroke, badgeIdx)
    local x, y = geo.fx[name:sub(1, 1)], geo.ry[name:sub(2, 2)]
    if not (x and y) then return end
    local f = mk("Frame", { Position = UDim2.fromOffset(x - ov.AbsolutePosition.X, y - ov.AbsolutePosition.Y), Size = UDim2.fromOffset(geo.size, geo.size),
        BackgroundColor3 = col, BackgroundTransparency = tr, BorderSizePixel = 0, Active = false }, ov)
    if stroke then mk("UIStroke", { Color = col, Thickness = 3 }, f) end
    if badgeIdx then
        local b = mk("TextLabel", {
            Size = UDim2.fromOffset(13, 13), Position = BADGE_POS[badgeIdx] or BADGE_POS[1],
            BackgroundColor3 = col, TextColor3 = Color3.fromRGB(15, 18, 22),
            Font = Enum.Font.GothamBlack, TextSize = 10, Text = tostring(badgeIdx), Active = false
        }, f)
        mk("UICorner", { CornerRadius = UDim.new(0, 3) }, b)
    end
end

local function render(lines, geo, who, ms, cached)
    clearOv()
    local head = "Ход: " .. (who == "w" and "белые" or "чёрные") .. "  (оценка за белых)"
    if #lines == 0 then txt.Text = head .. "\nнет ответа от движка"; return end

    for i = #lines, 1, -1 do
        local l = lines[i]
        local col = MOVE_COLORS[i] or MOVE_COLORS[3]
        box(l.mv:sub(1, 2), geo, col, 0.74, true, nil)
        box(l.mv:sub(3, 4), geo, col, 0.48, false, i)
    end

    local out = { head }
    for i, l in ipairs(lines) do
        local hex = MOVE_HEX[i] or MOVE_HEX[3]
        local tagPart = l.tag and (" · " .. l.tag) or ""
        out[#out + 1] = string.format('<font color="%s">%d) %s → %s  %s%s</font>', hex, i, l.mv:sub(1, 2), l.mv:sub(3, 4), l.sc, tagPart)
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

---------------------------------------------------------------- цикл: быстрый опрос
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
                    local lines, ms, cached = ask(f, countPieces(cells), false, cells, who)
                    if not alive or not ON or myReq ~= requestId then return end
                    if #lines == 0 then
                        txt.Text = "нет ответа; повтор через 1 с"
                        lastProc = ""
                        retryAfter = os.clock() + 1
                    else
                        render(lines, geo, who, ms, cached)
                        if who ~= mine then
                            prefetch(cells, lines, who)
                        end
                    end
                end)
            end
        end)
        if not ok3 then txt.Text = "ошибка чтения доски: " .. tostring(e3):sub(1, 90) end
    end
end)

env.__CHESSHINT_STOP = function()
    alive = false
    flushCache()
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
