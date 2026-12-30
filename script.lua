--[[ MyScript — standalone example, no external API
     Run with: loadstring(game:HttpGet("https://raw.githubusercontent.com/<you>/<repo>/refs/heads/main/script.lua", true))() ]]

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local SPEED = 32
local enabled = false

local function setSpeed(on)
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if hum then
        hum.WalkSpeed = on and SPEED or 16
    end
end

-- re-apply after each respawn
LocalPlayer.CharacterAdded:Connect(function(char)
    char:WaitForChild("Humanoid", 5)
    task.wait(0.15)
    setSpeed(enabled)
end)

-- tiny UI
local gui = Instance.new("ScreenGui")
gui.Name = "MyScriptUI"
gui.ResetOnSpawn = false
gui.Parent = LocalPlayer:WaitForChild("PlayerGui")

local button = Instance.new("TextButton")
button.Name = "Toggle"
button.Size = UDim2.fromOffset(130, 38)
button.Position = UDim2.new(0, 12, 0.5, -19)
button.Text = "Speed: OFF"
button.TextColor3 = Color3.fromRGB(255, 255, 255)
button.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
button.Font = Enum.Font.GothamBold
button.TextSize = 14
button.Parent = gui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 8)
corner.Parent = button

button.MouseButton1Click:Connect(function()
    enabled = not enabled
    button.Text = enabled and "Speed: ON" or "Speed: OFF"
    setSpeed(enabled)
end)
