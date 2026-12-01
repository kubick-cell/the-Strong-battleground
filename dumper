-- tsb_runtime_dumper.lua
-- Target: The Strongest Battlegrounds (Roblox) / Delta Executor (Mobile-only, Touch-safe)
-- Purpose: Capture live CombatGUI structure, GC tables (Anim/Counter IDs), FireServer payloads, and local sounds.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then return end

local Env = (type(getgenv) == "function" and getgenv()) or _G
if type(Env.AERO_DUMPER_CLEANUP) == "function" then
	pcall(Env.AERO_DUMPER_CLEANUP)
end

-- Executor capability probes (unverified per Delta build until runtime)
local fnGetHui = type(gethui) == "function" and gethui or nil
local fnGetGC = type(getgc) == "function" and getgc or nil
local fnHookMeta = type(hookmetamethod) == "function" and hookmetamethod or nil
local fnGetMethod = type(getnamecallmethod) == "function" and getnamecallmethod or nil
local fnCheckCaller = type(checkcaller) == "function" and checkcaller or nil
local fnNewCClosure = type(newcclosure) == "function" and newcclosure or nil
local fnCopy = (type(setclipboard) == "function" and setclipboard)
	or (type(toclipboard) == "function" and toclipboard)
	or nil
local fnWriteFile = type(writefile) == "function" and writefile or nil

local SafeParent = CoreGui
if fnGetHui then
	local ok, hui = pcall(fnGetHui)
	if ok and hui then SafeParent = hui end
end

-- ============================================================================
-- BOUNDED LIMITS & FILTER CONFIG
-- ============================================================================
local Config = {
	MaxGcTablesToVisit = 60000,
	MaxGcHits = 90,
	MaxKeysPerTable = 40,
	MaxGuiNodes = 180,
	MaxNetLogs = 60,
	MaxAnimLogs = 50,
	MaxSoundLogs = 30,
	MaxReportChars = 16000, -- keeps pasted dump concise
	OutputFilename = "aero_tsb_dump.txt",

	-- CoreGui names to skip when hunting the loaded CombatGUI ScreenGui
	IgnoreGuiNames = {
		AERO_TSB_DUMPER = true,
		RobloxGui = true,
		TopBarApp = true,
		PurchasePrompt = true,
		RobloxPromptGui = true,
		RobloxNetworkPauseNotification = true,
		HeadsetDisconnectedDialog = true,
		ThemeProvider = true,
		PlayerList = true,
		Chat = true,
		BubbleChat = true,
		DevConsoleMaster = true,
		Delta = true,
		DeltaIcon = true,
	},

	Keywords = {
		"block", "counter", "dash", "side", "m1", "punch", "skill",
		"teleport", "tp", "range", "delay", "anim", "parry", "guard",
		"undying", "hero", "combat", "communicate", "auto", "stance",
	},
}

-- ============================================================================
-- STATE & HELPERS
-- ============================================================================
local Alive = true
local Recording = true
local Conns = {}
local CharConns = {}
local PlayerConns = {}
local UiRoot = nil
local SetStatus = function(_) end

local State = {
	GcLines = {},
	GuiLines = {},
	NetLines = {},
	NetSeen = {},
	AnimLines = {},
	AnimSeen = {},
	SoundLines = {},
	SoundSeen = {},
	HookInstalled = false,
	HookActive = false,
	OldNamecall = nil,
}

local function track(c, bucket)
	if c then table.insert(bucket or Conns, c) end
	return c
end

local function clearBucket(b)
	for i = #b, 1, -1 do
		local c = b[i]
		if c and c.Connected then pcall(function() c:Disconnect() end) end
		b[i] = nil
	end
end

local function hasKeyword(str)
	if type(str) ~= "string" or str == "" then return false end
	local low = string.lower(str)
	for _, kw in ipairs(Config.Keywords) do
		if string.find(low, kw, 1, true) then return true end
	end
	return false
end

local function looksLikeAssetId(v)
	if type(v) == "string" then
		if string.find(v, "rbxassetid://", 1, true) then return true end
		local digits = v:match("^%d+$")
		if digits and #digits >= 8 and #digits <= 13 then return true end
	elseif type(v) == "number" then
		if v == math.floor(v) and v >= 10000000 and v <= 9999999999999 then
			return true
		end
	end
	return false
end

local function serializeVal(v, depth, seen)
	depth = depth or 0
	seen = seen or {}
	local t = typeof(v)
	if t == "string" then
		local clean = v:gsub("[\r\n]", " ")
		if #clean > 64 then clean = clean:sub(1, 61) .. "..." end
		return string.format("%q", clean)
	elseif t == "number" or t == "boolean" or t == "nil" then
		return tostring(v)
	elseif t == "EnumItem" then
		return tostring(v)
	elseif t == "Instance" then
		local ok, path = pcall(function() return v:GetFullName() end)
		return "<" .. v.ClassName .. ":" .. (ok and path or v.Name) .. ">"
	elseif t == "Vector3" then
		return string.format("V3(%.1f,%.1f,%.1f)", v.X, v.Y, v.Z)
	elseif t == "CFrame" then
		local p = v.Position
		return string.format("CF(%.1f,%.1f,%.1f)", p.X, p.Y, p.Z)
	elseif t == "table" then
		if seen[v] then return "{<cycle>}" end
		if depth >= 2 then return "{...}" end
		seen[v] = true
		local parts = {}
		local n = 0
		for k, val in pairs(v) do
			n += 1
			if n > 10 then
				table.insert(parts, "...")
				break
			end
			local ks = type(k) == "string" and k or ("[" .. tostring(k) .. "]")
			table.insert(parts, ks .. "=" .. serializeVal(val, depth + 1, seen))
		end
		seen[v] = nil
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return "<" .. t .. ">"
end

-- ============================================================================
-- 1) MEMORY TABLE DUMPER (getgc(true))
-- ============================================================================
local function scanGcTables()
	State.GcLines = {}
	if not fnGetGC then
		table.insert(State.GcLines, "getgc(true) недоступен в этом билде Delta")
		return 0
	end

	local ok, gc = pcall(fnGetGC, true)
	if not ok or type(gc) ~= "table" then
		table.insert(State.GcLines, "getgc(true) вернул ошибку")
		return 0
	end

	local visited = 0
	local hits = 0
	for i = 1, #gc do
		local obj = gc[i]
		if type(obj) == "table" and obj ~= Config and obj ~= State and obj ~= Env then
			visited += 1
			if visited > Config.MaxGcTablesToVisit or hits >= Config.MaxGcHits then
				break
			end

			local kwCount = 0
			local idCount = 0
			local keyCount = 0
			local sample = {}

			for k, v in pairs(obj) do
				keyCount += 1
				if keyCount > Config.MaxKeysPerTable then break end

				local kStr = tostring(k)
				local kHit = hasKeyword(kStr)
				local vKw = type(v) == "string" and hasKeyword(v)
				local vId = looksLikeAssetId(v) or looksLikeAssetId(k)

				if kHit or vKw then kwCount += 1 end
				if vId then idCount += 1 end

				if (kHit or vKw or vId) and #sample < 8 then
					table.insert(sample, kStr .. "=" .. serializeVal(v, 1))
				end
			end

			-- Keep tables that look like combat config, animation maps, or counter lists
			if (kwCount >= 2) or (idCount >= 3) or (kwCount >= 1 and idCount >= 1) then
				hits += 1
				table.insert(
					State.GcLines,
					string.format("[GC#%d kw=%d id=%d n=%d] %s", hits, kwCount, idCount, keyCount, table.concat(sample, " | "))
				)
			end
		end
	end
	return hits
end

-- ============================================================================
-- 2) LOADED GUI TREE DUMPER (CombatGUI layout + Mobile buttons)
-- ============================================================================
local function dumpGuiContainer(root, tag, outLines, budget)
	if not root then return end
	for _, child in ipairs(root:GetChildren()) do
		if budget.n >= Config.MaxGuiNodes then return end
		if child:IsA("ScreenGui") and not Config.IgnoreGuiNames[child.Name] and child ~= UiRoot then
			budget.n += 1
			table.insert(outLines, string.format("[%s] ScreenGui %q Enabled=%s", tag, child.Name, tostring(child.Enabled)))
			for _, desc in ipairs(child:GetDescendants()) do
				if budget.n >= Config.MaxGuiNodes then
					table.insert(outLines, "... (GUI cap reached)")
					return
				end
				if desc:IsA("TextButton") or desc:IsA("ImageButton") or desc:IsA("TextLabel") or desc:IsA("Frame") or desc:IsA("ScrollingFrame") then
					local txt = (desc:IsA("TextButton") or desc:IsA("TextLabel")) and desc.Text or ""
					local interesting = (txt ~= "") or desc:IsA("TextButton") or desc:IsA("ImageButton") or hasKeyword(desc.Name)
					if interesting then
						budget.n += 1
						local sz = desc.Size
						local ps = desc.Position
						local cleanTxt = txt:gsub("[\r\n]", " "):sub(1, 36)
						table.insert(outLines, string.format(
							"  %s %q Vis=%s Txt=%q Pos=(%.2f,%d,%.2f,%d) Sz=(%.2f,%d,%.2f,%d)",
							desc.ClassName, desc.Name, tostring(desc.Visible), cleanTxt,
							ps.X.Scale, ps.X.Offset, ps.Y.Scale, ps.Y.Offset,
							sz.X.Scale, sz.X.Offset, sz.Y.Scale, sz.Y.Offset
						))
					end
				end
			end
		end
	end
end

local function scanGuiTrees()
	State.GuiLines = {}
	local budget = { n = 0 }
	if SafeParent ~= CoreGui then
		dumpGuiContainer(SafeParent, "HUI", State.GuiLines, budget)
	end
	dumpGuiContainer(CoreGui, "CoreGui", State.GuiLines, budget)
	local pgui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pgui then
		-- Dump only mobile combat buttons from PlayerGui so we see exact touch button names
		for _, desc in ipairs(pgui:GetDescendants()) do
			if budget.n >= Config.MaxGuiNodes then break end
			if (desc:IsA("TextButton") or desc:IsA("ImageButton")) and desc.Visible then
				local txt = desc:IsA("TextButton") and desc.Text or ""
				if hasKeyword(desc.Name) or hasKeyword(txt) then
					budget.n += 1
					table.insert(State.GuiLines, string.format(
						"[PlayerGuiBtn] %s Path=%q Txt=%q",
						desc.ClassName, desc:GetFullName(), txt:gsub("[\r\n]", " "):sub(1, 28)
					))
				end
			end
		end
	end
	return budget.n
end

-- ============================================================================
-- 3) __namecall HOOK (CAPTURES FireServer PAYLOADS FROM ORIGINAL SCRIPT & GAME)
-- ============================================================================
local function installNamecallHook()
	if State.HookInstalled then
		State.HookActive = true
		return true
	end
	if not fnHookMeta or not fnGetMethod then
		return false
	end

	local oldNc
	local function detour(self, ...)
		if Alive and State.HookActive and Recording then
			local method = fnGetMethod()
			if (method == "FireServer" or method == "InvokeServer")
				and typeof(self) == "Instance"
				and (self:IsA("RemoteEvent") or self:IsA("RemoteFunction")) then
				if #State.NetLines < Config.MaxNetLogs then
					local fromExec = fnCheckCaller and fnCheckCaller() or false
					local rName = self.Name
					if fromExec or hasKeyword(rName) or rName == "Communicate" then
						local args = table.pack(...)
						local parts = {}
						for i = 1, math.min(args.n, 6) do
							parts[i] = serializeVal(args[i], 0)
						end
						local sig = string.format(
							"[%s] %s:%s(%s)",
							fromExec and "EXEC" or "GAME",
							rName,
							method,
							table.concat(parts, ", ")
						)
						if not State.NetSeen[sig] then
							State.NetSeen[sig] = true
							table.insert(State.NetLines, sig)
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
		oldNc = prev
		State.OldNamecall = prev
		State.HookInstalled = true
		State.HookActive = true
		return true
	end
	return false
end

local function removeNamecallHook()
	State.HookActive = false
	if State.HookInstalled and State.OldNamecall and fnHookMeta then
		pcall(fnHookMeta, game, "__namecall", State.OldNamecall)
		State.HookInstalled = false
		State.OldNamecall = nil
	end
end

-- ============================================================================
-- 4) LIVE ANIMATION & LOCAL SOUND CAPTURE
-- ============================================================================
local function logAnim(who, trackObj)
	if not Alive or not Recording or not trackObj or not trackObj.Animation then return end
	if #State.AnimLines >= Config.MaxAnimLogs then return end
	local rawId = tostring(trackObj.Animation.AnimationId or "")
	local id = rawId:match("(%d+)") or rawId
	local key = who .. ":" .. id
	if State.AnimSeen[key] then return end
	State.AnimSeen[key] = true
	table.insert(State.AnimLines, string.format(
		"[Anim] %s id=%s name=%q prio=%s",
		who, id, tostring(trackObj.Name or ""), tostring(trackObj.Priority and trackObj.Priority.Name or "?")
	))
end

local function hookAnimator(player, char)
	if not char then return end
	local bucket = (player == LocalPlayer) and CharConns or (PlayerConns[player] or {})
	if player ~= LocalPlayer then PlayerConns[player] = bucket end
	task.spawn(function()
		local hum = char:WaitForChild("Humanoid", 5)
		if not Alive or not hum then return end
		local anim = hum:FindFirstChildOfClass("Animator") or hum:WaitForChild("Animator", 5)
		if not Alive or not anim then return end
		local tag = (player == LocalPlayer) and "LOCAL" or ("ENEMY:" .. player.Name)
		track(anim.AnimationPlayed:Connect(function(tr) logAnim(tag, tr) end), bucket)
	end)
end

local function hookLocalChar(char)
	clearBucket(CharConns)
	if not char then return end
	hookAnimator(LocalPlayer, char)
	local function watchSound(s)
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
	for _, d in ipairs(char:GetDescendants()) do watchSound(d) end
	track(char.DescendantAdded:Connect(watchSound), CharConns)
end

local function watchEnemy(p)
	if p == LocalPlayer then return end
	if PlayerConns[p] then clearBucket(PlayerConns[p]) end
	PlayerConns[p] = {}
	if p.Character then hookAnimator(p, p.Character) end
	track(p.CharacterAdded:Connect(function(c) hookAnimator(p, c) end), PlayerConns[p])
end

if LocalPlayer.Character then hookLocalChar(LocalPlayer.Character) end
track(LocalPlayer.CharacterAdded:Connect(hookLocalChar))
for _, p in ipairs(Players:GetPlayers()) do watchEnemy(p) end
track(Players.PlayerAdded:Connect(watchEnemy))
track(Players.PlayerRemoving:Connect(function(p)
	if PlayerConns[p] then clearBucket(PlayerConns[p]); PlayerConns[p] = nil end
end))

-- ============================================================================
-- REPORT BUILDER
-- ============================================================================
local function buildReport()
	local out = {
		"=== AERO TSB RUNTIME DUMP ===",
		string.format("PlaceId=%d | Hook=%s | GC=%s", game.PlaceId, tostring(State.HookInstalled), tostring(fnGetGC ~= nil)),
		"",
		"--- NET (FireServer) [" .. #State.NetLines .. "] ---",
		table.concat(State.NetLines, "\n"),
		"",
		"--- GUI TREE [" .. #State.GuiLines .. "] ---",
		table.concat(State.GuiLines, "\n"),
		"",
		"--- GC TABLES [" .. #State.GcLines .. "] ---",
		table.concat(State.GcLines, "\n"),
		"",
		"--- ANIMS [" .. #State.AnimLines .. "] ---",
		table.concat(State.AnimLines, "\n"),
		"",
		"--- LOCAL SOUNDS [" .. #State.SoundLines .. "] ---",
		table.concat(State.SoundLines, "\n"),
	}
	local full = table.concat(out, "\n")
	if #full > Config.MaxReportChars then
		full = full:sub(1, Config.MaxReportChars) .. "\n... [TRUNCATED]"
	end
	return full
end

-- ============================================================================
-- COMPACT TOUCH UI ([DUMP])
-- ============================================================================
local gui = Instance.new("ScreenGui")
gui.Name = "AERO_TSB_DUMPER"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = SafeParent
UiRoot = gui

local pill = Instance.new("TextButton")
pill.Size = UDim2.fromOffset(78, 32)
pill.Position = UDim2.new(1, -94, 0.22, 0)
pill.BackgroundColor3 = Color3.fromRGB(24, 20, 34)
pill.TextColor3 = Color3.fromRGB(255, 195, 70)
pill.Font = Enum.Font.GothamBold
pill.TextSize = 12
pill.Text = "[DUMP]"
pill.AutoButtonColor = false
pill.Parent = gui
local c1 = Instance.new("UICorner"); c1.CornerRadius = UDim.new(0, 9); c1.Parent = pill
local s1 = Instance.new("UIStroke"); s1.Color = Color3.fromRGB(255, 180, 60); s1.Thickness = 1.4; s1.Parent = pill

local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(220, 224)
panel.Position = UDim2.new(1, -234, 0.22, 38)
panel.BackgroundColor3 = Color3.fromRGB(16, 16, 24)
panel.BackgroundTransparency = 0.08
panel.Visible = true
panel.Parent = gui
local c2 = Instance.new("UICorner"); c2.CornerRadius = UDim.new(0, 10); c2.Parent = panel
local s2 = Instance.new("UIStroke"); s2.Color = Color3.fromRGB(65, 58, 84); s2.Thickness = 1.2; s2.Parent = panel

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -14, 0, 26)
status.Position = UDim2.fromOffset(7, 5)
status.BackgroundTransparency = 1
status.Font = Enum.Font.Gotham
status.TextSize = 10
status.TextWrapped = true
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextColor3 = Color3.fromRGB(170, 225, 255)
status.Text = "Запусти CombatGUI, потом жми Dump"
status.Parent = panel
SetStatus = function(m)
	if status and status.Parent then status.Text = tostring(m) end
end

local list = Instance.new("Frame")
list.Size = UDim2.new(1, -12, 1, -36)
list.Position = UDim2.fromOffset(6, 32)
list.BackgroundTransparency = 1
list.Parent = panel
local lay = Instance.new("UIListLayout")
lay.Padding = UDim.new(0, 5)
lay.Parent = list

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

mkBtn("1. Dump GC + GUI Now", Color3.fromRGB(45, 70, 115), function()
	SetStatus("Сканирую GC и GUI...")
	task.defer(function()
		local gcN = scanGcTables()
		local guiN = scanGuiTrees()
		SetStatus(string.format("OK: GC=%d GUI=%d Net=%d Anim=%d", gcN, guiN, #State.NetLines, #State.AnimLines))
	end)
end)

local hookBtn
hookBtn = mkBtn("2. Rec Net/Anim: ON", Color3.fromRGB(24, 96, 76), function(b)
	Recording = not Recording
	b.Text = "2. Rec Net/Anim: " .. (Recording and "ON" or "OFF")
	b.BackgroundColor3 = Recording and Color3.fromRGB(24, 96, 76) or Color3.fromRGB(58, 38, 46)
end)

mkBtn("3. Copy + Save Dump", Color3.fromRGB(115, 78, 28), function()
	local txt = buildReport()
	local saved = {}
	if fnCopy and pcall(fnCopy, txt) then table.insert(saved, "Clipboard") end
	if fnWriteFile and pcall(fnWriteFile, Config.OutputFilename, txt) then
		table.insert(saved, Config.OutputFilename)
	end
	if #saved > 0 then
		SetStatus("Сохранено (" .. #txt .. " ch): " .. table.concat(saved, "+"))
	else
		print(txt)
		SetStatus("Нет setclipboard: выведено в консоль")
	end
end)

mkBtn("Clear Live Logs", Color3.fromRGB(46, 46, 60), function()
	State.NetLines, State.NetSeen = {}, {}
	State.AnimLines, State.AnimSeen = {}, {}
	State.SoundLines, State.SoundSeen = {}, {}
	SetStatus("Логи очищены")
end)

mkBtn("Unload Dumper", Color3.fromRGB(115, 32, 38), function()
	if type(Env.AERO_DUMPER_CLEANUP) == "function" then Env.AERO_DUMPER_CLEANUP() end
end)

-- Touch drag & toggle for [DUMP] pill
local drag, moved, dStart, pStart = false, false, nil, nil
track(pill.InputBegan:Connect(function(inp)
	if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseButton1 then
		drag, moved, dStart, pStart = true, false, inp.Position, pill.Position
	end
end))
track(UserInputService.InputChanged:Connect(function(inp)
	if not drag then return end
	if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseMovement then
		local d = inp.Position - dStart
		if d.Magnitude > 8 then moved = true end
		pill.Position = UDim2.new(pStart.X.Scale, pStart.X.Offset + d.X, pStart.Y.Scale, pStart.Y.Offset + d.Y)
		panel.Position = UDim2.new(pill.Position.X.Scale, pill.Position.X.Offset - 140, pill.Position.Y.Scale, pill.Position.Y.Offset + 38)
	end
end))
track(UserInputService.InputEnded:Connect(function(inp)
	if not drag then return end
	if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseButton1 then
		drag = false
		if not moved then panel.Visible = not panel.Visible end
	end
end))

-- Activate hook on start
local hooked = installNamecallHook()
SetStatus(hooked and "Hook OK | Запускай CombatGUI" or "Без __namecall (GC+GUI+Anim OK)")

-- ============================================================================
-- CLEANUP
-- ============================================================================
Env.AERO_DUMPER_CLEANUP = function()
	if not Alive then return end
	Alive = false
	removeNamecallHook()
	clearBucket(Conns)
	clearBucket(CharConns)
	for p, b in pairs(PlayerConns) do clearBucket(b); PlayerConns[p] = nil end
	if gui and gui.Parent then pcall(function() gui:Destroy() end) end
	Env.AERO_DUMPER_CLEANUP = nil
end
