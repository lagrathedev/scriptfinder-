--[[
    STEAL AN ANIME PACK — MOBILE "NO-REWIND" ENGINE v1.1
    Place: 133151378618377

    MOBILE BUILD. Differences from desktop:
      * Floating FAB opens the panel; big bottom bar for thumb reach
      * Stage chosen with -/+ steppers (no keyboard popup)
      * Incremental pack index (ChildAdded) + slow safety rescan,
        instead of hammering GetDescendants on a phone CPU
      * Touch drag on the header, UIScale for small viewports
      * firetouchinterest auto-collect when the executor has it

    Core unchanged: real ProximityPrompt steal w/ 3-tier fallback,
    velocity-kill + Physics-state + per-frame CFrame pin (no rubber-band).

    RECOMMENDED EXECUTOR: Delta (has fireproximityprompt + firetouchinterest).
    Arceus X / Hydrogen work via the tier-2 path but hold slightly longer.
]]

local Players           = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace         = game:GetService("Workspace")
local RunService        = game:GetService("RunService")
local VirtualUser       = game:GetService("VirtualUser")
local UserInput         = game:GetService("UserInputService")

local LP = Players.LocalPlayer

if game.PlaceId ~= 133151378618377 then
    warn("[SAP] Unexpected place, running anyway.")
end

--------------------------------------------------------------------
-- CONFIG
--------------------------------------------------------------------
local CFG = {
    Stage         = 0,
    Speed         = 60,
    Jump          = 70,
    SpeedOn       = false,
    AutoSteal     = false,
    Snipe         = false,
    AutoSell      = false,
    AutoRebirth   = false,
    AutoUpgrade   = false,
    AutoCollect   = false,
    AntiAfk       = true,
    TeleportHold  = 0.28,   -- mobile pings are worse than desktop, keep >=0.25
    StealCooldown = 0.08,
    Verbose       = true,
}

local function log(...)
    if CFG.Verbose then print("[SAP]", ...) end
end

--------------------------------------------------------------------
-- CHARACTER
--------------------------------------------------------------------
local function getChar()
    local c = LP.Character
    if c and c:FindFirstChild("HumanoidRootPart") and c:FindFirstChildOfClass("Humanoid") then
        return c
    end
end
local function hum()
    local c = getChar()
    return c and c:FindFirstChildOfClass("Humanoid")
end
local function root()
    local c = getChar()
    return c and c:FindFirstChild("HumanoidRootPart")
end

local function teleportTo(pos, range)
    local char, hrp, h = getChar(), root(), hum()
    if not char or not hrp then return end

    hrp.AssemblyLinearVelocity  = Vector3.zero
    hrp.AssemblyAngularVelocity = Vector3.zero
    if h then h:ChangeState(Enum.HumanoidStateType.Physics) end

    local target = CFrame.new(pos + Vector3.new(0, 3, 0))
    local t0 = os.clock()

    task.spawn(function()
        while true do
            if not hrp.Parent then return end
            hrp.CFrame = target
            if range and (hrp.Position - pos).Magnitude <= range and os.clock() - t0 > 0.05 then break end
            if os.clock() - t0 > CFG.TeleportHold * 3 then break end
            RunService.RenderStepped:Wait()
        end
        if h and h.Parent then h:ChangeState(Enum.HumanoidStateType.Running) end
    end)
end

--------------------------------------------------------------------
-- REMOTES
--------------------------------------------------------------------
local RemoteCache = {}

local function remoteFolder()
    for _, name in ipairs({"Remotes", "RemoteEvents", "RemoteFunctions", "Net"}) do
        local f = ReplicatedStorage:FindFirstChild(name, true)
        if f then return f end
    end
    local shared = ReplicatedStorage:FindFirstChild("Shared")
    local mods = shared and shared:FindFirstChild("Modules")
    local r = mods and mods:FindFirstChild("Remotes")
    if r then return r end
end

local function findRemote(keyword)
    if RemoteCache[keyword] and RemoteCache[keyword].Parent then return RemoteCache[keyword] end
    for _, pool in ipairs({remoteFolder(), ReplicatedStorage}) do
        if pool then
            for _, inst in ipairs(pool:GetDescendants()) do
                if (inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction"))
                    and inst.Name:lower():find(keyword, 1, true) then
                    RemoteCache[keyword] = inst
                    return inst
                end
            end
        end
    end
end

local function callRemote(keyword, ...)
    local r = findRemote(keyword)
    if not r then return false end
    local args = {...}
    return pcall(function()
        if r:IsA("RemoteFunction") then r:InvokeServer(unpack(args)) else r:FireServer(unpack(args)) end
    end)
end

--------------------------------------------------------------------
-- INCREMENTAL PACK INDEX (phone-friendly)
--------------------------------------------------------------------
local Packs = {}

local function stageOf(model)
    local a = model:GetAttribute("Stage")
    if type(a) == "number" then return a end
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("ValueBase") and d.Name:lower():find("stage") then
            local n = tonumber(d.Value) or tonumber(tostring(d.Value):match("%d+"))
            if n then return n end
        end
    end
    return tonumber(model.Name:match("%d+")) or 1
end

local function addPrompt(prompt)
    local model = prompt.Parent
    if not model or not model:IsA("Model") then return end
    if not prompt.Enabled then return end
    local ok, pos = pcall(function() return model:GetPivot().Position end)
    if not ok or not pos then return end
    for _, e in ipairs(Packs) do
        if e.prompt == prompt then return end
    end
    table.insert(Packs, {prompt = prompt, model = model, pos = pos, stage = stageOf(model)})
end

local function rebuildIndex()
    Packs = {}
    for _, inst in ipairs(Workspace:GetDescendants()) do
        if inst:IsA("ProximityPrompt") then addPrompt(inst) end
    end
end

rebuildIndex()

Workspace.DescendantAdded:Connect(function(d)
    if d:IsA("ProximityPrompt") then
        addPrompt(d)
        if CFG.Snipe then task.delay(0.12, function() stealOne(true) end) end
    end
end)

-- safety rescan, slow so it never hitches
task.spawn(function()
    while true do
        task.wait(4)
        rebuildIndex()
    end
end)

local function nearestPack()
    local hrp = root(); if not hrp then return end
    local origin = hrp.Position
    local best, bestD
    for _, e in ipairs(Packs) do
        if e.prompt.Parent and e.prompt.Enabled then
            if CFG.Stage == 0 or e.stage == CFG.Stage then
                local d = (e.pos - origin).Magnitude
                if not bestD or d < bestD then best, bestD = e, d end
            end
        end
    end
    return best, bestD
end

--------------------------------------------------------------------
-- STEAL
--------------------------------------------------------------------
local Stealing = false

local function firePrompt(prompt)
    if fireproximityprompt then
        if pcall(fireproximityprompt, prompt) then return true end
    end
    local old = prompt.HoldDuration
    prompt.HoldDuration = 0
    local ok = pcall(function()
        prompt:InputHoldBegin()
        task.wait(0.02)
        prompt:InputHoldEnd()
    end)
    task.delay(0.25, function() prompt.HoldDuration = old end)
    if ok then return true end
    return callRemote("steal")
end

function stealOne(silent)
    if Stealing then return false end
    Stealing = true
    local success = false

    local entry = nearestPack()
    if not entry then
        Stealing = false
        if not silent then log("no pack indexed") end
        return false
    end

    local range = entry.prompt.MaxActivationDistance or 10
    teleportTo(entry.pos, range)

    local t0 = os.clock()
    while os.clock() - t0 < 1.2 do
        local hrp = root()
        if not hrp then break end
        if (hrp.Position - entry.pos).Magnitude <= range then break end
        RunService.RenderStepped:Wait()
    end

    if entry.prompt.Parent and entry.prompt.Enabled then
        success = firePrompt(entry.prompt)
    end

    task.wait(CFG.StealCooldown)
    if not (entry.prompt.Parent and entry.prompt.Enabled) then success = true end

    Stealing = false
    if success then log("stole stage", entry.stage) end
    return success
end

--------------------------------------------------------------------
-- LOOPS
--------------------------------------------------------------------
task.spawn(function()
    while true do
        if CFG.AutoSteal then
            if not stealOne(true) then task.wait(0.2) end
        else
            task.wait(0.12)
        end
    end
end)

task.spawn(function()
    while true do
        task.wait(1.5)
        if CFG.AutoSell then
            if not callRemote("sell") then callRemote("sellitems") end
        end
    end
end)

task.spawn(function()
    while true do
        task.wait(2.5)
        if CFG.AutoRebirth then callRemote("rebirth") end
    end
end)

task.spawn(function()
    while true do
        task.wait(3.5)
        if CFG.AutoUpgrade then
            if not callRemote("luck") then callRemote("upgrade") end
        end
    end
end)

task.spawn(function()
    while true do
        task.wait(0.7)
        local hrp = root()
        if CFG.AutoCollect and hrp and firetouchinterest then
            for _, d in ipairs(Workspace:GetDescendants()) do
                if d:IsA("BasePart") and d.Name:lower():find("cash") then
                    if (d.Position - hrp.Position).Magnitude < 30 then
                        pcall(firetouchinterest, hrp, d, 0)
                        pcall(firetouchinterest, hrp, d, 1)
                    end
                end
            end
        end
    end
end)

--------------------------------------------------------------------
-- SPEED
--------------------------------------------------------------------
local function bindCharacter(char)
    local h = char:WaitForChild("Humanoid", 10)
    if not h then return end
    local function push()
        if CFG.SpeedOn then
            h.WalkSpeed = CFG.Speed
            h.UseJumpPower = true
            h.JumpPower = CFG.Jump
        end
    end
    push()
    h:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
        if CFG.SpeedOn and math.abs(h.WalkSpeed - CFG.Speed) > 0.05 then
            h.WalkSpeed = CFG.Speed
        end
    end)
end

LP.CharacterAdded:Connect(function(c)
    task.wait(0.6)
    bindCharacter(c)
end)
if LP.Character then bindCharacter(LP.Character) end

LP.Idled:Connect(function()
    if CFG.AntiAfk then
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end
end)

--------------------------------------------------------------------
-- MOBILE GUI
--------------------------------------------------------------------
local guiParent = (gethui and gethui()) or LP:WaitForChild("PlayerGui")

local gui = Instance.new("ScreenGui")
gui.Name = "SAPMobile"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.Parent = guiParent

-- scale down on narrow screens
local scale = Instance.new("UIScale")
scale.Parent = gui
local function fitScale()
    local w = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize.X or 400
    scale.Scale = math.clamp(w / 420, 0.72, 1)
end
fitScale()
if Workspace.CurrentCamera then
    Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fitScale)
end

-- FAB
local fab = Instance.new("TextButton")
fab.Size = UDim2.fromOffset(50, 50)
fab.Position = UDim2.new(1, -66, 0, 100)
fab.BackgroundColor3 = Color3.fromRGB(38, 90, 58)
fab.BorderSizePixel = 0
fab.Font = Enum.Font.GothamBold
fab.TextSize = 11
fab.TextColor3 = Color3.fromRGB(220, 255, 230)
fab.Text = "SAP"
fab.Parent = gui
Instance.new("UICorner", fab).CornerRadius = UDim.new(1, 0)

-- panel
local main = Instance.new("Frame")
main.Size = UDim2.fromOffset(228, 380)
main.Position = UDim2.new(0, 16, 0, 96)
main.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
main.BorderSizePixel = 0
main.Visible = false
main.Parent = gui
Instance.new("UICorner", main).CornerRadius = UDim.new(0, 10)

local stroke = Instance.new("UIStroke", main)
stroke.Color = Color3.fromRGB(48, 48, 58)

local head = Instance.new("Frame")
head.Size = UDim2.new(1, 0, 0, 30)
head.BackgroundTransparency = 1
head.Parent = main

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -44, 1, 0)
title.Position = UDim2.fromOffset(12, 0)
title.BackgroundTransparency = 1
title.Font = Enum.Font.GothamBold
title.TextSize = 13
title.TextXAlignment = Enum.TextXAlignment.Left
title.TextColor3 = Color3.fromRGB(235, 235, 245)
title.Text = "SAP ENGINE"
title.Parent = head

local closeBtn = Instance.new("TextButton")
closeBtn.Size = UDim2.fromOffset(28, 24)
closeBtn.Position = UDim2.new(1, -34, 0, 3)
closeBtn.BackgroundColor3 = Color3.fromRGB(34, 34, 42)
closeBtn.BorderSizePixel = 0
closeBtn.Font = Enum.Font.GothamBold
closeBtn.TextSize = 12
closeBtn.TextColor3 = Color3.fromRGB(220, 220, 230)
closeBtn.Text = "x"
closeBtn.Parent = head
Instance.new("UICorner", closeBtn).CornerRadius = UDim.new(0, 5)

local status = Instance.new("TextLabel")
status.Size = UDim2.new(1, -24, 0, 14)
status.Position = UDim2.fromOffset(12, 32)
status.BackgroundTransparency = 1
status.Font = Enum.Font.Code
status.TextSize = 10
status.TextXAlignment = Enum.TextXAlignment.Left
status.TextColor3 = Color3.fromRGB(120, 200, 140)
status.Text = "ready"
status.Parent = main

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -20, 1, -142)
scroll.Position = UDim2.fromOffset(10, 52)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 3
scroll.ScrollBarImageColor3 = Color3.fromRGB(70, 70, 85)
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.Parent = main

local layout = Instance.new("UIListLayout", scroll)
layout.Padding = UDim.new(0, 6)
layout.SortOrder = Enum.SortOrder.LayoutOrder

-- touch drag on header
do
    local dragging, startPos, startInput
    head.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true
            startInput = i.Position
            startPos = main.Position
        end
    end)
    UserInput.InputChanged:Connect(function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseMovement) then
            local d = i.Position - startInput
            main.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
        end
    end)
    UserInput.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.Touch or i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = false
        end
    end)
end

local function toggleRow(label, key, onChange)
    local row = Instance.new("TextButton")
    row.Size = UDim2.new(1, 0, 0, 34)
    row.BackgroundColor3 = Color3.fromRGB(30, 30, 36)
    row.BorderSizePixel = 0
    row.AutoButtonColor = false
    row.Font = Enum.Font.Gotham
    row.TextSize = 12
    row.TextXAlignment = Enum.TextXAlignment.Left
    row.Text = "  " .. label
    row.TextColor3 = Color3.fromRGB(210, 210, 220)
    row.Parent = scroll
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 6)

    local function paint()
        local on = CFG[key]
        row.BackgroundColor3 = on and Color3.fromRGB(38, 90, 58) or Color3.fromRGB(30, 30, 36)
        row.TextColor3 = on and Color3.fromRGB(190, 255, 205) or Color3.fromRGB(210, 210, 220)
    end
    paint()

    row.MouseButton1Click:Connect(function()
        CFG[key] = not CFG[key]
        paint()
        if onChange then onChange(CFG[key]) end
    end)
    return row
end

toggleRow("Auto Steal", "AutoSteal", function(v) status.Text = v and "auto steal ON" or "ready" end)
toggleRow("Snipe on spawn", "Snipe")
toggleRow("Speed boost", "SpeedOn")
toggleRow("Auto Collect", "AutoCollect")
toggleRow("Auto Sell", "AutoSell")
toggleRow("Auto Rebirth", "AutoRebirth")
toggleRow("Auto Upgrade Luck", "AutoUpgrade")
toggleRow("Anti AFK", "AntiAfk")

-- stage stepper
local stageRow = Instance.new("Frame")
stageRow.Size = UDim2.new(1, 0, 0, 36)
stageRow.BackgroundColor3 = Color3.fromRGB(30, 30, 36)
stageRow.Parent = scroll
Instance.new("UICorner", stageRow).CornerRadius = UDim.new(0, 6)

local stageLbl = Instance.new("TextLabel")
stageLbl.Size = UDim2.new(1, -96, 1, 0)
stageLbl.Position = UDim2.fromOffset(10, 0)
stageLbl.BackgroundTransparency = 1
stageLbl.Font = Enum.Font.Gotham
stageLbl.TextSize = 12
stageLbl.TextXAlignment = Enum.TextXAlignment.Left
stageLbl.TextColor3 = Color3.fromRGB(210, 210, 220)
stageLbl.Text = "Stage filter"
stageLbl.Parent = stageRow

local function stepper(label, x, delta)
    local b = Instance.new("TextButton")
    b.Size = UDim2.fromOffset(30, 26)
    b.Position = UDim2.new(1, x, 0.5, -13)
    b.BackgroundColor3 = Color3.fromRGB(44, 46, 60)
    b.BorderSizePixel = 0
    b.Font = Enum.Font.GothamBold
    b.TextSize = 14
    b.TextColor3 = Color3.fromRGB(225, 225, 240)
    b.Text = label
    b.Parent = stageRow
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 5)
    b.MouseButton1Click:Connect(function()
        CFG.Stage = math.clamp(CFG.Stage + delta, 0, 10)
        stageLbl.Text = CFG.Stage == 0 and "Stage filter (any)" or ("Stage filter: " .. CFG.Stage)
    end)
end
stepper("-", -70, -1)
stepper("+", -36, 1)

-- bottom action bar
local bar = Instance.new("Frame")
bar.Size = UDim2.new(1, -20, 0, 40)
bar.Position = UDim2.new(0, 10, 1, -82)
bar.BackgroundTransparency = 1
bar.Parent = main

local function actionButton(label, x, w, color, fn)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(w, -6, 1, 0)
    b.Position = UDim2.new(x, 0, 0, 0)
    b.BackgroundColor3 = color
    b.BorderSizePixel = 0
    b.Font = Enum.Font.GothamBold
    b.TextSize = 11
    b.TextColor3 = Color3.fromRGB(235, 235, 245)
    b.Text = label
    b.Parent = bar
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 7)
    b.MouseButton1Click:Connect(fn)
end

actionButton("STEAL", 0, 0.42, Color3.fromRGB(52, 108, 70), function()
    status.Text = "stealing..."
    status.Text = stealOne(false) and "steal fired" or "steal failed"
end)

actionButton("AUTO", 0.42, 0.3, Color3.fromRGB(44, 46, 60), function()
    CFG.AutoSteal = not CFG.AutoSteal
    status.Text = CFG.AutoSteal and "auto steal ON" or "ready"
end)

actionButton("SELL", 0.72, 0.28, Color3.fromRGB(44, 46, 60), function()
    status.Text = (callRemote("sell") or callRemote("sellitems")) and "sell sent" or "no sell remote"
end)

fab.MouseButton1Click:Connect(function() main.Visible = not main.Visible end)
closeBtn.MouseButton1Click:Connect(function() main.Visible = false end)

task.spawn(function()
    while gui.Parent do
        if not CFG.AutoSteal then
            status.Text = ("%d packs"):format(#Packs)
        end
        task.wait(1)
    end
end)

--------------------------------------------------------------------
-- RE-EXEC ON HOP
--------------------------------------------------------------------
if queue_on_teleport and not _G.SAP_Q then
    _G.SAP_Q = true
    pcall(queue_on_teleport, 'loadstring(game:HttpGet("YOUR_RAW_URL_HERE"))()')
end

log("mobile build loaded —", #Packs, "packs indexed")
status.Text = ("%d packs"):format(#Packs)
