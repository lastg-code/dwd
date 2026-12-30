--[[ Rivals — ESP + Aimbot + Triggerbot (client-side, standalone)
     Load with: loadstring(game:HttpGet("https://raw.githubusercontent.com/lastg-code/dwd/refs/heads/main/script.lua", true))()
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer

local AIM_PART_OPTIONS = {
    { label = "Head",  names = { "Head" } },
    { label = "Torso", names = { "UpperTorso", "Torso", "LowerTorso" } },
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
    triggerEnabled = false,
    triggerRange = 80,
    triggerFov = 30,
    triggerDelay = 100,
    espEnabled = false,
    espRange = 500,
    showTeammates = true,
}

local ENEMY_COLOR = Color3.fromRGB(255, 70, 70)
local TEAM_COLOR = Color3.fromRGB(70, 255, 120)

-- executor mouse-move function (true on Xeno PC)
local hasMouseMoveRel = type(mousemoverel) == "function"

--------------------------------------------------------------------
-- targeting helpers
--------------------------------------------------------------------
local function isTeammate(player)
    return player ~= LocalPlayer
        and player.Team ~= nil
        and LocalPlayer.Team ~= nil
        and player.Team == LocalPlayer.Team
end

local function isEnemy(player)
    if player == LocalPlayer then return false end
    return not isTeammate(player)
end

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

    local exclude = {}
    if LocalPlayer.Character then
        exclude[#exclude + 1] = LocalPlayer.Character
    end
    if char then
        exclude[#exclude + 1] = char
    end
    rayParams.FilterDescendantsInstances = exclude

    local hit = workspace:Raycast(origin, delta, rayParams)
    if not hit then return true end

    local inst = hit.Instance
    if not inst then return true end
    -- invisible / non-solid decoration doesn't block sight
    return inst.Transparency >= 0.9 or not inst.CanCollide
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
-- target search (shared by aimbot + triggerbot) — visible only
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
-- Method 1: real mouse movement (mousemoverel) — Xeno PC
local function mouseAimStep()
    if not state.aimEnabled then return end
    if not (state.aimUseMouse and hasMouseMoveRel) then return end

    local cam = workspace.CurrentCamera
    if not cam then return end

    local target = findTarget(state.aimFov, state.aimRange)
    if not target then return end

    local vp = cam.ViewportSize
    local center = Vector2.new(vp.X / 2, vp.Y / 2)
    local screenPos, onScreen = cam:WorldToViewportPoint(target.Position)
    if not onScreen or screenPos.Z <= 0 then return end

    local gain = state.aimGain / 100
    mousemoverel((screenPos.X - center.X) * gain, (screenPos.Y - center.Y) * gain)
end

RunService.RenderStepped:Connect(mouseAimStep)

-- Method 2: camera CFrame fallback
local function aimStep(dt)
    if not state.aimEnabled then return end
    if state.aimUseMouse and hasMouseMoveRel then return end

    local cam = workspace.CurrentCamera
    if not cam then return end

    local target = findTarget(state.aimFov, state.aimRange)
    if not target then return end

    local desired = CFrame.lookAt(cam.CFrame.Position, target.Position)
    local alpha = 1 - math.exp(-state.aimSmoothing * dt)
    cam.CFrame = cam.CFrame:Lerp(desired, alpha)
end

RunService:BindToRenderStep(
    "MyScript_Aim",
    Enum.RenderPriority.Camera.Value + 1,
    aimStep
)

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
                mouseDown()
                task.wait(0.025)
                mouseUp()
                nextShot = os.clock() + state.triggerDelay / 1000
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
local PANEL_H = 538
local TITLE_H = 32

local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(PANEL_W, PANEL_H)
panel.Position = UDim2.new(0, 12, 0.5, -269)
panel.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
panel.BorderSizePixel = 0
panel.Parent = gui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 10)
panelCorner.Parent = panel

-- title bar (drag handle)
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

local content = Instance.new("Frame")
content.Size = UDim2.new(1, 0, 1, -TITLE_H)
content.Position = UDim2.fromOffset(0, TITLE_H)
content.BackgroundTransparency = 1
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
local function makeToggle(y, name, stateKey)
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

makeToggle(2, "Aimbot", "aimEnabled")
makeSlider(38, "Aim FOV", "aimFov", 20, 600, 5, "px")
makeSlider(74, "Aim Range", "aimRange", 20, 600, 10, " studs")
makeSlider(110, "Smoothing", "aimSmoothing", 1, 40, 1, "")
makeSlider(146, "Aim Gain", "aimGain", 5, 100, 5, "%")

local aimPartBtn = makeCycleButton(182, function(b)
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

makeToggle(220, "Triggerbot", "triggerEnabled")
makeSlider(258, "Trigger Range", "triggerRange", 10, 300, 5, " studs")
makeSlider(294, "Trigger FOV", "triggerFov", 5, 120, 1, "px")
makeSlider(330, "Trigger Delay", "triggerDelay", 20, 500, 10, "ms")

makeToggle(366, "ESP", "espEnabled")
makeSlider(404, "ESP Range", "espRange", 50, 1000, 10, " studs")
makeToggle(440, "Show teammates", "showTeammates")

-- aim method status / switcher
local methodBtn = Instance.new("TextButton")
methodBtn.Size = UDim2.new(1, -24, 0, 20)
methodBtn.Position = UDim2.fromOffset(12, 478)
methodBtn.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
methodBtn.Text = ""
methodBtn.Font = Enum.Font.Gotham
methodBtn.TextSize = 12
methodBtn.TextColor3 = Color3.fromRGB(180, 180, 180)
methodBtn.Parent = content

local methodCorner = Instance.new("UICorner")
methodCorner.CornerRadius = UDim.new(0, 6)
methodCorner.Parent = methodBtn

local function renderMethod()
    if not hasMouseMoveRel then
        state.aimUseMouse = false
        methodBtn.Text = "Aim method: camera (no mousemoverel)"
    else
        methodBtn.Text = state.aimUseMouse
            and "Aim method: mouse (click to switch)"
            or "Aim method: camera (click to switch)"
    end
end

methodBtn.MouseButton1Click:Connect(function()
    if hasMouseMoveRel then
        state.aimUseMouse = not state.aimUseMouse
        renderMethod()
    end
end)

renderMethod()
