-- tsb_dumper_v2.lua
-- Target: TSB (PlaceId 10449761463) / Delta Executor (Mobile)
-- Fixes v1 truncation: filters Delta's randomized HUI, deduplicates NET ignoring MousePos,
-- and enforces per-section budgets so GC, CombatGUI, Block packets, Anims, and Sounds all fit.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then return end

local Env = (type(getgenv) == "function" and getgenv()) or _G
if type(Env.AERO_DUMPER_CLEANUP) == "function" then
	pcall(Env.AERO_DUMPER_CLEANUP)
end

local fnGetHui = type(gethui) == "function" and gethui or nil
local fnGetGC = type(getgc) == "function" and getgc or nil
local fnHookMeta = type(hookmetamethod) == "function" and hookmetamethod or nil
local fnGetMethod = type(getnamecallmethod) == "function" and getnamecallmethod or nil
local fnCheckCaller = type(checkcaller) == "function" and checkcaller or nil
local fnNewCClosure = type(newcclosure) == "function" and newcclosure or nil
local fnCopy = (type(setclipboard) == "function" and setclipboard)
	or (type(toclipboard) == "function" and toclipboard) or nil
local fnWriteFile = type(writefile) == "function" and writefile or nil

local SafeParent = CoreGui
if fnGetHui then
	local ok, hui = pcall(fnGetHui)
	if ok and hui then SafeParent = hui end
end

local Config = {
	MaxGcTablesToVisit = 65000,
	MaxGcHits = 45,
	MaxKeysPerTable = 45,
	MaxGuiNodes = 70,
	MaxNetLogs = 40,
	MaxAnimLogs = 35,
	MaxSoundLogs = 25,
	OutputFilename = "aero_tsb_dump_v2.txt",

	IgnoreGuiNames = {
		AERO_TSB_DUMPER = true, RobloxGui = true, TopBarApp = true,
		PurchasePrompt = true, RobloxPromptGui = true, RobloxNetworkPauseNotification = true,
		HeadsetDisconnectedDialog = true, ThemeProvider = true, PlayerList = true,
		Chat = true, BubbleChat = true, DevConsoleMaster = true, Delta = true, DeltaIcon = true,
	},
	DeltaFingerprints = {
		"access delta", "scripthub", "fps cap", "icon shape", "anti scam", "disable robux",
	},
	Keywords = {
		"block", "counter", "dash", "side", "m1", "punch", "skill", "teleport", "tp",
		"range", "delay", "anim", "parry", "guard", "undying", "combat", "auto", "stance",
	},
}

local Alive = true
local Recording = true
local Conns, CharConns, PlayerConns = {}, {}, {}
local UiRoot = nil
local SetStatus = function(_) end

local State = {
	GcLines = {}, GuiLines = {},
	NetLines = {}, NetSeen = {},
	AnimLines = {}, AnimSeen = {},
	SoundLines = {}, SoundSeen = {},
	HookInstalled = false, HookActive = false, OldNamecall = nil,
}

local function track(c, b)
	if c then table.insert(b or Conns, c) end
	return c
end

local function clearBucket(b)
	for i = #b, 1, -1 do
		local c = b[i]
		if c and c.Connected then pcall(function() c:Disconnect() end) end
		b[i] = nil
	end
end

local function hasWord(str, list)
	if type(str) ~= "string" or str == "" then return false end
	local low = string.lower(str)
	for _, w in ipairs(list) do
		if string.find(low, w, 1, true) then return true end
	end
	return false
end

local function looksLikeId(v)
	if type(v) == "string" then
		if string.find(v, "rbxassetid://", 1, true) then return true end
		local d = v:match("^%d+$")
		if d and #d >= 8 and #d <= 13 then return true end
	elseif type(v) == "number" then
		if v == math.floor(v) and v >= 10000000 and v <= 9999999999999 then return true end
	end
	return false
end

local function ser(v, depth, seen)
	depth, seen = depth or 0, seen or {}
	local t = typeof(v)
	if t == "string" then
		local s = v:gsub("[\r\n]", " ")
		return string.format("%q", #s > 48 and (s:sub(1, 45) .. "...") or s)
	elseif t == "number" or t == "boolean" or t == "nil" or t == "EnumItem" then
		return tostring(v)
	elseif t == "Instance" then
		return "<" .. v.ClassName .. ":" .. v.Name .. ">"
	elseif t == "CFrame" then
		return "CF(...)"
	elseif t == "Vector3" then
		return string.format("V3(%.0f,%.0f,%.0f)", v.X, v.Y, v.Z)
	elseif t == "table" then
		if seen[v] or depth >= 2 then return "{...}" end
		seen[v] = true
		local parts, n = {}, 0
		for k, val in pairs(v) do
			n += 1
			if n > 8 then table.insert(parts, "...") break end
			local ks = type(k) == "string" and k or ("[" .. tostring(k) .. "]")
			table.insert(parts, ks .. "=" .. ser(val, depth + 1, seen))
		end
		seen[v] = nil
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return "<" .. t .. ">"
end

-- Detects Delta's obfuscated HUI ScreenGui by its internal labels
local function isDeltaGui(sg)
	if not sg or Config.IgnoreGuiNames[sg.Name] or sg == UiRoot then return true end
	local checked = 0
	for _, d in ipairs(sg:GetDescendants()) do
		if d:IsA("TextLabel") or d:IsA("TextButton") then
			checked += 1
			if hasWord(d.Text, Config.DeltaFingerprints) then return true end
			if checked >= 45 then break end
		end
	end
	return false
end

-- 1) GC table scanner (catches CombatGUI anim/counter/config tables)
local function scanGc()
	State.GcLines = {}
	if not fnGetGC then
		table.insert(State.GcLines, "getgc unavailable")
		return 0
	end
	local ok, gc = pcall(fnGetGC, true)
	if not ok or type(gc) ~= "table" then return 0 end

	local visited, hits = 0, 0
	for i = 1, #gc do
		local obj = gc[i]
		if type(obj) == "table" and obj ~= Config and obj ~= State and obj ~= Env then
			visited += 1
			if visited > Config.MaxGcTablesToVisit or hits >= Config.MaxGcHits then break end
			local kwN, idN, keyN = 0, 0, 0
			local sample = {}
			for k, v in pairs(obj) do
				keyN += 1
				if keyN > Config.MaxKeysPerTable then break end
				local ks = tostring(k)
				local kHit = hasWord(ks, Config.Keywords)
				local vKw = type(v) == "string" and hasWord(v, Config.Keywords)
				local vId = looksLikeId(v) or looksLikeId(k)
				if kHit or vKw then kwN += 1 end
				if vId then idN += 1 end
				if (kHit or vKw or vId) and #sample < 10 then
					table.insert(sample, ks .. "=" .. ser(v, 1))
				end
			end
			if (kwN >= 2) or (idN >= 3) or (kwN >= 1 and idN >= 1) then
				hits += 1
				table.insert(State.GcLines, string.format(
					"[GC#%d kw=%d id=%d n=%d] %s", hits, kwN, idN, keyN, table.concat(sample, " | ")
				))
			end
		end
	end
	return hits
end

-- 2) CombatGUI + Mobile PlayerGui button scanner (Delta skipped)
local function dumpContainer(root, tag, out, budget)
	if not root then return end
	for _, sg in ipairs(root:GetChildren()) do
		if budget.n >= Config.MaxGuiNodes then return end
		if sg:IsA("ScreenGui") and not isDeltaGui(sg) then
			budget.n += 1
			table.insert(out, string.format("[%s] ScreenGui %q En=%s", tag, sg.Name, tostring(sg.Enabled)))
			for _, d in ipairs(sg:GetDescendants()) do
				if budget.n >= Config.MaxGuiNodes then
					table.insert(out, "...(gui cap)")
					return
				end
				if d:IsA("TextButton") or d:IsA("ImageButton") or d:IsA("TextLabel") then
					local txt = (d:IsA("TextButton") or d:IsA("TextLabel")) and d.Text or ""
					local clean = txt:gsub("[\r\n]", " "):sub(1, 32)
					if clean ~= "" or d:IsA("TextButton") or d:IsA("ImageButton") then
						budget.n += 1
						local p, s = d.Position, d.Size
						table.insert(out, string.format(
							"  %s %q Vis=%s Txt=%q Pos=(%.2f,%d,%.2f,%d) Sz=(%.2f,%d,%.2f,%d)",
							d.ClassName, d.Name, tostring(d.Visible), clean,
							p.X.Scale, p.X.Offset, p.Y.Scale, p.Y.Offset,
							s.X.Scale, s.X.Offset, s.Y.Scale, s.Y.Offset
						))
					end
				end
			end
		end
	end
end

local function scanGui()
	State.GuiLines = {}
	local budget = { n = 0 }
	if SafeParent ~= CoreGui then dumpContainer(SafeParent, "HUI", State.GuiLines, budget) end
	dumpContainer(CoreGui, "CoreGui", State.GuiLines, budget)

	local pgui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pgui then
		for _, d in ipairs(pgui:GetDescendants()) do
			if budget.n >= Config.MaxGuiNodes + 25 then break end
			if (d:IsA("TextButton") or d:IsA("ImageButton")) and d.Visible then
				local txt = d:IsA("TextButton") and d.Text or ""
				if hasWord(d.Name, Config.Keywords) or hasWord(txt, Config.Keywords)
					or string.find(string.lower(d:GetFullName()), "touch", 1, true) then
					budget.n += 1
					table.insert(State.GuiLines, string.format(
						"[MobBtn] %s %q Txt=%q", d.ClassName, d:GetFullName(), txt:gsub("[\r\n]", " "):sub(1, 24)
					))
				end
			end
		end
	end
	return budget.n
end

-- 3) Deduplicated __namecall hook (ignores MousePos differences so all actions fit)
local function buildNetDedupKey(fromExec, rName, method, args)
	local k = (fromExec and "E|" or "G|") .. rName .. "|" .. method
	if args.n >= 1 and type(args[1]) == "table" then
		local t = args[1]
		k ..= "|G=" .. tostring(t.Goal)
			.. "|K=" .. tostring(t.Key)
			.. "|D=" .. tostring(t.Dash)
			.. "|M=" .. tostring(t.Mobile)
			.. "|T=" .. tostring(t.Tool)
	else
		k ..= "|" .. ser(args[1], 0)
	end
	return k
end

local function installHook()
	if State.HookInstalled then State.HookActive = true return true end
	if not fnHookMeta or not fnGetMethod then return false end
	local oldNc
	local function detour(self, ...)
		if Alive and State.HookActive and Recording then
			local m = fnGetMethod()
			if (m == "FireServer" or m == "InvokeServer")
				and typeof(self) == "Instance"
				and (self:IsA("RemoteEvent") or self:IsA("RemoteFunction")) then
				if #State.NetLines < Config.MaxNetLogs then
					local fromExec = fnCheckCaller and fnCheckCaller() or false
					local rName = self.Name
					if fromExec or rName == "Communicate" or hasWord(rName, Config.Keywords) then
						local args = table.pack(...)
						local dkey = buildNetDedupKey(fromExec, rName, m, args)
						if not State.NetSeen[dkey] then
							State.NetSeen[dkey] = true
							local parts = {}
							for i = 1, math.min(args.n, 5) do parts[i] = ser(args[i], 0) end
							table.insert(State.NetLines, string.format(
								"[%s] %s:%s(%s)", fromExec and "EXEC" or "GAME", rName, m, table.concat(parts, ", ")
							))
						end
					end
				end
			end
		end
		return oldNc(self, ...)
	end
	local wrapped = fnNewCClosure and fnNewCClosure(detour) or detour
	local ok, prev = pcall(fnHookMeta, game, "__namecall", wrapped)
	if ok and type(prev) == "function" then
		oldNc, State.OldNamecall, State.HookInstalled, State.HookActive = prev, prev, true, true
		return true
	end
	return false
end

local function removeHook()
	State.HookActive = false
	if State.HookInstalled and State.OldNamecall and fnHookMeta then
		pcall(fnHookMeta, game, "__namecall", State.OldNamecall)
		State.HookInstalled, State.OldNamecall = false, nil
	end
end

-- 4) Live Anims & Local Sounds
local function logAnim(who, tr)
	if not Alive or not Recording or not tr or not tr.Animation or #State.AnimLines >= Config.MaxAnimLogs then return end
	local raw = tostring(tr.Animation.AnimationId or "")
	local id = raw:match("(%d+)") or raw
	local key = who .. ":" .. id
	if State.AnimSeen[key] then return end
	State.AnimSeen[key] = true
	table.insert(State.AnimLines, string.format(
		"[Anim] %s id=%s name=%q prio=%s",
		who, id, tostring(tr.Name or ""), tostring(tr.Priority and tr.Priority.Name or "?")
	))
end

local function hookAnim(p, char)
	if not char then return end
	local b = (p == LocalPlayer) and CharConns or (PlayerConns[p] or {})
	if p ~= LocalPlayer then PlayerConns[p] = b end
	task.spawn(function()
		local hum = char:WaitForChild("Humanoid", 5)
		if not Alive or not hum then return end
		local anim = hum:FindFirstChildOfClass("Animator") or hum:WaitForChild("Animator", 5)
		if not Alive or not anim then return end
		local tag = (p == LocalPlayer) and "LOCAL" or ("ENEMY:" .. p.Name)
		track(anim.AnimationPlayed:Connect(function(tr) logAnim(tag, tr) end), b)
	end)
end

local function hookLocal(char)
	clearBucket(CharConns)
	if not char then return end
	hookAnim(LocalPlayer, char)
	local function ws(s)
		if not s:IsA("Sound") then return end
		track(s.Played:Connect(function()
			if not Alive or not Recording or #State.SoundLines >= Config.MaxSoundLogs then return end
			local sid = tostring(s.SoundId or ""):match("(%d+)") or tostring(s.SoundId)
			local key = s.Name .. ":" .. sid
			if State.SoundSeen[key] then return end
			State.SoundSeen[key] = true
			table.insert(State.SoundLines, string.format("[Snd] %q id=%s", s.Name, sid))
		end), CharConns)
	end
	for _, d in ipairs(char:GetDescendants()) do ws(d) end
	track(char.DescendantAdded:Connect(ws), CharConns)
end

local function watchEnemy(p)
	if p == LocalPlayer then return end
	if PlayerConns[p] then clearBucket(PlayerConns[p]) end
	PlayerConns[p] = {}
	if p.Character then hookAnim(p, p.Character) end
	track(p.CharacterAdded:Connect(function(c) hookAnim(p, c) end), PlayerConns[p])
end

if LocalPlayer.Character then hookLocal(LocalPlayer.Character) end
track(LocalPlayer.CharacterAdded:Connect(hookLocal))
for _, p in ipairs(Players:GetPlayers()) do watchEnemy(p) end
track(Players.PlayerAdded:Connect(watchEnemy))
track(Players.PlayerRemoving:Connect(function(p)
	if PlayerConns[p] then clearBucket(PlayerConns[p]); PlayerConns[p] = nil end
end))

local function capSection(lines, maxChars)
	local s = table.concat(lines, "\n")
	if #s > maxChars then return s:sub(1, maxChars) .. "\n...(section capped)" end
	return s
end

local function buildReport()
	return table.concat({
		"=== AERO TSB DUMP V2 ===",
		string.format("PlaceId=%d | Hook=%s | GC=%s", game.PlaceId, tostring(State.HookInstalled), tostring(fnGetGC ~= nil)),
		"",
		"--- NET (DEDUP) [" .. #State.NetLines .. "] ---",
		capSection(State.NetLines, 3500),
		"",
		"--- COMBAT GUI + MOB BTNS [" .. #State.GuiLines .. "] ---",
		capSection(State.GuiLines, 4200),
		"",
		"--- GC TABLES [" .. #State.GcLines .. "] ---",
		capSection(State.GcLines, 5500),
		"",
		"--- ANIMS [" .. #State.AnimLines .. "] ---",
		capSection(State.AnimLines, 2600),
		"",
		"--- LOCAL SOUNDS [" .. #State.SoundLines .. "] ---",
		capSection(State.SoundLines, 1600),
	}, "\n")
end

-- Compact Touch UI
local gui = Instance.new("ScreenGui")
gui.Name = "AERO_TSB_DUMPER"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = SafeParent
UiRoot = gui

local pill = Instance.new("TextButton")
pill.Size = UDim2.fromOffset(82, 32)
pill.Position = UDim2.new(1, -96, 0.20, 0)
pill.BackgroundColor3 = Color3.fromRGB(24, 20, 34)
pill.TextColor3 = Color3.fromRGB(255, 195, 70)
pill.Font = Enum.Font.GothamBold
pill.TextSize = 12
pill.Text = "[DUMP2]"
pill.Parent = gui
local c1 = Instance.new("UICorner"); c1.CornerRadius = UDim.new(0, 9); c1.Parent = pill

local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(220, 196)
panel.Position = UDim2.new(1, -234, 0.20, 38)
panel.BackgroundColor3 = Color3.fromRGB(16, 16, 24)
panel.BackgroundTransparency = 0.08
panel.Parent = gui
local c2 = Instance.new("UICorner"); c2.CornerRadius = UDim.new(0, 10); c2.Parent = panel

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -12, 0, 28)
status.Position = UDim2.fromOffset(6, 4)
status.BackgroundTransparency = 1
status.Font = Enum.Font.Gotham
status.TextSize = 10
status.TextWrapped = true
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextColor3 = Color3.fromRGB(170, 225, 255)
status.Text = "Запусти CombatGUI + открой [+]"
status.Parent = panel
SetStatus = function(m) if status and status.Parent then status.Text = tostring(m) end end

local list = Instance.new("Frame")
list.Size = UDim2.new(1, -12, 1, -36)
list.Position = UDim2.fromOffset(6, 34)
list.BackgroundTransparency = 1
list.Parent = panel
local lay = Instance.new("UIListLayout"); lay.Padding = UDim.new(0, 5); lay.Parent = list

local function mkBtn(txt, col, cb)
	local b = Instance.new("TextButton")
	b.Size = UDim2.new(1, 0, 0, 28)
	b.BackgroundColor3 = col
	b.TextColor3 = Color3.fromRGB(240, 244, 252)
	b.Font = Enum.Font.GothamSemibold
	b.TextSize = 11
	b.Text = txt
	b.Parent = list
	local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, 6); c.Parent = b
	track(b.MouseButton1Click:Connect(function() cb(b) end))
	return b
end

mkBtn("1. Scan CombatGUI + GC", Color3.fromRGB(45, 70, 115), function()
	SetStatus("Сканирую (Delta пропустим)...")
	task.defer(function()
		local g = scanGc()
		local u = scanGui()
		SetStatus(string.format("GC=%d GUI=%d Net=%d Anim=%d Snd=%d", g, u, #State.NetLines, #State.AnimLines, #State.SoundLines))
	end)
end)

mkBtn("2. Copy + Save Dump V2", Color3.fromRGB(115, 78, 28), function()
	local txt = buildReport()
	local out = {}
	if fnCopy and pcall(fnCopy, txt) then table.insert(out, "Clipboard") end
	if fnWriteFile and pcall(fnWriteFile, Config.OutputFilename, txt) then table.insert(out, Config.OutputFilename) end
	SetStatus(#out > 0 and ("OK (" .. #txt .. "ch): " .. table.concat(out, "+")) or "Выведено в консоль")
	if #out == 0 then print(txt) end
end)

mkBtn("Clear Logs", Color3.fromRGB(46, 46, 60), function()
	State.NetLines, State.NetSeen = {}, {}
	State.AnimLines, State.AnimSeen = {}, {}
	State.SoundLines, State.SoundSeen = {}, {}
	SetStatus("Очищено")
end)

mkBtn("Unload", Color3.fromRGB(115, 32, 38), function()
	if type(Env.AERO_DUMPER_CLEANUP) == "function" then Env.AERO_DUMPER_CLEANUP() end
end)

local drag, moved, dS, pS = false, false, nil, nil
track(pill.InputBegan:Connect(function(i)
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
		drag, moved, dS, pS = true, false, i.Position, pill.Position
	end
end))
track(UserInputService.InputChanged:Connect(function(i)
	if not drag then return end
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement then
		local d = i.Position - dS
		if d.Magnitude > 8 then moved = true end
		pill.Position = UDim2.new(pS.X.Scale, pS.X.Offset + d.X, pS.Y.Scale, pS.Y.Offset + d.Y)
		panel.Position = UDim2.new(pill.Position.X.Scale, pill.Position.X.Offset - 138, pill.Position.Y.Scale, pill.Position.Y.Offset + 38)
	end
end))
track(UserInputService.InputEnded:Connect(function(i)
	if not drag then return end
	if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
		drag = false
		if not moved then panel.Visible = not panel.Visible end
	end
end))

local okH = installHook()
SetStatus(okH and "V2 Hook OK | Зажми блок и открой [+]" or "V2 без hook (GC+GUI+Anim OK)")

Env.AERO_DUMPER_CLEANUP = function()
	if not Alive then return end
	Alive = false
	removeHook()
	clearBucket(Conns)
	clearBucket(CharConns)
	for p, b in pairs(PlayerConns) do clearBucket(b); PlayerConns[p] = nil end
	if gui and gui.Parent then pcall(function() gui:Destroy() end) end
	Env.AERO_DUMPER_CLEANUP = nil
end
