--[[ MyScript v2 — adjustable speed + fly
     Load with: loadstring(game:HttpGet("https://raw.githubusercontent.com/lastg-code/dwd/refs/heads/main/script.lua", true))()
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer

local SPEED_MIN, SPEED_MAX = 16, 200
local FLY_SPEED = 60

local state = {
    speedEnabled = false,
    speed = 32,
    flyEnabled = false,
}

--------------------------------------------------------------------
-- helpers
--------------------------------------------------------------------
local function getHumanoid()
    local char = LocalPlayer.Character
    if not char then return nil end
    return char:FindFirstChildOfClass("Humanoid")
end

local function applySpeed()
    local hum = getHumanoid()
    if hum then
        hum.WalkSpeed = state.speedEnabled and state.speed or 16
    end
end

--------------------------------------------------------------------
-- fly
--------------------------------------------------------------------
local flyBV, flyGyro

local function setFly(on)
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local hum = char and char:FindFirstChildOfClass("Humanoid")

    if flyBV then flyBV:Destroy(); flyBV = nil end
    if flyGyro then flyGyro:Destroy(); flyGyro = nil end

    if not (hrp and hum) then return end

    if not on then
        hum.PlatformStand = false
        return
    end

    hum.PlatformStand = true

    flyBV = Instance.new("BodyVelocity")
    flyBV.Name = "MyFlyVelocity"
    flyBV.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
    flyBV.P = 12500
    flyBV.Velocity = Vector3.zero
    flyBV.Parent = hrp

    flyGyro = Instance.new("BodyGyro")
    flyGyro.Name = "MyFlyGyro"
    flyGyro.MaxTorque = Vector3.new(math.huge, math.huge, math.huge)
    flyGyro.P = 10000
    flyGyro.D = 500
    flyGyro.CFrame = hrp.CFrame
    flyGyro.Parent = hrp
end

RunService.RenderStepped:Connect(function()
    if not state.flyEnabled then return end

    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local cam = workspace.CurrentCamera
    if not (hrp and cam and flyBV and flyGyro) then return end

    local dir = Vector3.zero
    if UserInputService:IsKeyDown(Enum.KeyCode.W) then dir += Vector3.new(0, 0, -1) end
    if UserInputService:IsKeyDown(Enum.KeyCode.S) then dir += Vector3.new(0, 0, 1) end
    if UserInputService:IsKeyDown(Enum.KeyCode.A) then dir += Vector3.new(-1, 0, 0) end
    if UserInputService:IsKeyDown(Enum.KeyCode.D) then dir += Vector3.new(1, 0, 0) end
    if UserInputService:IsKeyDown(Enum.KeyCode.Space) then dir += Vector3.new(0, 1, 0) end
    if UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) then dir += Vector3.new(0, -1, 0) end

    local move = cam.CFrame.Rotation * dir
    if move.Magnitude > 0 then
        move = move.Unit
    end

    flyBV.Velocity = move * FLY_SPEED
    flyGyro.CFrame = cam.CFrame.Rotation
end)

--------------------------------------------------------------------
-- respawn handling
--------------------------------------------------------------------
LocalPlayer.CharacterAdded:Connect(function(char)
    char:WaitForChild("Humanoid", 5)
    char:WaitForChild("HumanoidRootPart", 5)
    task.wait(0.15)
    applySpeed()
    if state.flyEnabled then
        setFly(true)
    end
end)

--------------------------------------------------------------------
-- UI
--------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "MyScriptUI"
gui.ResetOnSpawn = false
gui.Parent = LocalPlayer:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Size = UDim2.fromOffset(220, 168)
panel.Position = UDim2.new(0, 12, 0.5, -84)
panel.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
panel.BorderSizePixel = 0
panel.Parent = gui

local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 10)
panelCorner.Parent = panel

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 28)
title.BackgroundTransparency = 1
title.Text = "MyScript"
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.Parent = panel

local speedLabel = Instance.new("TextLabel")
speedLabel.Size = UDim2.new(1, -24, 0, 18)
speedLabel.Position = UDim2.fromOffset(12, 30)
speedLabel.BackgroundTransparency = 1
speedLabel.TextXAlignment = Enum.TextXAlignment.Left
speedLabel.Text = "Speed: " .. state.speed
speedLabel.TextColor3 = Color3.fromRGB(220, 220, 220)
speedLabel.Font = Enum.Font.Gotham
speedLabel.TextSize = 13
speedLabel.Parent = panel

-- slider
local track = Instance.new("TextButton")
track.Size = UDim2.new(1, -24, 0, 10)
track.Position = UDim2.fromOffset(12, 54)
track.BackgroundColor3 = Color3.fromRGB(70, 70, 70)
track.Text = ""
track.AutoButtonColor = false
track.Parent = panel

local trackCorner = Instance.new("UICorner")
trackCorner.CornerRadius = UDim.new(1, 0)
trackCorner.Parent = track

local fill = Instance.new("Frame")
fill.Size = UDim2.fromScale(0, 1)
fill.BackgroundColor3 = Color3.fromRGB(90, 170, 255)
fill.BorderSizePixel = 0
fill.Parent = track

local fillCorner = Instance.new("UICorner")
fillCorner.CornerRadius = UDim.new(1, 0)
fillCorner.Parent = fill

local knob = Instance.new("Frame")
knob.AnchorPoint = Vector2.new(0.5, 0.5)
knob.Size = UDim2.fromOffset(16, 16)
knob.Position = UDim2.new(0, 0, 0.5, 0)
knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
knob.BorderSizePixel = 0
knob.ZIndex = 2
knob.Parent = track

local knobCorner = Instance.new("UICorner")
knobCorner.CornerRadius = UDim.new(1, 0)
knobCorner.Parent = knob

local function setSpeedValue(value)
    value = math.clamp(math.floor(value + 0.5), SPEED_MIN, SPEED_MAX)
    state.speed = value

    local frac = (value - SPEED_MIN) / (SPEED_MAX - SPEED_MIN)
    fill.Size = UDim2.fromScale(frac, 1)
    knob.Position = UDim2.new(frac, 0, 0.5, 0)
    speedLabel.Text = "Speed: " .. value

    applySpeed()
end

local dragging = false

local function updateFromX(x)
    local frac = math.clamp((x - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
    setSpeedValue(SPEED_MIN + frac * (SPEED_MAX - SPEED_MIN))
end

track.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        updateFromX(input.Position.X)
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragging
        and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
        updateFromX(input.Position.X)
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)

-- buttons
local function makeButton(text, y)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -24, 0, 34)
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

local speedBtn = makeButton("Speed: OFF", 78)
local flyBtn = makeButton("Fly: OFF", 120)

speedBtn.MouseButton1Click:Connect(function()
    state.speedEnabled = not state.speedEnabled
    speedBtn.Text = state.speedEnabled and "Speed: ON" or "Speed: OFF"
    speedBtn.BackgroundColor3 = state.speedEnabled
        and Color3.fromRGB(60, 150, 90)
        or Color3.fromRGB(55, 55, 55)
    applySpeed()
end)

flyBtn.MouseButton1Click:Connect(function()
    state.flyEnabled = not state.flyEnabled
    flyBtn.Text = state.flyEnabled and "Fly: ON" or "Fly: OFF"
    flyBtn.BackgroundColor3 = state.flyEnabled
        and Color3.fromRGB(60, 150, 90)
        or Color3.fromRGB(55, 55, 55)
    setFly(state.flyEnabled)
end)

-- keep the UI in sync with the default state
setSpeedValue(state.speed)
