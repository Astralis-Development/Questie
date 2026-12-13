--[[
	Questie demo controller.

	This LocalScript is only a usage example for the library in
	src/shared/Questie.lua. The menu itself is strictly VR: it stays hidden
	unless VR is active and the hand selected in Lib.new is tracked.

	The world helpers are normal client-side instances, so they are also
	visible in Studio without a headset. That makes them easy to inspect while
	building, even though the menu cannot be opened outside VR.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local QUESTIE_SOURCE = "https://raw.githubusercontent.com/Astralis-Development/Questie/refs/heads/main/src/"

-- A built place has the modules under ReplicatedStorage.Shared. When the demo
-- is executed as a loadstring in another place, fall back to GitHub.
local Shared = ReplicatedStorage:FindFirstChild("Shared")
local Questie
local GorillaTagMovement
if Shared and Shared:FindFirstChild("Questie") and Shared:FindFirstChild("GorillaTagMovement") then
	Questie = require(Shared.Questie)
	GorillaTagMovement = require(Shared.GorillaTagMovement)
else
	Questie = loadstring(game:HttpGet(QUESTIE_SOURCE .. "shared/Questie.lua"))()
	GorillaTagMovement = loadstring(game:HttpGet(QUESTIE_SOURCE .. "shared/GorillaTagMovement.lua"))()
end

local ACCENT = Color3.fromRGB(0, 230, 150)
local DEMO_CENTER = Vector3.new(0, 5, -10)

local Menu = Questie.new({
	Title = "Questie Demo",
	AccentColor = ACCENT,
	Scale = 0.5,
	Hand = "Left",
})

-- Categories ---------------------------------------------------------------

local Main = Menu:AddCategory("Main")
local World = Menu:AddCategory("World")
local VRTab = Menu:AddCategory("VR")
local Settings = Menu:AddCategory("Settings")

-- Main ---------------------------------------------------------------------

Main:AddButton({
	Label = "Print Hello",
	Callback = function()
		print("[Questie demo] Button pressed")
	end,
})

local demoToggle = Main:AddToggle({
	Label = "Demo Toggle",
	Value = true,
	Callback = function(value)
		print("[Questie demo] Toggle is now " .. tostring(value))
	end,
})

-- World visuals ------------------------------------------------------------

local tracer = Menu:Line(
	DEMO_CENTER - Vector3.new(8, 2, 0),
	DEMO_CENTER + Vector3.new(8, 2, 0),
	ACCENT
)

local box = Menu:Box(DEMO_CENTER + Vector3.new(0, 4, 0), Vector3.new(2.5, 2.5, 2.5), ACCENT, false)
local boxhandle = Menu:Boxhandle(DEMO_CENTER - Vector3.new(0, 2, 0), Vector3.new(2.5, 2.5, 2.5), ACCENT, false)
local text = Menu:Text(DEMO_CENTER + Vector3.new(0, 7, 0), "Questie", 32, Color3.new(1, 1, 1), Enum.Font.GothamBold, true)
local readout = Menu:Text(DEMO_CENTER + Vector3.new(0, 9, 0), "", 24, Color3.new(1, 1, 1), Enum.Font.Code, true)

local tracerLength = 16
local pointerRayEnabled = false
local readoutEnabled = true
local pointerLine = Menu:Line(Vector3.zero, Vector3.zero, ACCENT, true)
pointerLine:SetVisible(false)

local function updateTracer()
	tracer:SetOriginTarget(
		DEMO_CENTER - Vector3.new(tracerLength * 0.5, 2, 0),
		DEMO_CENTER + Vector3.new(tracerLength * 0.5, 2, 0)
	)
end
updateTracer()

Main:AddSlider({
	Label = "Tracer Length",
	Min = 1,
	Max = 30,
	Value = tracerLength,
	Step = 0.5,
	Callback = function(value)
		tracerLength = value
		updateTracer()
		print("[Questie demo] Slider is now " .. tostring(value))
	end,
})

Main:AddInput({
	Label = "Input",
	Value = "ExampleText",
	Callback = function(value)
		print('[Questie demo] Input value got updated to "' .. value .. '"')
	end,
})

Main:AddColorpicker({
	Label = "World Color",
	Value = ACCENT,
	Callback = function(value)
		tracer:SetColor(value)
		box:SetColor(value)
		boxhandle:SetColor(value)
		pointerLine:SetColor(value)
		print("[Questie demo] Color Picker changed to " .. tostring(value))
	end,
})

-- World category toggles ---------------------------------------------------

World:AddToggle({
	Label = "Line",
	Value = true,
	Callback = function(value)
		tracer:SetVisible(value)
	end,
})

World:AddToggle({
	Label = "Box",
	Value = true,
	Callback = function(value)
		box:SetVisible(value)
	end,
})

World:AddToggle({
	Label = "Boxhandle",
	Value = true,
	Callback = function(value)
		boxhandle:SetVisible(value)
	end,
})

World:AddToggle({
	Label = "Text",
	Value = true,
	Callback = function(value)
		text:SetVisible(value)
		readout:SetVisible(value and readoutEnabled)
	end,
})

World:AddButton({
	Label = "Recolor World Helpers",
	Callback = function()
		local hue = (os.clock() * 0.15) % 1
		local color = Color3.fromHSV(hue, 0.8, 1)
		tracer:SetColor(color)
		box:SetColor(color)
		boxhandle:SetColor(color)
		pointerLine:SetColor(color)
	end,
})

-- Settings ----------------------------------------------------------------

local demoAlive = true

local gorillaMovement = GorillaTagMovement.new(Menu, {
	ShowRemoteHands = true,
	-- GroundSupport = false,
	-- Uncomment to give the body a physical hitbox. Number = cube side.
	-- TorsoHitboxSize = Vector3.new(2, 2, 1),
})

Settings:AddToggle({
	Label = "Gorilla Tag Movement",
	Value = false,
	Callback = function(value)
		gorillaMovement:SetEnabled(value)
		print("[Questie demo] Gorilla Tag movement " .. (value and "enabled" or "disabled"))
	end,
})

Settings:AddToggle({
	Label = "Remote Hand Balls",
	Value = true,
	Callback = function(value)
		gorillaMovement:SetRemoteHandsEnabled(value)
	end,
})

Settings:AddButton({
	Label = "Destroy Menu",
	Callback = function()
		if not demoAlive then
			return
		end
		demoAlive = false

		-- The movement module owns its folder and the humanoid state, so it
		-- has to go before the menu it reads input from.
		gorillaMovement:Destroy()
		Menu:Destroy()
		_G.QuestieDemoMenu = nil
		_G.QuestieDemoMovement = nil
		print("[Questie demo] Menu destroyed")
	end,
})

-- VR / input snapshot ------------------------------------------------------

local function formatSnapshot(snapshot)
	return string.format(
		"VR %s  L %.2f/%.2f  R %.2f/%.2f  A %s  B %s  X %s  Y %s",
		snapshot.VREnabled and "ON" or "OFF",
		snapshot.LeftTrigger,
		snapshot.LeftGrip,
		snapshot.RightTrigger,
		snapshot.RightGrip,
		snapshot.A and "1" or "0",
		snapshot.B and "1" or "0",
		snapshot.X and "1" or "0",
		snapshot.Y and "1" or "0"
	)
end

VRTab:AddButton({
	Label = "Print GetInputs()",
	Callback = function()
		local snapshot = Menu:GetInputs()
		print("[Questie demo] GetInputs():", snapshot)
		print("[Questie demo] " .. formatSnapshot(snapshot))
	end,
})

VRTab:AddToggle({
	Label = "Live Input Readout",
	Value = true,
	Callback = function(value)
		readoutEnabled = value
		readout:SetVisible(value)
	end,
})

VRTab:AddToggle({
	Label = "Pointer Ray",
	Value = false,
	Callback = function(value)
		pointerRayEnabled = value
		if not value then
			pointerLine:SetVisible(false)
		end
	end,
})

readout:SetText(formatSnapshot(Menu:GetInputs()))

-- Refresh the readout and pointer ray a few times per second. Rendering them
-- every frame is unnecessary and this keeps the demo easy to read in VR.
local elapsed = 0
RunService.Heartbeat:Connect(function(dt)
	if not demoAlive then
		return
	end
	elapsed += dt
	if elapsed < 0.15 then
		return
	end
	elapsed = 0

	local snapshot = Menu:GetInputs()

	if readoutEnabled then
		readout:SetText(formatSnapshot(snapshot))
	end

	if pointerRayEnabled and snapshot.Pointer then
		local pointer = snapshot.Pointer
		pointerLine:SetOriginTarget(pointer.Origin, pointer.Origin + pointer.Direction * 6)
		pointerLine:SetVisible(true)
	else
		pointerLine:SetVisible(false)
	end
end)

-- A small example of reacting to controller buttons outside the menu. This
-- uses GetInputs rather than a separate input connection, so it always agrees
-- with what the library sees.
local lastA = false
RunService.Heartbeat:Connect(function()
	if not demoAlive then
		return
	end
	local snapshot = Menu:GetInputs()
	if snapshot.A and not lastA then
		print("[Questie demo] A button pressed. Toggle is " .. tostring(demoToggle:Get()))
	end
	lastA = snapshot.A
end)

-- Optional cleanup helper for testing in the command bar:
--   _G.QuestieDemoMenu:Destroy()
--   _G.QuestieDemoMovement:Destroy()
_G.QuestieDemoMenu = Menu
_G.QuestieDemoMovement = gorillaMovement
