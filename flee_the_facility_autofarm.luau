--[[
	Flee the Facility - Auto Farm (script standalone)
	Baseado no modulo 372226183 do script desofuscado (NovoAprendiz).

	Recursos:
	- Auto Farm Completo: teleporta nos computadores, aperta E, resolve o
	  minigame e vai para o proximo PC; no final tenta escapar pela saida.
	- Auto Interact (E): aperta E automaticamente ao teleportar para PC ou saida.
	- Auto Solve Minigame, Slow Beast, NoClip, Anti Beast, Anti Ragdoll, Anti AFK.
	- ESP de Beast, players, computadores, Freeze Pods e Exit Doors.
	- Velocidade, forca do pulo e teleportes manuais.

 Nao usa loadstring e nao depende de bibliotecas externas.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local VirtualInputManager = game:GetService("VirtualInputManager")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local statusLabel = nil

local State = {
	AutoFarm = false,
	AutoInteractE = true,
	AutoSolveMinigame = false,
	SlowBeast = false,
	NoClip = false,
	AntiBeast = false,
	AntiRagdoll = false,
	AntiAFK = false,
	ESPBeast = false,
	ESPPlayers = false,
	ESPComputers = false,
	ESPFreezePods = false,
	ESPExitDoors = false,
	WalkSpeed = 16,
	JumpPower = 50,
}

local farm = {
	running = false,
	solving = false,
	lastTry = {},
}

local savedCollide = {}
local espObjects = {}
local antiBeastCooldown = 0
local antiAFKNext = 0
local lastMinigameShot = 0
local activeTween = nil

-- ============================================================
-- Helpers gerais
-- ============================================================

local function getHRP()
	local ch = LocalPlayer.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
	local ch = LocalPlayer.Character
	return ch and ch:FindFirstChildOfClass("Humanoid")
end

local function notify(text)
	if statusLabel and statusLabel.Parent then
		statusLabel.Text = tostring(text)
	end
	print("[FleeAutoFarm] " .. tostring(text))
end

local function isBeast(player)
	local stats = player:FindFirstChild("TempPlayerStatsModule")
	local flag = stats and stats:FindFirstChild("IsBeast")
	if flag and flag:IsA("BoolValue") then
		return flag.Value == true
	end
	local ch = player.Character
	if ch and ch:FindFirstChild("Hammer") then
		return true
	end
	return ch ~= nil and ch:FindFirstChild("BeastPowers") ~= nil
end

local function computerPart(model)
	if not model then
		return nil
	end
	local part = model:FindFirstChild("ComputerTable")
	if part and part:IsA("BasePart") then
		return part
	end
	if model.PrimaryPart then
		return model.PrimaryPart
	end
	return model:FindFirstChildWhichIsA("BasePart", true)
end

local function doorPart(door)
	if not door then
		return nil
	end
	if door.PrimaryPart then
		return door.PrimaryPart
	end
	return door:FindFirstChildWhichIsA("BasePart", true)
end

local function getComputers()
	local list = {}
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("Model") and d.Name == "ComputerTable" then
			table.insert(list, d)
		end
	end
	local hrp = getHRP()
	if hrp then
		local origin = hrp.Position
		table.sort(list, function(a, b)
			local pa, pb = computerPart(a), computerPart(b)
			if not pa then
				return false
			end
			if not pb then
				return true
			end
			return (pa.Position - origin).Magnitude < (pb.Position - origin).Magnitude
		end)
	end
	return list
end

local function isHacked(model)
	if not model then
		return false
	end
	local function flagName(name)
		local n = tostring(name):lower()
		return n:find("hack") or n:find("complete") or n:find("done") or n:find("finish") or n:find("solved")
	end
	for k, v in pairs(model:GetAttributes()) do
		if flagName(k) then
			if v == true then
				return true
			end
			if type(v) == "number" and v >= 1 then
				return true
			end
		end
	end
	local hasPrompt = false
	local promptEnabled = false
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BoolValue") and d.Value == true and flagName(d.Name) then
			return true
		end
		if (d:IsA("IntValue") or d:IsA("NumberValue")) and d.Value >= 1 and flagName(d.Name) then
			return true
		end
		if d:IsA("ProximityPrompt") then
			hasPrompt = true
			if d.Enabled then
				promptEnabled = true
			end
		end
	end
	-- Depois de hackeado o jogo normalmente desliga o prompt do PC.
	if hasPrompt and not promptEnabled then
		return true
	end
	return false
end

local function getExitDoors()
	local list = {}
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("Model") and d.Name == "ExitDoor" then
			table.insert(list, d)
		end
	end
	return list
end

local function getFreezePods()
	local list = {}
	for _, d in ipairs(Workspace:GetDescendants()) do
		if d:IsA("Model") and d.Name == "FreezePod" then
			table.insert(list, d)
		end
	end
	return list
end

local function nearestExitDoor()
	local hrp = getHRP()
	local best, bestDist = nil, math.huge
	for _, door in ipairs(getExitDoors()) do
		local part = doorPart(door)
		if part and hrp then
			local dist = (part.Position - hrp.Position).Magnitude
			if dist < bestDist then
				best, bestDist = door, dist
			end
		elseif not best then
			best = door
		end
	end
	return best
end

local function readyExitDoor()
	local hrp = getHRP()
	local best, bestDist = nil, math.huge
	for _, door in ipairs(getExitDoors()) do
		local ready = false
		for _, d in ipairs(door:GetDescendants()) do
			if (d:IsA("ProximityPrompt") or d:IsA("ClickDetector")) and d.Enabled then
				ready = true
				break
			end
		end
		if ready then
			local part = doorPart(door)
			local dist = math.huge
			if part and hrp then
				dist = (part.Position - hrp.Position).Magnitude
			end
			if not best or dist < bestDist then
				best, bestDist = door, dist
			end
		end
	end
	return best
end

local function computerColor(model)
	local screen = model:FindFirstChild("Screen", true)
	if screen and screen:IsA("BasePart") then
		return screen.Color
	end
	return Color3.fromRGB(0, 150, 255)
end

-- ============================================================
-- Interacao (E) e teleportes
-- ============================================================

local function sendE(hold)
	hold = tonumber(hold) or 0.2
	pcall(function()
		VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.E, false, game)
	end)
	task.wait(hold)
	pcall(function()
		VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.E, false, game)
	end)
end

local function firePrompt(prompt)
	if not prompt or not prompt:IsA("ProximityPrompt") or not prompt.Enabled then
		return false
	end
	local fired = false
	pcall(function()
		local genv = (getgenv and getgenv()) or _G
		if genv and type(genv.fireproximityprompt) == "function" then
			genv.fireproximityprompt(prompt)
			fired = true
		end
	end)
	if not fired then
		pcall(function()
			prompt.RequiresLineOfSight = false
			local hold = math.max(0.05, math.min(tonumber(prompt.HoldDuration) or 0.2, 1.0))
			pcall(function()
				prompt:InputHoldBegin()
			end)
			task.wait(hold)
			pcall(function()
				prompt:InputHoldEnd()
			end)
			fired = true
		end)
	end
	return fired
end

local function triggerPrompts(model, hold)
	local triggered = false
	local function try(prompt)
		if prompt and prompt:IsA("ProximityPrompt") and prompt.Enabled then
			if firePrompt(prompt) then
				triggered = true
			end
		end
	end
	if model then
		for _, d in ipairs(model:GetDescendants()) do
			if d:IsA("ProximityPrompt") then
				try(d)
			end
		end
		if not triggered then
			local click = model:FindFirstChildWhichIsA("ClickDetector", true)
			if click and click.Enabled then
				pcall(function()
					local genv = (getgenv and getgenv()) or _G
					if genv and type(genv.fireclickdetector) == "function" then
						genv.fireclickdetector(click)
					end
				end)
			end
		end
	end
	if not triggered then
		local hrp = getHRP()
		if hrp then
			for _, d in ipairs(Workspace:GetDescendants()) do
				if d:IsA("ProximityPrompt") and d.Enabled then
					local parent = d.Parent
					if parent and parent:IsA("BasePart") and (parent.Position - hrp.Position).Magnitude <= 14 then
						try(d)
					end
				end
			end
		end
	end
	sendE(hold or 0.2)
	return triggered
end

-- Move o personagem de forma suave (tween proporcional a distancia) para
-- evitar mudancas bruscas de posicao que o anticheat do jogo detecta.
local function moveToCFrame(targetCFrame)
	local hrp = getHRP()
	if not hrp then
		return false
	end
	local dist = (targetCFrame.Position - hrp.Position).Magnitude
	if dist < 1 then
		return true
	end
	local duration = math.clamp(dist / 80, 0.35, 3.5)
	if activeTween then
		pcall(function()
			activeTween:Cancel()
		end)
		activeTween = nil
	end
	pcall(function()
		hrp.AssemblyLinearVelocity = Vector3.zero
	end)
	local done = false
	local ok = pcall(function()
		local tween = TweenService:Create(hrp, TweenInfo.new(duration, Enum.EasingStyle.Linear), { CFrame = targetCFrame })
		activeTween = tween
		tween.Completed:Connect(function()
			done = true
		end)
		tween:Play()
	end)
	if not ok then
		pcall(function()
			hrp.CFrame = targetCFrame
		end)
		return true
	end
	local t0 = os.clock()
	while not done and hrp.Parent and os.clock() - t0 < duration + 0.5 do
		task.wait(0.03)
	end
	activeTween = nil
	return true
end

local function teleportToComputer(model)
	local part = computerPart(model)
	if not getHRP() or not part then
		return false
	end
	local offset = part.CFrame.LookVector * 5
	local target = CFrame.new(part.Position + offset) * CFrame.Angles(0, math.atan2(offset.X, offset.Z), 0)
	return moveToCFrame(target)
end

local function teleportToExitDoor(door)
	local part = doorPart(door)
	if not getHRP() or not part then
		return false
	end
	return moveToCFrame(part.CFrame * CFrame.new(0, 0, 5))
end

local function applyStats()
	local hum = getHumanoid()
	if hum then
		pcall(function()
			hum.WalkSpeed = State.WalkSpeed
			hum.UseJumpPower = true
			hum.JumpPower = State.JumpPower
		end)
	end
end

local function restoreCollide()
	for part, val in pairs(savedCollide) do
		if part and part.Parent then
			pcall(function()
				part.CanCollide = val
			end)
		end
	end
	table.clear(savedCollide)
end

local function restoreRagdoll()
	local ch = LocalPlayer.Character
	if not ch then
		return
	end
	for _, d in ipairs(ch:GetDescendants()) do
		if d:IsA("BallSocketConstraint") then
			d.Enabled = true
		end
	end
end

local function teleportToNextComputer()
	local computers = getComputers()
	if #computers == 0 then
		notify("Nenhum computador encontrado.")
		return
	end
	local target = nil
	for _, comp in ipairs(computers) do
		if not isHacked(comp) then
			target = comp
			break
		end
	end
	target = target or computers[1]
	if teleportToComputer(target) then
		notify("Teleportado para computador.")
		if State.AutoInteractE then
			triggerPrompts(target, 0.3)
		end
	end
end

local function teleportToExitDoorManual()
	local door = readyExitDoor() or nearestExitDoor()
	if not door then
		notify("Nenhuma ExitDoor encontrada.")
		return
	end
	if teleportToExitDoor(door) then
		notify("Teleportado para ExitDoor.")
		if State.AutoInteractE then
			triggerPrompts(door, 0.6)
		end
	end
end

-- ============================================================
-- Auto Farm
-- ============================================================

local startFarm

local function waitHackFinished(target, timeout)
	farm.solving = true
	local t0 = os.clock()
	local lastPrompt = 0
	while State.AutoFarm and not isHacked(target) and os.clock() - t0 < timeout do
		local hum = getHumanoid()
		if hum and hum.Health <= 0 then
			break
		end
		-- So reenvia o E/prompt no inicio (para abrir o minigame).
		-- Depois disso nao aperta mais E, para nao cancelar o minigame aberto.
		if os.clock() - t0 < 2.5 and os.clock() - lastPrompt >= 0.8 then
			lastPrompt = os.clock()
			triggerPrompts(target, 0.2)
		end
		task.wait(0.1)
	end
	farm.solving = false
	return isHacked(target)
end

local function farmLoop()
	while State.AutoFarm do
		local hrp = getHRP()
		if not hrp then
			task.wait(0.25)
		else
			local computers = getComputers()
			local pending = {}
			for _, comp in ipairs(computers) do
				if not isHacked(comp) then
					table.insert(pending, comp)
				end
			end
			local now = os.clock()
			local target = nil
			for _, comp in ipairs(pending) do
				local last = farm.lastTry[comp]
				if not last or now - last >= 7 then
					target = comp
					break
				end
			end
			if #pending == 0 then
				-- Todos os PCs concluidos: tenta sair pela porta pronta.
				local door = readyExitDoor() or nearestExitDoor()
				if door then
					if teleportToExitDoor(door) then
						task.wait(0.2)
						triggerPrompts(door, 0.6)
						local t0 = os.clock()
						while State.AutoFarm and os.clock() - t0 < 2.0 do
							task.wait(0.5)
							triggerPrompts(door, 0.5)
						end
						task.wait(0.3)
					end
				else
					task.wait(0.3)
				end
			elseif target then
				farm.lastTry[target] = os.clock()
				local hacked = isHacked(target)
				if not hacked and teleportToComputer(target) then
					task.wait(0.15)
					triggerPrompts(target, 0.25)
					-- Hackear um PC leva cerca de 1 minuto. Espera terminar
					-- antes de ir para o proximo PC (limite de seguranca 75s).
					hacked = waitHackFinished(target, 75)
					if hacked then
						notify("Computador hackeado.")
					end
					task.wait(0.15)
				end
			else
				-- Todos os PCs pendentes foram tentados ha pouco;
				-- tenta a porta pronta ou aguarda o cooldown.
				local door = readyExitDoor()
				if door then
					if teleportToExitDoor(door) then
						task.wait(0.2)
						triggerPrompts(door, 0.6)
						task.wait(1.0)
					end
				else
					task.wait(0.3)
				end
			end
		end
	end
	farm.solving = false
	farm.running = false
	if State.AutoFarm then
		startFarm()
	end
end

startFarm = function()
	if farm.running then
		task.spawn(function()
			while farm.running do
				task.wait(0.1)
			end
			if State.AutoFarm then
				startFarm()
			end
		end)
		return
	end
	farm.running = true
	table.clear(farm.lastTry)
	task.spawn(farmLoop)
end

-- ============================================================
-- ESP
-- ============================================================

local function makeBillboard(adornee, text, color, offsetY, sizeY)
	local bb = Instance.new("BillboardGui")
	bb.Name = "ESP_Billboard"
	bb.Adornee = adornee
	bb.Size = UDim2.new(0, 100, 0, sizeY or 28)
	bb.StudsOffset = Vector3.new(0, offsetY or 2, 0)
	bb.AlwaysOnTop = true
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 1, 0)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = color
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Parent = bb
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Thickness = 1.5
	stroke.Parent = label
	bb.Parent = adornee
	return bb
end

local function makeHighlight(adornee, color)
	local hl = Instance.new("Highlight")
	hl.Name = "ESP_Highlight"
	hl.Adornee = adornee
	hl.FillColor = color
	hl.FillTransparency = 0.7
	hl.OutlineColor = color
	hl.OutlineTransparency = 0
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.Parent = adornee
	return hl
end

local function addESPToPlayer(character, color, text)
	local head = character:FindFirstChild("Head")
	if not head then
		return
	end
	local hl = makeHighlight(character, color)
	local bb = makeBillboard(head, text, color, 1.2, 20)
	espObjects[character] = { highlight = hl, billboard = bb }
end

local function addESPToPart(part, color, text)
	local hl = makeHighlight(part, color)
	local bb = makeBillboard(part, text, color, 2, 24)
	espObjects[part] = { highlight = hl, billboard = bb }
end

local function updateESP()
	for _, data in pairs(espObjects) do
		if data.highlight then
			pcall(function()
				data.highlight:Destroy()
			end)
		end
		if data.billboard then
			pcall(function()
				data.billboard:Destroy()
			end)
		end
	end
	table.clear(espObjects)
	local any = State.ESPBeast or State.ESPPlayers or State.ESPComputers or State.ESPFreezePods or State.ESPExitDoors
	if not any then
		return
	end
	if State.ESPBeast or State.ESPPlayers then
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LocalPlayer and p.Character then
				local beast = isBeast(p)
				if beast and State.ESPBeast then
					addESPToPlayer(p.Character, Color3.fromRGB(255, 0, 0), "BEAST: " .. p.Name)
				elseif not beast and State.ESPPlayers then
					addESPToPlayer(p.Character, Color3.fromRGB(0, 255, 0), p.Name)
				end
			end
		end
	end
	if State.ESPComputers then
		for _, model in ipairs(getComputers()) do
			local part = computerPart(model)
			if part then
				addESPToPart(part, computerColor(model), "Computer")
			end
		end
	end
	if State.ESPFreezePods then
		for _, model in ipairs(getFreezePods()) do
			local part = computerPart(model)
			if part then
				addESPToPart(part, Color3.fromRGB(100, 100, 255), "Freeze Pod")
			end
		end
	end
	if State.ESPExitDoors then
		for _, model in ipairs(getExitDoors()) do
			local part = doorPart(model)
			if part then
				addESPToPart(part, Color3.fromRGB(0, 255, 100), "Exit Door")
			end
		end
	end
end

-- ============================================================
-- Interface
-- ============================================================

local guiParent = (gethui and gethui()) or LocalPlayer:WaitForChild("PlayerGui")
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "FleeAutoFarm"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = guiParent

local frame = Instance.new("Frame")
frame.Name = "Main"
frame.Size = UDim2.fromOffset(380, 560)
frame.Position = UDim2.new(0, 40, 0.5, -280)
frame.BackgroundColor3 = Color3.fromRGB(22, 24, 30)
frame.BorderSizePixel = 0
frame.Active = true
frame.Parent = screenGui
local frameCorner = Instance.new("UICorner")
frameCorner.CornerRadius = UDim.new(0, 8)
frameCorner.Parent = frame

local titleBar = Instance.new("Frame")
titleBar.Name = "TitleBar"
titleBar.Size = UDim2.new(1, 0, 0, 32)
titleBar.BackgroundColor3 = Color3.fromRGB(16, 18, 23)
titleBar.BorderSizePixel = 0
titleBar.Parent = frame
local titleCorner = Instance.new("UICorner")
titleCorner.CornerRadius = UDim.new(0, 8)
titleCorner.Parent = titleBar

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -70, 1, 0)
title.Position = UDim2.fromOffset(10, 0)
title.BackgroundTransparency = 1
title.Text = "Flee the Facility - Auto Farm"
title.TextColor3 = Color3.fromRGB(235, 238, 245)
title.Font = Enum.Font.GothamBold
title.TextSize = 14
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = titleBar

local hint = Instance.new("TextLabel")
hint.Size = UDim2.fromOffset(60, 32)
hint.Position = UDim2.new(1, -64, 0, 0)
hint.BackgroundTransparency = 1
hint.Text = "RShift"
hint.TextColor3 = Color3.fromRGB(120, 130, 150)
hint.Font = Enum.Font.Gotham
hint.TextSize = 11
hint.TextXAlignment = Enum.TextXAlignment.Right
hint.Parent = titleBar

local scroll = Instance.new("ScrollingFrame")
scroll.Size = UDim2.new(1, -16, 1, -68)
scroll.Position = UDim2.fromOffset(8, 40)
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.ScrollBarThickness = 4
scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.Parent = frame

local layout = Instance.new("UIListLayout")
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Padding = UDim.new(0, 6)
layout.Parent = scroll

statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -16, 0, 18)
statusLabel.Position = UDim2.new(0, 8, 1, -22)
statusLabel.BackgroundTransparency = 1
statusLabel.TextColor3 = Color3.fromRGB(160, 170, 190)
statusLabel.Font = Enum.Font.Gotham
statusLabel.TextSize = 11
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.Text = "Pronto"
statusLabel.Parent = frame

local nextOrder = 0

local function addRow(height)
	nextOrder = nextOrder + 1
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, 0, 0, height or 32)
	row.BackgroundColor3 = Color3.fromRGB(31, 35, 44)
	row.BorderSizePixel = 0
	row.LayoutOrder = nextOrder
	row.Parent = scroll
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 5)
	corner.Parent = row
	return row
end

local function addSection(text)
	nextOrder = nextOrder + 1
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, 0, 0, 24)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = Color3.fromRGB(110, 190, 255)
	label.Font = Enum.Font.GothamBold
	label.TextSize = 14
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.LayoutOrder = nextOrder
	label.Parent = scroll
	return label
end

local function addToggle(text, key, callback)
	local row = addRow(32)
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -76, 1, 0)
	label.Position = UDim2.fromOffset(10, 0)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = Color3.fromRGB(235, 238, 245)
	label.Font = Enum.Font.Gotham
	label.TextSize = 13
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = row
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.fromOffset(58, 22)
	btn.Position = UDim2.new(1, -66, 0.5, -11)
	btn.BackgroundColor3 = Color3.fromRGB(58, 63, 74)
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 12
	btn.Text = "OFF"
	btn.AutoButtonColor = true
	btn.BorderSizePixel = 0
	btn.Parent = row
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = btn
	local function refresh()
		local on = State[key] == true
		btn.Text = on and "ON" or "OFF"
		btn.BackgroundColor3 = on and Color3.fromRGB(36, 150, 90) or Color3.fromRGB(58, 63, 74)
	end
	btn.MouseButton1Click:Connect(function()
		State[key] = not State[key]
		refresh()
		if callback then
			callback(State[key])
		end
	end)
	refresh()
	return row
end

local function addButton(text, callback)
	local row = addRow(32)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 1, 0)
	btn.BackgroundTransparency = 1
	btn.Text = text
	btn.TextColor3 = Color3.fromRGB(225, 230, 240)
	btn.Font = Enum.Font.Gotham
	btn.TextSize = 13
	btn.Parent = row
	btn.MouseButton1Click:Connect(function()
		local ok, err = pcall(callback)
		if not ok then
			warn("[FleeAutoFarm] " .. tostring(err))
		end
	end)
	return row
end

local function addSlider(text, key, minValue, maxValue)
	local row = addRow(48)
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -70, 0, 20)
	label.Position = UDim2.fromOffset(10, 2)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextColor3 = Color3.fromRGB(235, 238, 245)
	label.Font = Enum.Font.Gotham
	label.TextSize = 13
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Parent = row
	local valueLabel = Instance.new("TextLabel")
	valueLabel.Size = UDim2.fromOffset(56, 20)
	valueLabel.Position = UDim2.new(1, -64, 0, 2)
	valueLabel.BackgroundTransparency = 1
	valueLabel.TextColor3 = Color3.fromRGB(110, 190, 255)
	valueLabel.Font = Enum.Font.GothamBold
	valueLabel.TextSize = 13
	valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	valueLabel.Parent = row
	local bar = Instance.new("Frame")
	bar.Size = UDim2.new(1, -20, 0, 14)
	bar.Position = UDim2.fromOffset(10, 26)
	bar.BackgroundColor3 = Color3.fromRGB(55, 60, 72)
	bar.BorderSizePixel = 0
	bar.Parent = row
	local barCorner = Instance.new("UICorner")
	barCorner.CornerRadius = UDim.new(0, 4)
	barCorner.Parent = bar
	local fill = Instance.new("Frame")
	fill.Size = UDim2.new(0, 0, 1, 0)
	fill.BackgroundColor3 = Color3.fromRGB(70, 150, 240)
	fill.BorderSizePixel = 0
	fill.Parent = bar
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 4)
	fillCorner.Parent = fill
	local function refresh()
		local v = tonumber(State[key]) or minValue
		valueLabel.Text = tostring(math.floor(v + 0.5))
		local alpha = math.clamp((v - minValue) / (maxValue - minValue), 0, 1)
		fill.Size = UDim2.new(alpha, 0, 1, 0)
	end
	local dragging = false
	local function setFromX(x)
		local alpha = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
		local v = math.floor(minValue + alpha * (maxValue - minValue) + 0.5)
		State[key] = v
		refresh()
		applyStats()
	end
	bar.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			setFromX(input.Position.X)
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			setFromX(input.Position.X)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
	refresh()
	return row
end

addSection("Auto Farm")
addToggle("Auto Farm Completo", "AutoFarm", function(on)
	if on then
		startFarm()
	end
end)
addToggle("Auto Solve Minigame", "AutoSolveMinigame")
addToggle("Auto Interact (E)", "AutoInteractE")
addToggle("Slow Beast", "SlowBeast")

addSection("Teleporte")
addButton("Teleportar para o proximo PC", teleportToNextComputer)
addButton("Teleportar para ExitDoor", teleportToExitDoorManual)

addSection("Player")
addSlider("Velocidade", "WalkSpeed", 16, 200)
addSlider("Forca do Pulo", "JumpPower", 50, 300)
addToggle("NoClip", "NoClip", function(on)
	if not on then
		restoreCollide()
	end
end)

addSection("Seguranca")
addToggle("Anti Beast", "AntiBeast")
addToggle("Anti Ragdoll", "AntiRagdoll", function(on)
	if not on then
		restoreRagdoll()
	end
end)
addToggle("Anti AFK", "AntiAFK", function(on)
	if on then
		antiAFKNext = os.clock() + 300
	end
end)

addSection("ESP")
addToggle("ESP Beast", "ESPBeast")
addToggle("ESP Players", "ESPPlayers")
addToggle("ESP Computers", "ESPComputers")
addToggle("ESP Freeze Pods", "ESPFreezePods")
addToggle("ESP Exit Doors", "ESPExitDoors")

-- Arrastar janela
local draggingWindow = false
local dragStart = nil
local startPos = nil
titleBar.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		draggingWindow = true
		dragStart = input.Position
		startPos = frame.Position
		input.Changed:Connect(function()
			if input.UserInputState == Enum.UserInputState.End then
				draggingWindow = false
			end
		end)
	end
end)
UserInputService.InputChanged:Connect(function(input)
	if draggingWindow and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local delta = input.Position - dragStart
		frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
	end
end)

-- Abrir/fechar com RightShift
UserInputService.InputBegan:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.RightShift then
		screenGui.Enabled = not screenGui.Enabled
	end
end)

-- ============================================================
-- Loops principais
-- ============================================================

RunService.Heartbeat:Connect(function()
	local now = os.clock()
	if State.AutoSolveMinigame or farm.solving then
		if now - lastMinigameShot >= 0.1 then
			lastMinigameShot = now
			local remote = ReplicatedStorage:FindFirstChild("RemoteEvent")
			if remote and remote:IsA("RemoteEvent") then
				pcall(function()
					remote:FireServer("SetPlayerMinigameResult", true)
				end)
			end
		end
	end
	local ch = LocalPlayer.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	if State.NoClip and ch then
		for _, d in ipairs(ch:GetDescendants()) do
			if d:IsA("BasePart") then
				if savedCollide[d] == nil then
					savedCollide[d] = d.CanCollide
				end
				d.CanCollide = false
			end
		end
	elseif next(savedCollide) ~= nil then
		restoreCollide()
	end
	if State.AntiRagdoll and ch then
		if hum then
			hum.PlatformStand = false
			hum.Sit = false
		end
		for _, d in ipairs(ch:GetDescendants()) do
			if d:IsA("BallSocketConstraint") then
				d.Enabled = false
			end
		end
	end
	if State.SlowBeast then
		for _, p in ipairs(Players:GetPlayers()) do
			if p ~= LocalPlayer and isBeast(p) then
				local bch = p.Character
				local bp = bch and bch:FindFirstChild("BeastPowers")
				local ev = bp and bp:FindFirstChild("PowersEvent")
				if ev and ev:IsA("RemoteEvent") then
					pcall(function()
						ev:FireServer("Jumped")
					end)
				end
			end
		end
	end
	if State.AntiBeast then
		local hrp = getHRP()
		if hrp and now - antiBeastCooldown >= 3 then
			for _, p in ipairs(Players:GetPlayers()) do
				if p ~= LocalPlayer and isBeast(p) then
					local bhrp = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
					if bhrp and (hrp.Position - bhrp.Position).Magnitude < 30 then
						antiBeastCooldown = now
						local door = readyExitDoor() or nearestExitDoor()
						local dpart = door and doorPart(door)
						if dpart then
							task.spawn(function()
								moveToCFrame(dpart.CFrame * CFrame.new(0, 0, 8))
							end)
							notify("Anti Beast: indo para ExitDoor.")
						else
							task.spawn(function()
								moveToCFrame(CFrame.new(126, 4, -373))
							end)
							notify("Anti Beast: indo para posicao segura.")
						end
						break
					end
				end
			end
		end
	end
	if State.AntiAFK and hum then
		if now >= antiAFKNext then
			antiAFKNext = now + 300
			pcall(function()
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
			end)
		end
	end
end)

task.spawn(function()
	while true do
		updateESP()
		task.wait(0.5)
	end
end)

task.spawn(function()
	while true do
		local computers = getComputers()
		local pending = 0
		for _, comp in ipairs(computers) do
			if not isHacked(comp) then
				pending = pending + 1
			end
		end
		if statusLabel and statusLabel.Parent then
			statusLabel.Text = string.format("Farm: %s | PCs: %d | Pendentes: %d", State.AutoFarm and "ON" or "OFF", #computers, pending)
		end
		task.wait(1)
	end
end)

LocalPlayer.CharacterAdded:Connect(function()
	table.clear(farm.lastTry)
	table.clear(savedCollide)
	task.wait(0.5)
	applyStats()
end)

applyStats()
print("[FleeAutoFarm] Script carregado. RightShift abre/fecha a janela.")
