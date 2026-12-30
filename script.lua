--[[ Rivals — ESP + Aimbot + Silent Aim + Triggerbot + Rapid Fire / No Recoil / No Spread  (v7)
     Load with: loadstring(game:HttpGet("https://raw.githubusercontent.com/lastg-code/dwd/refs/heads/main/script.lua", true))()

     v7 crash fixes:
       * Never require Rivals' PlayerScripts controllers (that caused the infinite
         "Cannot require a RobloxScript module" error spam and the memory blow-up).
       * ItemLibrary is required at most ONCE; if it fails, weapon mods quietly do nothing.
       * Rapid Fire no longer forces 0.02s cooldowns (50 shots/sec flooded effects);
         it now caps at ~2x fire rate with a 0.07s floor.
       * Prediction uses a Lead slider instead of reading FighterController.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer

local AIM_PART_OPTIONS = {
    { label = "Head",  names = { "PhysicalHitboxHead", "HitboxHead", "Head" } },
    { label = "Body",  names = { "PhysicalHitboxBody", "HitboxBody", "UpperTorso", "Torso", "LowerTorso", "HumanoidRootPart" } },
    { label = "Root",  names = { "HumanoidRootPart" } },
    { label = "L.Arm", names = { "LeftUpperArm", "Left Arm" } },
    { label = "R.Arm", names = { "RightUpperArm", "Right Arm" } },
    { label = "L.Leg", names = { "LeftUpperLeg", "Left Leg" } },
    { label = "R.Leg", names = { "RightUpperLeg", "Right Leg" } },
}

local state = {
    aimEnabled = false,
    aimUseMouse = true,
    aimFov = 220,
    aimRange = 250,
    aimSmoothing = 18,
    aimGain = 35,
    aimPartIndex = 1,
    prediction = true,
    leadMs = 120,
    silentEnabled = false,
    silentFov = 150,
    silentRange = 200,
    triggerEnabled = false,
    triggerRange = 80,
    triggerFov = 30,
    triggerDelay = 100,
    espEnabled = false,
    espRange = 500,
    showTeammates = true,
    ignoreFriends = true,
    rapidFire = false,
    noRecoil = false,
    noSpread = false,
}

local ENEMY_COLOR = Color3.fromRGB(255, 70, 70)
local TEAM_COLOR = Color3.fromRGB(70, 255, 120)

local hasMouseMoveRel = type(mousemoverel) == "function"

--------------------------------------------------------------------
-- game modules (Rivals internals)
--
-- IMPORTANT: never require anything under PlayerScripts (FighterController,
-- MechanicsController, PlayerDataController, ...). From an executor thread
-- those modules fail with "Cannot require a RobloxScript module from a
-- non RobloxScript context", and retrying re-runs their code every time,
-- flooding the console and leaking memory until the client crashes.
--
-- ItemLibrary is plain data on ReplicatedStorage, so it is tried exactly
-- once. If it fails we simply run without the weapon-mod features.
--------------------------------------------------------------------
local itemLibraryCache = nil
local itemLibraryTried = false

local function getItemLibrary()
    if itemLibraryTried then return itemLibraryCache end
    itemLibraryTried = true

    local ok, res = pcall(function()
        local modules = ReplicatedStorage:FindFirstChild("Modules")
        local module = modules and modules:FindFirstChild("ItemLibrary")
        if not module or not module:IsA("ModuleScript") then return nil end
        return require(module)
    end)

    if ok and type(res) == "table" then
        itemLibraryCache = res
        return res
    end
    itemLibraryCache = nil
    return nil
end

local function statRoots()
    local lib = getItemLibrary()
    if type(lib) ~= "table" then return nil end
    local roots = { lib }
    for _, key in ipairs({ "Items", "Weapons", "Info", "Data", "Library" }) do
        if type(lib[key]) == "table" then
            roots[#roots + 1] = lib[key]
        end
    end
    return roots
end

--------------------------------------------------------------------
-- teammate detection (Rivals uses the "TeamID" attribute)
--------------------------------------------------------------------
local friendCache = {}
local teamCache = {}

local function isFriend(player)
    local cached = friendCache[player.UserId]
    if cached ~= nil then return cached end

    friendCache[player.UserId] = false
    task.spawn(function()
        local ok, res = pcall(function()
            return LocalPlayer:IsFriendsWith(player.UserId)
        end)
        if ok then
            friendCache[player.UserId] = res
        end
    end)
    return false
end

local TEAM_ATTRS = { "TeamID", "TeamId", "Team", "TeamName", "TeamIndex", "team", "teamId", "Side", "side" }
local TEAM_VALUES = { "Team", "TeamId", "TeamName", "TeamValue" }

local function readTeamKey(player)
    local char = player.Character
    local sources = { player }
    if char then
        sources[#sources + 1] = char
    end

    for _, inst in ipairs(sources) do
        for _, attr in ipairs(TEAM_ATTRS) do
            local ok, v = pcall(function() return inst:GetAttribute(attr) end)
            if ok and v ~= nil and v ~= "" then
                return attr .. "=" .. tostring(v)
            end
        end
    end

    if player.Team ~= nil then
        return "Team:" .. tostring(player.Team.Name)
    end

    for _, container in ipairs(sources) do
        for _, name in ipairs(TEAM_VALUES) do
            local v = container:FindFirstChild(name)
            if v and v:IsA("ValueBase") then
                return name .. "=" .. tostring(v.Value)
            end
        end
    end

    return nil
end

local function getTeamKey(player)
    local now = os.clock()
    local c = teamCache[player]
    if c and c.char == player.Character and (now - c.time) < 1 then
        return c.key
    end
    local key = readTeamKey(player)
    teamCache[player] = { key = key, time = now, char = player.Character }
    return key
end

local function isTeammate(player)
    if player == LocalPlayer then return false end

    local mine = getTeamKey(LocalPlayer)
    if mine ~= nil then
        local theirs = getTeamKey(player)
        if theirs ~= nil and theirs == mine then
            return true
        end
    end

    if state.ignoreFriends and isFriend(player) then
        return true
    end

    return false
end

local function isEnemy(player)
    if player == LocalPlayer then return false end
    return not isTeammate(player)
end

--------------------------------------------------------------------
-- targeting helpers
--------------------------------------------------------------------
local function getAimPart(player)
    local char = player.Character
    if not char then return nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return nil end

    local option = AIM_PART_OPTIONS[state.aimPartIndex] or AIM_PART_OPTIONS[1]
    for _, partName in ipairs(option.names) do
        local p = char:FindFirstChild(partName)
        if p and p:IsA("BasePart") then
            return p
        end
    end

    local head = char:FindFirstChild("Head")
    if head then return head end
    return char:FindFirstChild("HumanoidRootPart")
end

local function getTargetVelocity(part)
    local vel = part.AssemblyLinearVelocity
    if typeof(vel) == "Vector3" and vel.Magnitude >= 1.5 then return vel end
    local char = part:FindFirstAncestorOfClass("Model")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if root then
        vel = root.AssemblyLinearVelocity
        if typeof(vel) == "Vector3" then return vel end
    end
    return Vector3.zero
end

local function getAimPosition(part)
    local pos = part.Position
    if not state.prediction then return pos end

    local vel = getTargetVelocity(part)
    if vel.Magnitude < 1.5 then return pos end

    -- Lead time = half the network ping + a user-tunable bullet flight time.
    -- (No controller access needed, so this can never trigger the module crash.)
    local ping = 0
    pcall(function() ping = LocalPlayer:GetNetworkPing() end)
    if type(ping) ~= "number" or ping < 0 then ping = 0 end
    if ping > 1 then ping = ping / 1000 end
    ping = math.clamp(ping, 0, 0.25)

    local t = ping * 0.5 + state.leadMs / 1000
    t = math.clamp(t, 0, 0.5)

    return pos + vel * t
end

--------------------------------------------------------------------
-- line of sight (only visible enemies; ignores ESP)
--------------------------------------------------------------------
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local function isVisible(part, char)
    local cam = workspace.CurrentCamera
    if not cam then return false end

    local origin = cam.CFrame.Position
    local delta = part.Position - origin
    local dist = delta.Magnitude
    if dist < 2 then return true end
    local dir = delta / dist

    local exclude = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then
            exclude[#exclude + 1] = p.Character
        end
    end
    if char then
        exclude[#exclude + 1] = char
    end

    local remaining = dist

    for _ = 1, 12 do
        if remaining <= 1 then return true end

        rayParams.FilterDescendantsInstances = exclude
        local hit = workspace:Raycast(origin, dir * remaining, rayParams)

        if not hit or not hit.Instance then return true end

        local inst = hit.Instance
        if inst.CanCollide or inst.Transparency < 0.9 then
            return false
        end

        exclude[#exclude + 1] = inst
        local advance = (hit.Position - origin).Magnitude
        if advance < 0.01 then advance = 0.01 end
        origin = origin + dir * (advance + 0.05)
        remaining = remaining - advance - 0.05
    end

    return true
end

--------------------------------------------------------------------
-- ESP
--------------------------------------------------------------------
local espObjects = {}

local function clearEsp(player)
    local e = espObjects[player]
    if not e then return end
    if e.highlight then e.highlight:Destroy() end
    if e.billboard then e.billboard:Destroy() end
    espObjects[player] = nil
end

local function createEsp(player, char, part)
    local hl = Instance.new("Highlight")
    hl.Name = "MyScript_ESP"
    hl.FillTransparency = 0.45
    hl.OutlineTransparency = 0
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    hl.Adornee = char
    hl.Parent = char

    local bb = Instance.new("BillboardGui")
    bb.Name = "MyScript_ESP_Label"
    bb.Size = UDim2.fromOffset(180, 28)
    bb.StudsOffset = Vector3.new(0, 2.2, 0)
    bb.AlwaysOnTop = true
    bb.Adornee = part

    local txt = Instance.new("TextLabel")
    txt.Size = UDim2.fromScale(1, 1)
    txt.BackgroundTransparency = 1
    txt.Font = Enum.Font.GothamBold
    txt.TextSize = 14
    txt.TextStrokeTransparency = 0
    txt.TextColor3 = Color3.fromRGB(255, 255, 255)
    txt.Parent = bb

    bb.Parent = char

    local e = { char = char, highlight = hl, billboard = bb, label = txt }
    espObjects[player] = e
    return e
end

local function updateEsp()
    local stale = {}
    for player, e in pairs(espObjects) do
        if not state.espEnabled
            or player.Character ~= e.char
            or not getAimPart(player) then
            stale[#stale + 1] = player
        end
    end
    for _, player in ipairs(stale) do
        clearEsp(player)
    end

    if not state.espEnabled then return end

    local cam = workspace.CurrentCamera
    local camPos = cam and cam.CFrame.Position or Vector3.zero

    for _, player in ipairs(Players:GetPlayers()) do
        if player ~= LocalPlayer then
            local show = isEnemy(player) or (state.showTeammates and isTeammate(player))
            local char = player.Character
            local part = show and getAimPart(player) or nil

            if char and part then
                local dist = (camPos - part.Position).Magnitude
                if dist <= state.espRange then
                    local e = espObjects[player]
                    if not e then
                        e = createEsp(player, char, part)
                    end
                    e.highlight.FillColor = isTeammate(player) and TEAM_COLOR or ENEMY_COLOR
                    e.label.Text = string.format("%s  [%dm]", player.DisplayName, math.floor(dist + 0.5))
                else
                    clearEsp(player)
                end
            else
                clearEsp(player)
            end
        end
    end
end

RunService.RenderStepped:Connect(updateEsp)

--------------------------------------------------------------------
-- target search (shared by aimbot/silent aim/triggerbot) — visible enemies only
--------------------------------------------------------------------
local function findTarget(maxFovPx, maxRange)
    local cam = workspace.CurrentCamera
    if not cam then return nil end

    local vp = cam.ViewportSize
    local center = Vector2.new(vp.X / 2, vp.Y / 2)
    local camPos = cam.CFrame.Position

    local bestPart, bestDist = nil, maxFovPx

    for _, player in ipairs(Players:GetPlayers()) do
        if isEnemy(player) then
            local part = getAimPart(player)
            if part then
                local distStuds = (camPos - part.Position).Magnitude
                if distStuds <= maxRange then
                    local screenPos, onScreen = cam:WorldToViewportPoint(part.Position)
                    if onScreen and screenPos.Z > 0 then
                        local d = (Vector2.new(screenPos.X, screenPos.Y) - center).Magnitude
                        if d < bestDist and isVisible(part, player.Character) then
                            bestDist = d
                            bestPart = part
                        end
                    end
                end
            end
        end
    end

    return bestPart
end

--------------------------------------------------------------------
-- Aimbot
--------------------------------------------------------------------
local aimRemX, aimRemY = 0, 0

local function mouseAimStep()
    if not state.aimEnabled then return end
    if not (state.aimUseMouse and hasMouseMoveRel) then return end

    local cam = workspace.CurrentCamera
    if not cam then return end

    local target = findTarget(state.aimFov, state.aimRange)
    if not target then
        aimRemX, aimRemY = 0, 0
        return
    end

    local aimPos = getAimPosition(target)
    local screenPos, onScreen = cam:WorldToViewportPoint(aimPos)
    if not onScreen or screenPos.Z <= 0 then return end

    local mousePos = UserInputService:GetMouseLocation()
    local dx = screenPos.X - mousePos.X
    local dy = screenPos.Y - mousePos.Y
    if math.abs(dx) < 0.5 and math.abs(dy) < 0.5 then return end

    local gain = state.aimGain / 100
    aimRemX = aimRemX + dx * gain
    aimRemY = aimRemY + dy * gain

    local mx = math.round(aimRemX)
    local my = math.round(aimRemY)
    if mx ~= 0 or my ~= 0 then
        mousemoverel(mx, my)
        aimRemX = aimRemX - mx
        aimRemY = aimRemY - my
    end
end

RunService.RenderStepped:Connect(mouseAimStep)

local function aimStep(dt)
    if not state.aimEnabled then return end
    if state.aimUseMouse and hasMouseMoveRel then return end

    local cam = workspace.CurrentCamera
    if not cam then return end

    local target = findTarget(state.aimFov, state.aimRange)
    if not target then return end

    local aimPos = getAimPosition(target)
    local desired = CFrame.lookAt(cam.CFrame.Position, aimPos)
    local alpha = 1 - math.exp(-state.aimSmoothing * dt)
    cam.CFrame = cam.CFrame:Lerp(desired, alpha)
end

RunService:BindToRenderStep(
    "MyScript_Aim",
    Enum.RenderPriority.Camera.Value + 1,
    aimStep
)

--------------------------------------------------------------------
-- Silent Aim (camera snaps only at the instant of firing, then restores)
--------------------------------------------------------------------
local silentSavedCFrame = nil
local silentRestoreAt = 0

local function silentAimSnap()
    if not state.silentEnabled then return end
    local cam = workspace.CurrentCamera
    if not cam then return end

    local target = findTarget(state.silentFov, state.silentRange)
    if not target then return end

    local aimPos = getAimPosition(target)
    if silentSavedCFrame == nil then
        silentSavedCFrame = cam.CFrame
    end
    cam.CFrame = CFrame.lookAt(cam.CFrame.Position, aimPos)
    silentRestoreAt = os.clock() + 0.07
end

RunService.RenderStepped:Connect(function()
    if silentSavedCFrame ~= nil and os.clock() >= silentRestoreAt then
        local cam = workspace.CurrentCamera
        if cam then
            cam.CFrame = silentSavedCFrame
        end
        silentSavedCFrame = nil
    end
end)

UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if gameProcessed then return end
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        silentAimSnap()
    end
end)

--------------------------------------------------------------------
-- Triggerbot
--------------------------------------------------------------------
local hasMouse1 = type(mouse1press) == "function" and type(mouse1release) == "function"

local vim
pcall(function()
    vim = game:GetService("VirtualInputManager")
end)

local function mouseDown()
    if hasMouse1 then
        mouse1press()
        return true
    end
    if vim then
        return pcall(function()
            vim:SendMouseButtonEvent(0, 0, 0, true, game, 0)
        end)
    end
    return false
end

local function mouseUp()
    if hasMouse1 then
        mouse1release()
        return true
    end
    if vim then
        return pcall(function()
            vim:SendMouseButtonEvent(0, 0, 0, false, game, 0)
        end)
    end
    return false
end

task.spawn(function()
    local nextShot = 0
    while true do
        task.wait(0.01)
        if state.triggerEnabled and os.clock() >= nextShot then
            local target = findTarget(state.triggerFov, state.triggerRange)
            if target then
                if state.silentEnabled then
                    silentAimSnap()
                end
                mouseDown()
                task.wait(0.025)
                mouseUp()
                nextShot = os.clock() + state.triggerDelay / 1000
            end
        end
    end
end)

--------------------------------------------------------------------
-- Weapon mods: Rapid Fire / No Recoil / No Spread (ItemLibrary stats)
--------------------------------------------------------------------
local originalStatValues = setmetatable({}, { __mode = "k" })
local modsEverUsed = false

local RAPID_FACTOR = 0.5     -- cooldown multiplier while Rapid Fire is on
local RAPID_MIN = 0.07       -- never go below 70 ms (prevents effect/remote flooding)

local function keyLower(k)
    return string.lower(tostring(k))
end

local function isRapidKey(k)
    local s = keyLower(k)
    if s:find("reload", 1, true) or s:find("equip", 1, true)
        or s:find("aim", 1, true) or s:find("draw", 1, true) then
        return false
    end
    return s:find("cooldown", 1, true) ~= nil
        or s:find("firedelay", 1, true) ~= nil
        or s:find("shotdelay", 1, true) ~= nil
        or s:find("fireinterval", 1, true) ~= nil
        or s:find("shotinterval", 1, true) ~= nil
end

local function isRecoilKey(k)
    local s = keyLower(k)
    return s:find("recoil", 1, true) ~= nil
        or s:find("kick", 1, true) ~= nil
        or s:find("shake", 1, true) ~= nil
        or s:find("camerasway", 1, true) ~= nil
end

local function isSpreadKey(k)
    local s = keyLower(k)
    return s:find("spread", 1, true) ~= nil
        or s:find("bloom", 1, true) ~= nil
        or s:find("inaccura", 1, true) ~= nil
        or s:find("deviation", 1, true) ~= nil
        or s:find("scatter", 1, true) ~= nil
        or s:find("dispersion", 1, true) ~= nil
end

local function applyWeaponStats()
    local roots = statRoots()
    if not roots then return end

    for _, root in ipairs(roots) do
        for _, stats in pairs(root) do
            if type(stats) == "table" then
                local orig = originalStatValues[stats]

                for key, value in pairs(stats) do
                    if type(value) == "number" then
                        local origKey = keyLower(key)
                        local saved = orig and orig[origKey]

                        if saved == nil then
                            saved = { key = key, value = value }
                            if orig == nil then
                                orig = {}
                                originalStatValues[stats] = orig
                            end
                            orig[origKey] = saved
                        end

                        local base = saved.value
                        local target = nil

                        if state.rapidFire and base > 0 and isRapidKey(key) then
                            target = math.max(base * RAPID_FACTOR, math.min(base, RAPID_MIN))
                        elseif state.noRecoil and isRecoilKey(key) then
                            target = 0
                        elseif state.noSpread and isSpreadKey(key) then
                            target = 0
                        end

                        if target == nil then
                            target = base
                        end

                        if stats[saved.key] ~= target then
                            pcall(function() stats[saved.key] = target end)
                        end
                    end
                end
            end
        end
    end
end

-- Weapon-mod buttons call this too, so the change applies immediately.
local function onWeaponModToggle()
    modsEverUsed = true
    task.spawn(function()
        pcall(applyWeaponStats)
    end)
end

-- Keep stats applied (the game can refresh ItemLibrary tables) and restore
-- originals once every mod is switched off. Stops touching the library
-- entirely if it could not be loaded.
task.spawn(function()
    while true do
        task.wait(1.5)
        if modsEverUsed then
            if state.rapidFire or state.noRecoil or state.noSpread then
                pcall(applyWeaponStats)
            elseif itemLibraryCache ~= nil then
                pcall(applyWeaponStats) -- all off: restores original values once
                modsEverUsed = false
            else
                modsEverUsed = false
            end
        end
    end
end)

--------------------------------------------------------------------
-- UI
--------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "MyScriptUI"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 2147483647
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = LocalPlayer:WaitForChild("PlayerGui")

local PANEL_W = 260
local PANEL_H = 560
local TITLE_H = 32

local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(PANEL_W, PANEL_H)
panel.Position = UDim2.new(0, 12, 0.5, -280)
panel.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
panel.BorderSizePixel = 0
panel.Parent = gui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 10)
panelCorner.Parent = panel

local titleBar = Instance.new("Frame")
titleBar.Size = UDim2.new(1, 0, 0, TITLE_H)
titleBar.BackgroundTransparency = 1
titleBar.Parent = panel

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -40, 1, 0)
title.Position = UDim2.fromOffset(12, 0)
title.BackgroundTransparency = 1
title.TextXAlignment = Enum.TextXAlignment.Left
title.Text = "Rivals — Menu"
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.Parent = titleBar

local minBtn = Instance.new("TextButton")
minBtn.Size = UDim2.fromOffset(24, 24)
minBtn.Position = UDim2.new(1, -30, 0, 4)
minBtn.BackgroundColor3 = Color3.fromRGB(55, 55, 55)
minBtn.Text = "–"
minBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
minBtn.Font = Enum.Font.GothamBold
minBtn.TextSize = 16
minBtn.Parent = titleBar

local minCorner = Instance.new("UICorner")
minCorner.CornerRadius = UDim.new(0, 6)
minCorner.Parent = minBtn

local content = Instance.new("ScrollingFrame")
content.Size = UDim2.new(1, 0, 1, -TITLE_H)
content.Position = UDim2.fromOffset(0, TITLE_H)
content.BackgroundTransparency = 1
content.BorderSizePixel = 0
content.ScrollBarThickness = 4
content.ScrollBarImageColor3 = Color3.fromRGB(90, 170, 255)
content.CanvasSize = UDim2.new(0, 0, 0, 812)
content.ScrollingDirection = Enum.ScrollingDirection.Y
content.Parent = panel

-- drag the panel by its title bar
local dragOffset = nil

titleBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragOffset = Vector2.new(
            input.Position.X - panel.AbsolutePosition.X,
            input.Position.Y - panel.AbsolutePosition.Y
        )
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragOffset
        and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
        panel.Position = UDim2.fromOffset(
            input.Position.X - dragOffset.X,
            input.Position.Y - dragOffset.Y
        )
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragOffset = nil
    end
end)

-- minimize / restore
local minimized = false

local function setMinimized(v)
    minimized = v
    content.Visible = not v
    panel.Size = UDim2.fromOffset(PANEL_W, v and TITLE_H or PANEL_H)
    minBtn.Text = v and "+" or "–"
end

minBtn.MouseButton1Click:Connect(function()
    setMinimized(not minimized)
end)

-- controls
local function makeToggle(y, name, stateKey, onChange)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -24, 0, 32)
    b.Position = UDim2.fromOffset(12, y)
    b.Text = name .. ": OFF"
    b.TextColor3 = Color3.fromRGB(255, 255, 255)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 13
    b.Parent = content

    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 8)
    c.Parent = b

    local function render(on)
        b.Text = name .. (on and ": ON" or ": OFF")
        b.BackgroundColor3 = on
            and Color3.fromRGB(60, 150, 90)
            or Color3.fromRGB(55, 55, 55)
    end

    render(state[stateKey])

    b.MouseButton1Click:Connect(function()
        state[stateKey] = not state[stateKey]
        render(state[stateKey])
        if onChange then pcall(onChange) end
    end)

    return b
end

local function makeSlider(y, name, stateKey, min, max, step, suffix)
    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -24, 0, 16)
    label.Position = UDim2.fromOffset(12, y)
    label.BackgroundTransparency = 1
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Font = Enum.Font.Gotham
    label.TextSize = 12
    label.TextColor3 = Color3.fromRGB(220, 220, 220)
    label.Parent = content

    local track = Instance.new("TextButton")
    track.Size = UDim2.new(1, -24, 0, 8)
    track.Position = UDim2.fromOffset(12, y + 18)
    track.BackgroundColor3 = Color3.fromRGB(70, 70, 70)
    track.Text = ""
    track.AutoButtonColor = false
    track.Parent = content

    local tc = Instance.new("UICorner")
    tc.CornerRadius = UDim.new(1, 0)
    tc.Parent = track

    local fill = Instance.new("Frame")
    fill.BackgroundColor3 = Color3.fromRGB(90, 170, 255)
    fill.BorderSizePixel = 0
    fill.Parent = track

    local fc = Instance.new("UICorner")
    fc.CornerRadius = UDim.new(1, 0)
    fc.Parent = fill

    local knob = Instance.new("Frame")
    knob.AnchorPoint = Vector2.new(0.5, 0.5)
    knob.Size = UDim2.fromOffset(12, 12)
    knob.Position = UDim2.new(0, 0, 0.5, 0)
    knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    knob.BorderSizePixel = 0
    knob.ZIndex = 2
    knob.Parent = track

    local kc = Instance.new("UICorner")
    kc.CornerRadius = UDim.new(1, 0)
    kc.Parent = knob

    local function setValue(v)
        v = math.clamp(v, min, max)
        v = min + math.floor((v - min) / step + 0.5) * step
        v = math.clamp(v, min, max)
        state[stateKey] = v

        local frac = (v - min) / (max - min)
        fill.Size = UDim2.fromScale(frac, 1)
        knob.Position = UDim2.new(frac, 0, 0.5, 0)
        label.Text = name .. ": " .. math.floor(v + 0.5) .. (suffix or "")
    end

    local dragging = false

    local function fromX(x)
        local frac = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
        setValue(min + frac * (max - min))
    end

    track.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            fromX(input.Position.X)
        end
    end)

    UserInputService.InputChanged:Connect(function(input)
        if dragging
            and (input.UserInputType == Enum.UserInputType.MouseMovement
                or input.UserInputType == Enum.UserInputType.Touch) then
            fromX(input.Position.X)
        end
    end)

    UserInputService.InputEnded:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = false
        end
    end)

    setValue(state[stateKey])
    return track
end

local function makeCycleButton(y, renderFn)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -24, 0, 32)
    b.Position = UDim2.fromOffset(12, y)
    b.BackgroundColor3 = Color3.fromRGB(55, 55, 55)
    b.TextColor3 = Color3.fromRGB(255, 255, 255)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 13
    b.Parent = content

    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 8)
    c.Parent = b

    renderFn(b)
    return b
end

local function makeSmallButton(y, text, onClick)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -24, 0, 22)
    b.Position = UDim2.fromOffset(12, y)
    b.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
    b.Text = text
    b.Font = Enum.Font.Gotham
    b.TextSize = 12
    b.TextColor3 = Color3.fromRGB(180, 180, 180)
    b.Parent = content

    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 6)
    c.Parent = b

    b.MouseButton1Click:Connect(onClick)
    return b
end

-- Layout cursor: every control gets the next free row, so adding/removing
-- controls can never overlap or run outside the scroll canvas.
local cy = 4
local function row(h)
    local y = cy
    cy = cy + h
    return y
end

makeToggle(row(36), "Aimbot", "aimEnabled")
makeSlider(row(38), "Aim FOV", "aimFov", 20, 600, 5, "px")
makeSlider(row(38), "Aim Range", "aimRange", 20, 600, 10, " studs")
makeSlider(row(38), "Smoothing", "aimSmoothing", 1, 40, 1, "")
makeSlider(row(38), "Aim Gain", "aimGain", 5, 100, 5, "%")

makeCycleButton(row(36), function(b)
    local function render()
        local opt = AIM_PART_OPTIONS[state.aimPartIndex] or AIM_PART_OPTIONS[1]
        b.Text = "Aim part: " .. opt.label .. "  (click to cycle)"
    end
    render()
    b.MouseButton1Click:Connect(function()
        state.aimPartIndex = (state.aimPartIndex % #AIM_PART_OPTIONS) + 1
        render()
    end)
end)

makeToggle(row(36), "Prediction", "prediction")
makeSlider(row(38), "Prediction lead", "leadMs", 0, 400, 10, "ms")

makeToggle(row(36), "Silent Aim", "silentEnabled")
makeSlider(row(38), "Silent FOV", "silentFov", 10, 400, 5, "px")
makeSlider(row(38), "Silent Range", "silentRange", 20, 600, 10, " studs")

makeToggle(row(36), "Triggerbot", "triggerEnabled")
makeSlider(row(38), "Trigger Range", "triggerRange", 10, 300, 5, " studs")
makeSlider(row(38), "Trigger FOV", "triggerFov", 5, 120, 1, "px")
makeSlider(row(38), "Trigger Delay", "triggerDelay", 20, 500, 10, "ms")

makeToggle(row(36), "ESP", "espEnabled")
makeSlider(row(38), "ESP Range", "espRange", 50, 1000, 10, " studs")
makeToggle(row(36), "Show teammates", "showTeammates")
makeToggle(row(36), "Ignore friends", "ignoreFriends")

makeToggle(row(36), "Rapid Fire", "rapidFire", onWeaponModToggle)
makeToggle(row(36), "No Recoil", "noRecoil", onWeaponModToggle)
makeToggle(row(36), "No Spread", "noSpread", onWeaponModToggle)

local function renderMethod()
    if not hasMouseMoveRel then
        state.aimUseMouse = false
        return "Aim method: camera (no mousemoverel)"
    end
    return state.aimUseMouse
        and "Aim method: mouse (click to switch)"
        or "Aim method: camera (click to switch)"
end

local methodBtn
methodBtn = makeSmallButton(row(26), renderMethod(), function()
    if hasMouseMoveRel then
        state.aimUseMouse = not state.aimUseMouse
        methodBtn.Text = renderMethod()
    end
end)

local function dumpTeamInfo()
    warn("==== [MyScript] team dump ====")
    for _, p in ipairs(Players:GetPlayers()) do
        local bits = {}
        bits[#bits + 1] = "name=" .. p.Name
        bits[#bits + 1] = "TeamID=" .. tostring(p:GetAttribute("TeamID"))
        bits[#bits + 1] = "team=" .. tostring(p.Team and p.Team.Name)

        local char = p.Character
        if char then
            local names = {}
            for _, d in ipairs(char:GetChildren()) do
                if d.Name:find("Hitbox", 1, true) or d.Name == "Head" or d.Name == "HumanoidRootPart" then
                    names[#names + 1] = d.Name
                end
            end
            bits[#bits + 1] = "hitparts=" .. table.concat(names, ",")
        end

        warn("[MyScript] " .. table.concat(bits, " | "))
    end
end

makeSmallButton(row(26), "Dump team info -> console", dumpTeamInfo)

content.CanvasSize = UDim2.new(0, 0, 0, cy + 8)
