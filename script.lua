--[[ Rivals — ESP + Aimbot (client-side, standalone)
     Load with: loadstring(game:HttpGet("https://raw.githubusercontent.com/lastg-code/dwd/refs/heads/main/script.lua", true))()
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer

-- tweak these
local FOV = 220            -- aimbot radius in pixels around the crosshair
local AIM_SMOOTHING = 18   -- higher = snappier (try 8-30)
local SHOW_TEAMMATES = true

local state = {
    espEnabled = false,
    aimEnabled = false,
}

--------------------------------------------------------------------
-- target helpers
--------------------------------------------------------------------
local function isEnemy(player)
    if player == LocalPlayer then return false end
    if not SHOW_TEAMMATES and player.Team and LocalPlayer.Team
        and player.Team == LocalPlayer.Team then
        return false
    end
    return true
end

local function isTeammate(player)
    return player ~= LocalPlayer and player.Team and LocalPlayer.Team
        and player.Team == LocalPlayer.Team
end

local function getAimPart(player)
    local char = player.Character
    if not char then return nil end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then return nil end
    local head = char:FindFirstChild("Head")
    if head then return head end
    return char:FindFirstChild("HumanoidRootPart")
end

--------------------------------------------------------------------
-- ESP
--------------------------------------------------------------------
local ENEMY_COLOR = Color3.fromRGB(255, 70, 70)
local TEAM_COLOR = Color3.fromRGB(70, 255, 120)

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

    espObjects[player] = {
        char = char,
        highlight = hl,
        billboard = bb,
        label = txt,
    }
    return espObjects[player]
end

local function updateEsp()
    -- remove stale ones first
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

    for _, player in ipairs(Players:GetPlayers()) do
        if isEnemy(player) then
            local char = player.Character
            local part = getAimPart(player)
            if char and part then
                local e = espObjects[player]
                if not e then
                    e = createEsp(player, char, part)
                end

                e.highlight.FillColor = isTeammate(player)
                    and TEAM_COLOR or ENEMY_COLOR

                local dist = 0
                if cam then
                    dist = math.floor((cam.CFrame.Position - part.Position).Magnitude)
                end
                e.label.Text = string.format("%s  [%dm]", player.DisplayName, dist)
            end
        else
            clearEsp(player)
        end
    end
end

--------------------------------------------------------------------
-- Aimbot
--------------------------------------------------------------------
local function getBestTarget()
    local cam = workspace.CurrentCamera
    if not cam then return nil end

    local vp = cam.ViewportSize
    local center = Vector2.new(vp.X / 2, vp.Y / 2)

    local bestPart, bestDist = nil, FOV

    for _, player in ipairs(Players:GetPlayers()) do
        if isEnemy(player) then
            local part = getAimPart(player)
            if part then
                local screenPos, onScreen = cam:WorldToViewportPoint(part.Position)
                if onScreen and screenPos.Z > 0 then
                    local d = (Vector2.new(screenPos.X, screenPos.Y) - center).Magnitude
                    if d < bestDist then
                        bestDist = d
                        bestPart = part
                    end
                end
            end
        end
    end

    return bestPart
end

local function aimStep(dt)
    if not state.aimEnabled then return end

    local cam = workspace.CurrentCamera
    if not cam then return end

    local target = getBestTarget()
    if not target then return end

    local desired = CFrame.lookAt(cam.CFrame.Position, target.Position)
    local alpha = 1 - math.exp(-AIM_SMOOTHING * dt)
    cam.CFrame = cam.CFrame:Lerp(desired, alpha)
end

RunService:BindToRenderStep(
    "MyScript_Aim",
    Enum.RenderPriority.Camera.Value + 1,
    aimStep
)

RunService.RenderStepped:Connect(updateEsp)

--------------------------------------------------------------------
-- UI
--------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "MyScriptUI"
gui.ResetOnSpawn = false
gui.Parent = LocalPlayer:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(220, 140)
panel.Position = UDim2.new(0, 12, 0.5, -70)
panel.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
panel.BorderSizePixel = 0
panel.Parent = gui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 10)
panelCorner.Parent = panel

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 28)
title.BackgroundTransparency = 1
title.Text = "Rivals"
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.Parent = panel

local function makeButton(text, y)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -24, 0, 36)
    b.Position = UDim2.fromOffset(12, y)
    b.BackgroundColor3 = Color3.fromRGB(55, 55, 55)
    b.Text = text
    b.TextColor3 = Color3.fromRGB(255, 255, 255)
    b.Font = Enum.Font.GothamBold
    b.TextSize = 13
    b.Parent = panel

    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, 8)
    c.Parent = b

    return b
end

local espBtn = makeButton("ESP: OFF", 36)
local aimBtn = makeButton("Aimbot: OFF", 82)

espBtn.MouseButton1Click:Connect(function()
    state.espEnabled = not state.espEnabled
    espBtn.Text = state.espEnabled and "ESP: ON" or "ESP: OFF"
    espBtn.BackgroundColor3 = state.espEnabled
        and Color3.fromRGB(60, 150, 90)
        or Color3.fromRGB(55, 55, 55)
    updateEsp()
end)

aimBtn.MouseButton1Click:Connect(function()
    state.aimEnabled = not state.aimEnabled
    aimBtn.Text = state.aimEnabled and "Aimbot: ON" or "Aimbot: OFF"
    aimBtn.BackgroundColor3 = state.aimEnabled
        and Color3.fromRGB(60, 150, 90)
        or Color3.fromRGB(55, 55, 55)
end)
