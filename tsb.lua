-- tsb_combatgui_custom.lua
-- Target: The Strongest Battlegrounds (PlaceId 10449761463) / Delta Executor (Mobile-only)
-- Coordinate system: Roblox Y-up, right-handed, studs, facing via CFrame.LookVector dot.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then return end

local Env = (type(getgenv) == "function" and getgenv()) or _G
if type(Env.AERO_TSB_CG_CLEANUP) == "function" then
	pcall(Env.AERO_TSB_CG_CLEANUP)
end

local fnGetHui = type(gethui) == "function" and gethui or nil
local fnHookMeta = type(hookmetamethod) == "function" and hookmetamethod or nil
local fnGetMethod = type(getnamecallmethod) == "function" and getnamecallmethod or nil
local fnCheckCaller = type(checkcaller) == "function" and checkcaller or nil
local fnNewCClosure = type(newcclosure) == "function" and newcclosure or nil

local SafeParent = CoreGui
if fnGetHui then
	local ok, hui = pcall(fnGetHui)
	if ok and hui then SafeParent = hui end
end

-- ============================================================================
-- SINGLE BUILD-DEPENDENT & TUNING CONFIG
-- ============================================================================
local Config = {
	BuildData = {
		-- Verified on PlaceId 10449761463 via Dump V2:
		PlaceIdVerified = 10449761463,
		CommunicateRemoteName = "Communicate",
		VerifiedM1ComboIds = {
			["17889458563"] = true, ["17889461810"] = true,
			["17889471098"] = true, ["17889290569"] = true,
			["16515503507"] = true, ["16515520431"] = true,
			["16515448089"] = true, ["16552234590"] = true,
		},
		-- Core walk/idle IDs seen in Dump V2 + 7815618175 (seen on 4 players walking; semantic label unverified)
		AnimBlacklist = {
			["7807831448"] = true,
			["14516273501"] = true,
			["180436148"] = true,
			["7815618175"] = true,
		},
		-- Counter names: "prey's peril" verified in Dump V2; remaining keywords from memory, unverified
		CounterKeywords = { "prey's peril", "counter", "split second", "death counter", "peril", "stance" },
		CounterAnimIds = {},

		-- Unverified state attributes/names (from memory, build unknown)
		BlockStateAttrs = { "Blocking", "Block", "IsBlocking" },
		DisableAttrs = { "Ragdoll", "Stunned", "Freeze", "Dead" },
		DisableChildren = { "Ragdoll", "Stun", "Stunned", "Freeze" },

		-- TSB names local sounds literally "Sound" (Dump V2); populate exact ID via [Learn Block Sound]
		BlockHitSoundIds = {},
		-- Optional exact AnimId -> slot (1..4) mapping
		AnimSkillSlotMap = {},
	},

	-- All ranges and timings below are UNCALIBRATED defaults (adjustable in Settings)
	Defaults = {
		M1Range = 14,
		SkillRanges = { 20, 22, 24, 26 }, -- Skills 1, 2, 3, 4 in studs
	},

	Tuning = {
		ScanInterval = 0.05,            -- 20 Hz loop (low CPU/network load)
		MinNetInterval = 0.08,          -- anti-spam rate limit for FireServer
		M1Range = 14,
		SkillRanges = { 20, 22, 24, 26 },
		FacingDotMin = 0.30,
		AutoBlockHold = 0.44,
		BlockRetriggerCd = 0.14,

		EnemyDashRange = 34,
		EnemyDashSpeed = 40,            -- studs/s (front dash or side dash toward us)
		EnemyDashHold = 0.78,
		EnemyDashCd = 0.35,

		CounterWarnRange = 38,
		CounterWarnDuration = 2.0,

		BlockHitContactRange = 14.5,
		BlockHitImpulse = 7.0,          -- studs/s pushback while blocking without HP drop
		M1AfterBlockDelay = 0.045,
		BlockReleaseToM1Gap = 0.03,
		SingleM1Hold = 0.025,           -- short press+release prevents 2nd auto-M1
		SingleM1Cooldown = 0.55,        -- hard lock guarantees strictly 1x M1 (Black Flash window)

		OwnSideDashEnemyRange = 22,
		OwnSideDashM1Delay = 0.14,
		OwnSideDashCd = 0.65,
		OwnSideDashFallbackSpeed = 35,  -- used only if __namecall hook is unavailable

		TeleportBackOffset = 3.5,
		MaxValidCoord = 1e6,
	},

	Features = {
		AutoBlock = true,
		AutoBlockOnlyTarget = false,
		CounterNotifier = true,
		M1AfterBlock = true,            -- STRICTLY 1x M1 after confirmed block hit
		M1AfterEnemyDash = true,        -- block enemy dash/side dash -> 1x M1 ONLY if they hit block
		AutoM1AfterSideDash = true,     -- 1x M1 after OUR side dash (Q+A / Q+D)
	},

	TargetUserId = nil, -- nil = ALL / Nearest
}

-- ============================================================================
-- LIFECYCLE & SAFE HELPERS
-- ============================================================================
local Alive = true
local Conns, LocalCharConns, PlayerConns = {}, {}, {}
local SetStatus = function(_) end
local ShowCounterBanner = function(_) end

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

local function isFinite(n)
	return type(n) == "number" and n == n and math.abs(n) < Config.Tuning.MaxValidCoord
end

local function validVec3(v)
	return typeof(v) == "Vector3" and isFinite(v.X) and isFinite(v.Y) and isFinite(v.Z)
end

local function numId(str)
	return type(str) == "string" and (str:match("(%d+)") or str) or ""
end

local function hasWord(str, list)
	if type(str) ~= "string" or str == "" then return false end
	local low = string.lower(str)
	for _, w in ipairs(list) do
		if string.find(low, w, 1, true) then return true end
	end
	return false
end

local function getParts(p)
	local c = p and p.Character
	if not c or not c.Parent then return nil, nil, nil end
	local h = c:FindFirstChildOfClass("Humanoid")
	local r = c:FindFirstChild("HumanoidRootPart")
	if not h or not r or h.Health <= 0 or not validVec3(r.Position) then return nil, nil, nil end
	return c, h, r
end

local function isDisabled(c, h)
	if not c or not h or h.Health <= 0 then return true end
	local st = h:GetState()
	if st == Enum.HumanoidStateType.Dead or st == Enum.HumanoidStateType.Physics then return true end
	for _, a in ipairs(Config.BuildData.DisableAttrs) do
		if c:GetAttribute(a) == true then return true end
	end
	for _, n in ipairs(Config.BuildData.DisableChildren) do
		if c:FindFirstChild(n) then return true end
	end
	return false
end

local function isManualBlockAttr(c)
	if not c then return false end
	for _, a in ipairs(Config.BuildData.BlockStateAttrs) do
		if c:GetAttribute(a) == true then return true end
		local ch = c:FindFirstChild(a)
		if ch then
			if ch:IsA("BoolValue") then
				if ch.Value then return true end
			else
				return true
			end
		end
	end
	return false
end

local function findNearestEnemy(maxRange)
	local _, _, lR = getParts(LocalPlayer)
	if not lR then return nil, math.huge end
	local bestP, bestD = nil, maxRange or math.huge
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LocalPlayer then
			local eC, eH, eR = getParts(p)
			if eC and eH and eR and not isDisabled(eC, eH) then
				local d = (eR.Position - lR.Position).Magnitude
				if d < bestD then
					bestD = d
					bestP = p
				end
			end
		end
	end
	return bestP, bestD
end

-- ============================================================================
-- VERIFIED MOBILE-SAFE NETWORK INPUT (Communicate:FireServer, NO PC EMULATION)
-- ============================================================================
local Net = {
	LastSendTime = 0,
	ManualBlockKeyHeld = false,
	HookInstalled = false,
	OldNamecall = nil,
}

local function getAimMouseCFrame()
	local _, _, lR = getParts(LocalPlayer)
	if not lR then return CFrame.new() end
	local tgt = Config.TargetUserId and Players:GetPlayerByUserId(Config.TargetUserId) or nil
	if tgt then
		local _, _, tR = getParts(tgt)
		if tR and (tR.Position - lR.Position).Magnitude <= 28 then
			return CFrame.new(tR.Position)
		end
	end
	local nearP = findNearestEnemy(22)
	if nearP then
		local _, _, nR = getParts(nearP)
		if nR then return CFrame.new(nR.Position) end
	end
	return CFrame.new(lR.Position + lR.CFrame.LookVector * 8)
end

local function sendCommunicate(payload, isRelease)
	local now = os.clock()
	if not isRelease and (now - Net.LastSendTime) < Config.Tuning.MinNetInterval then
		return false
	end
	local c = LocalPlayer.Character
	if not c then return false end
	local rem = c:FindFirstChild(Config.BuildData.CommunicateRemoteName)
	if rem and rem:IsA("RemoteEvent") then
		Net.LastSendTime = now
		return pcall(function() rem:FireServer(payload) end)
	end
	return false
end

local function netBlockDown()
	return sendCommunicate({
		Tick = 1,
		Goal = "KeyPress",
		Key = Enum.KeyCode.F,
		MousePos = getAimMouseCFrame(),
	}, false)
end

local function netBlockUp()
	return sendCommunicate({
		Goal = "KeyRelease",
		Key = Enum.KeyCode.F,
		Tick = 1,
	}, true)
end

-- Sends STRICTLY ONE Mobile M1 (short press + immediate release prevents 2nd auto-M1)
local function netSingleM1()
	local ok = sendCommunicate({
		Tick = 1,
		Mobile = true,
		Goal = "LeftClick",
		MousePos = getAimMouseCFrame(),
	}, true)
	if ok then
		task.delay(Config.Tuning.SingleM1Hold, function()
			if Alive then
				sendCommunicate({
					Mobile = true,
					Goal = "LeftClickRelease",
					Tick = 1,
				}, true)
			end
		end)
	end
	return ok
end

-- ============================================================================
-- COMBAT ENGINE
-- ============================================================================
local Combat = {
	AutoBlocking = false,
	BlockReason = "None", -- "Auto" | "Dash" | "Manual" | "None"
	BlockSource = nil,
	BlockExpire = 0,
	LastBlockEnd = 0,
	HpAtBlock = 100,
	BlockBroken = false,

	M1ConsumedThisBlock = false,
	PendingM1 = false,
	LastM1Time = 0,

	LastDashBlockBy = {},
	LastOwnSideDashM1 = 0,
	PrevLocalVelXZ = Vector3.zero,
	PrevManualBlock = false,

	LearningBlockSound = false,
	LastEnemyAnimId = "",
	CounterWarnUntil = 0,
}

local function isBlockingNow()
	local c = LocalPlayer.Character
	return Combat.AutoBlocking or Net.ManualBlockKeyHeld or isManualBlockAttr(c)
end

local function stopAutoBlock()
	if not Combat.AutoBlocking then return end
	Combat.AutoBlocking = false
	Combat.LastBlockEnd = os.clock()
	netBlockUp()
end

local function startAutoBlock(reason, attacker, holdSec)
	local now = os.clock()
	local c, h = getParts(LocalPlayer)
	if not c or not h or isDisabled(c, h) then return false end

	if Combat.AutoBlocking then
		if reason == "Dash" then
			Combat.BlockReason = "Dash"
			Combat.BlockSource = attacker
		end
		Combat.BlockExpire = math.max(Combat.BlockExpire, now + holdSec)
		return true
	end

	if (now - Combat.LastBlockEnd) < Config.Tuning.BlockRetriggerCd then return false end
	if not netBlockDown() then return false end

	Combat.AutoBlocking = true
	Combat.BlockReason = reason
	Combat.BlockSource = attacker
	Combat.BlockExpire = now + holdSec
	Combat.HpAtBlock = h.Health
	Combat.BlockBroken = false
	Combat.M1ConsumedThisBlock = false
	return true
end

local function fireSingleM1AfterHit(tag)
	if Combat.M1ConsumedThisBlock or Combat.PendingM1 or Combat.BlockBroken then return end
	local now = os.clock()
	if (now - Combat.LastM1Time) < Config.Tuning.SingleM1Cooldown then return end

	local reason = Combat.BlockReason
	if not Combat.AutoBlocking and isBlockingNow() then reason = "Manual" end

	if reason == "Dash" then
		if not Config.Features.M1AfterEnemyDash then return end
	else
		if not Config.Features.M1AfterBlock then return end
	end

	-- Atomic single-shot lock: strictly ONE M1 per confirmed block impact
	Combat.M1ConsumedThisBlock = true
	Combat.PendingM1 = true
	Combat.LastM1Time = now

	task.spawn(function()
		task.wait(Config.Tuning.M1AfterBlockDelay)
		if not Alive then Combat.PendingM1 = false return end
		local c, h = getParts(LocalPlayer)
		if not c or not h or isDisabled(c, h) or Combat.BlockBroken then
			Combat.PendingM1 = false
			return
		end
		if Combat.AutoBlocking then
			stopAutoBlock()
			task.wait(Config.Tuning.BlockReleaseToM1Gap)
		end
		local c2, h2 = getParts(LocalPlayer)
		if Alive and c2 and h2 and not isDisabled(c2, h2) and not Combat.BlockBroken then
			if netSingleM1() then
				Combat.LastM1Time = os.clock()
				SetStatus("1x M1 (" .. reason .. "/" .. tag .. ")")
			end
		end
		Combat.PendingM1 = false
	end)
end

local function triggerOwnSideDashM1()
	if not Alive or not Config.Features.AutoM1AfterSideDash then return end
	local now = os.clock()
	if (now - Combat.LastOwnSideDashM1) < Config.Tuning.OwnSideDashCd then return end
	if (now - Combat.LastM1Time) < Config.Tuning.SingleM1Cooldown then return end

	local nearEnemy = findNearestEnemy(Config.Tuning.OwnSideDashEnemyRange)
	if not nearEnemy then return end

	Combat.LastOwnSideDashM1 = now
	Combat.LastM1Time = now
	task.delay(Config.Tuning.OwnSideDashM1Delay, function()
		if not Alive then return end
		local c, h = getParts(LocalPlayer)
		if c and h and not isDisabled(c, h) and not isBlockingNow() then
			if netSingleM1() then
				Combat.LastM1Time = os.clock()
				SetStatus("1x M1 (Own SideDash)")
			end
		end
	end)
end

local function doTeleport()
	local lC, lH, lR = getParts(LocalPlayer)
	if not lC or not lH or not lR or isDisabled(lC, lH) then return end
	local tgt = Config.TargetUserId and Players:GetPlayerByUserId(Config.TargetUserId) or nil
	if not tgt then tgt = findNearestEnemy(math.huge) end
	if not tgt then SetStatus("TP: нет целей") return end
	local _, _, tR = getParts(tgt)
	if not tR then SetStatus("TP: цель недоступна") return end
	local dest = tR.Position - tR.CFrame.LookVector * Config.Tuning.TeleportBackOffset
	if validVec3(dest) then
		lR.CFrame = CFrame.lookAt(dest, tR.Position)
		SetStatus("TP -> " .. tgt.DisplayName)
	end
end

-- ============================================================================
-- LIGHTWEIGHT __namecall OBSERVER (OWN SIDE DASH A/D + MANUAL BLOCK F)
-- ============================================================================
local function installNamecallObserver()
	if Net.HookInstalled or not fnHookMeta or not fnGetMethod then return false end
	local oldNc
	local function detour(self, ...)
		if Alive and fnCheckCaller and not fnCheckCaller() then
			if fnGetMethod() == "FireServer" and typeof(self) == "Instance" and self.Name == Config.BuildData.CommunicateRemoteName then
				local p = ...
				if type(p) == "table" then
					if p.Goal == "KeyPress" then
						if p.Key == Enum.KeyCode.Q and (p.Dash == Enum.KeyCode.A or p.Dash == Enum.KeyCode.D) then
							task.defer(triggerOwnSideDashM1)
						elseif p.Key == Enum.KeyCode.F then
							Net.ManualBlockKeyHeld = true
						end
					elseif p.Goal == "KeyRelease" and p.Key == Enum.KeyCode.F then
						Net.ManualBlockKeyHeld = false
					end
				end
			end
		end
		return oldNc(self, ...)
	end
	local wrapped = fnNewCClosure and fnNewCClosure(detour) or detour
	local ok, prev = pcall(fnHookMeta, game, "__namecall", wrapped)
	if ok and type(prev) == "function" then
		oldNc, Net.OldNamecall, Net.HookInstalled = prev, prev, true
		return true
	end
	return false
end

local function removeNamecallObserver()
	if Net.HookInstalled and Net.OldNamecall and fnHookMeta then
		pcall(fnHookMeta, game, "__namecall", Net.OldNamecall)
		Net.HookInstalled, Net.OldNamecall = false, nil
	end
end

-- ============================================================================
-- LOCAL CHARACTER HOOKS (BLOCK SOUND LEARNING + HP BREAK CHECK)
-- ============================================================================
local function hookLocalSound(snd)
	if not snd or not snd:IsA("Sound") then return end
	local function onPlay()
		if not Alive then return end
		local sid = numId(snd.SoundId)
		if sid == "" then return end
		if Combat.LearningBlockSound and isBlockingNow() then
			Config.BuildData.BlockHitSoundIds[sid] = true
			Combat.LearningBlockSound = false
			SetStatus("Block Sound ID: " .. sid)
			return
		end
		if isBlockingNow() and not Combat.BlockBroken and Config.BuildData.BlockHitSoundIds[sid] then
			fireSingleM1AfterHit("Snd")
		end
	end
	track(snd.Played:Connect(onPlay), LocalCharConns)
end

local function bindLocalChar(char)
	clearBucket(LocalCharConns)
	Combat.AutoBlocking = false
	Combat.BlockBroken = false
	Combat.M1ConsumedThisBlock = false
	Combat.PendingM1 = false
	Net.ManualBlockKeyHeld = false
	if not char then return end

	local hum = char:WaitForChild("Humanoid", 5)
	if hum then
		Combat.HpAtBlock = hum.Health
		track(hum.HealthChanged:Connect(function(hp)
			if isBlockingNow() and hp < (Combat.HpAtBlock - 0.5) then
				Combat.BlockBroken = true
			end
		end), LocalCharConns)
	end
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("Sound") then hookLocalSound(d) end
	end
	track(char.DescendantAdded:Connect(function(d)
		if Alive and d:IsA("Sound") then hookLocalSound(d) end
	end), LocalCharConns)
end

-- ============================================================================
-- ENEMY ANIMATIONS & COUNTER NOTIFIER (ALL CHARS INCL. UNDYING HERO)
-- ============================================================================
local function resolveSkillRangeForEnemy(enemy, eChar, animId, trackObj)
	if Config.BuildData.VerifiedM1ComboIds[animId] then
		return Config.Tuning.M1Range
	end
	local mappedSlot = Config.BuildData.AnimSkillSlotMap[animId]
	if mappedSlot and Config.Tuning.SkillRanges[mappedSlot] then
		return Config.Tuning.SkillRanges[mappedSlot]
	end

	-- If enemy currently holds a Tool, match its hotbar slot 1..4 if possible
	local equippedTool = eChar:FindFirstChildOfClass("Tool")
	if equippedTool then
		local bp = enemy:FindFirstChildOfClass("Backpack")
		local slotIdx = 1
		if bp then
			local tools = {}
			for _, t in ipairs(bp:GetChildren()) do
				if t:IsA("Tool") then table.insert(tools, t.Name) end
			end
			table.insert(tools, equippedTool.Name)
			table.sort(tools)
			for idx, nm in ipairs(tools) do
				if nm == equippedTool.Name then slotIdx = math.clamp(idx, 1, 4) break end
			end
		end
		return Config.Tuning.SkillRanges[slotIdx]
	end

	local pr = trackObj.Priority
	if pr == Enum.AnimationPriority.Action then
		return Config.Tuning.M1Range
	elseif pr == Enum.AnimationPriority.Action2 then
		return Config.Tuning.SkillRanges[1]
	elseif pr == Enum.AnimationPriority.Action3 then
		return math.max(Config.Tuning.SkillRanges[2], Config.Tuning.SkillRanges[3])
	elseif pr == Enum.AnimationPriority.Action4 then
		return math.max(Config.Tuning.SkillRanges[1], Config.Tuning.SkillRanges[2], Config.Tuning.SkillRanges[3], Config.Tuning.SkillRanges[4])
	end
	return nil
end

local function onEnemyAnim(enemy, trackObj)
	if not Alive or not trackObj or not trackObj.Animation then return end
	local animId = numId(trackObj.Animation.AnimationId)
	if animId == "" or Config.BuildData.AnimBlacklist[animId] then return end

	local lC, lH, lR = getParts(LocalPlayer)
	local eC, eH, eR = getParts(enemy)
	if not lC or not eC or isDisabled(lC, lH) or isDisabled(eC, eH) then return end

	local diff = lR.Position - eR.Position
	local dist = diff.Magnitude
	if dist < 1e-3 or not isFinite(dist) then return end

	if dist <= Config.Tuning.CounterWarnRange then
		Combat.LastEnemyAnimId = animId
	end

	if Config.Features.CounterNotifier and dist <= Config.Tuning.CounterWarnRange then
		local aName = trackObj.Name or ""
		if Config.BuildData.CounterAnimIds[animId] or hasWord(aName, Config.BuildData.CounterKeywords) then
			ShowCounterBanner("COUNTER: " .. enemy.DisplayName .. "!")
			return
		end
	end

	if not Config.Features.AutoBlock then return end
	if Config.Features.AutoBlockOnlyTarget and Config.TargetUserId and enemy.UserId ~= Config.TargetUserId then return end

	local facing = eR.CFrame.LookVector:Dot(diff / dist)
	if facing < Config.Tuning.FacingDotMin then return end

	local reqRange = resolveSkillRangeForEnemy(enemy, eC, animId, trackObj)
	if reqRange and dist <= reqRange then
		startAutoBlock("Auto", enemy, Config.Tuning.AutoBlockHold)
	end
end

local function hookEnemyChar(p, char)
	if not p or p == LocalPlayer or not char then return end
	local b = PlayerConns[p]
	if not b then b = {}; PlayerConns[p] = b end

	
