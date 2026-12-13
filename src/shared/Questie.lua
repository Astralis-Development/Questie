--[[
	Questie
	A strictly VR, hand-held Roblox UI library.

	Usage:
		local Lib = loadstring(game:HttpGet("URL"))()
		local Menu = Lib.new({
			Title = "Questie",
			AccentColor = Color3.fromRGB(0, 230, 150),
			Scale = 0.5,
			Hand = "Left",
		})

	The menu is a world-space SurfaceGui mounted above one VR controller. Its
	screen faces the direction to the right of that controller's look vector and
	rolls with the controller instead of turning to face the headset.
	The other controller is the pointer; its trigger presses UI elements.
	Nothing is shown unless VR is active and the holding hand is tracked.
]]

if not game:GetService("RunService"):IsClient() then
	error("[Questie] This library is client-side only.")
end

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local VRService = game:GetService("VRService")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")

local LIB_VERSION = "1.0.0"

local CANVAS = Vector2.new(1000, 1400)
local STUD_PER_PIXEL = 0.0015
local WORLD_TEXT_STUD_PER_PIXEL = 0.004
local DEFAULT_ACCENT = Color3.fromRGB(0, 230, 150)
local MAX_INPUT_LENGTH = 48

local LAYOUT = {
	Margin = 28,
	HeaderHeight = 140,
	SidebarX = 28,
	SidebarY = 168,
	SidebarWidth = 248,
	TabsY = 200,
	TabHeight = 64,
	TabGap = 10,
	ContentX = 300,
	ContentY = 168,
	ContentWidth = 672,
	ScrollY = 228,
	ScrollHeight = 1120,
	CardGap = 12,
	CardRadius = 14,
	CardPadding = 18,
}

local Theme = {
	Panel = Color3.fromRGB(15, 16, 20),
	Header = Color3.fromRGB(21, 23, 29),
	Surface = Color3.fromRGB(31, 34, 42),
	SurfaceHover = Color3.fromRGB(41, 45, 55),
	SurfacePress = Color3.fromRGB(49, 54, 66),
	Inset = Color3.fromRGB(21, 23, 29),
	Track = Color3.fromRGB(56, 61, 73),
	Outline = Color3.fromRGB(60, 65, 78),
	Text = Color3.fromRGB(241, 244, 249),
	TextDim = Color3.fromRGB(154, 162, 177),
	TextFaint = Color3.fromRGB(102, 110, 126),
	White = Color3.fromRGB(255, 255, 255),
	Black = Color3.fromRGB(0, 0, 0),
	Font = Enum.Font.GothamMedium,
	FontBold = Enum.Font.GothamBold,
	FontMono = Enum.Font.Code,
}

local function create(className, props)
	local instance = Instance.new(className)
	if props then
		for key, value in pairs(props) do
			if key ~= "Parent" then
				instance[key] = value
			end
		end
		if props.Parent ~= nil then
			instance.Parent = props.Parent
		end
	end
	return instance
end

local function makeFrame(props)
	if props.BorderSizePixel == nil then
		props.BorderSizePixel = 0
	end
	if props.BackgroundColor3 == nil then
		props.BackgroundColor3 = Theme.Surface
	end
	return create("Frame", props)
end

local function makeLabel(props)
	if props.BackgroundTransparency == nil then
		props.BackgroundTransparency = 1
	end
	if props.BorderSizePixel == nil then
		props.BorderSizePixel = 0
	end
	if props.Text == nil then
		props.Text = ""
	end
	if props.Font == nil then
		props.Font = Theme.Font
	end
	if props.TextColor3 == nil then
		props.TextColor3 = Theme.Text
	end
	if props.TextSize == nil then
		props.TextSize = 20
	end
	if props.TextXAlignment == nil then
		props.TextXAlignment = Enum.TextXAlignment.Left
	end
	if props.TextYAlignment == nil then
		props.TextYAlignment = Enum.TextYAlignment.Center
	end
	return create("TextLabel", props)
end

local function addCorner(instance, radius)
	return create("UICorner", {
		CornerRadius = UDim.new(0, radius),
		Parent = instance,
	})
end

local function addStroke(instance, color, thickness, transparency)
	return create("UIStroke", {
		Color = color or Theme.Outline,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = instance,
	})
end

local function safeCall(callback, ...)
	if type(callback) ~= "function" then
		return
	end
	local ok, err = pcall(callback, ...)
	if not ok then
		warn("[Questie] Callback error: " .. tostring(err))
	end
end

local function resolveAccent(source)
	local ok, result
	if type(source) == "function" then
		ok, result = pcall(source)
	else
		ok, result = true, source
	end
	if ok and typeof(result) == "Color3" then
		return result
	end
	return DEFAULT_ACCENT
end

local function lighten(color, amount)
	return color:Lerp(Theme.White, math.clamp(amount, 0, 1))
end

local function formatNumber(value)
	if math.abs(value - math.round(value)) < 1e-6 then
		return tostring(math.round(value))
	end
	local text = string.format("%.2f", value)
	text = text:gsub("0+$", ""):gsub("%.$", "")
	return text
end

local function formatHex(color)
	local r = math.clamp(math.round(color.R * 255), 0, 255)
	local g = math.clamp(math.round(color.G * 255), 0, 255)
	local b = math.clamp(math.round(color.B * 255), 0, 255)
	return string.format("#%02X%02X%02X", r, g, b)
end

local function clampVector3(value, fallback)
	if typeof(value) == "Vector3" then
		return value
	end
	return fallback or Vector3.zero
end

local function clampSize(value)
	if typeof(value) ~= "Vector3" then
		return Vector3.new(1, 1, 1)
	end
	return Vector3.new(
		math.max(0.01, math.abs(value.X)),
		math.max(0.01, math.abs(value.Y)),
		math.max(0.01, math.abs(value.Z))
	)
end

local function isFiniteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Shared controller state -------------------------------------------------

local VR_INPUT = {
	Left = {
		Trigger = 0,
		TriggerPressed = false,
		Grip = 0,
		GripPressed = false,
		A = false,
		B = false,
		X = false,
		Y = false,
		ThumbstickClick = false,
	},
	Right = {
		Trigger = 0,
		TriggerPressed = false,
		Grip = 0,
		GripPressed = false,
		A = false,
		B = false,
		X = false,
		Y = false,
		ThumbstickClick = false,
	},
	Sticks = {
		Left = Vector2.zero,
		Right = Vector2.zero,
	},
}

local KEY_MAP = {
	[Enum.KeyCode.ButtonL2] = { "Left", "Trigger", "analog" },
	[Enum.KeyCode.ButtonR2] = { "Right", "Trigger", "analog" },
	[Enum.KeyCode.ButtonL1] = { "Left", "Grip", "analog" },
	[Enum.KeyCode.ButtonR1] = { "Right", "Grip", "analog" },
	[Enum.KeyCode.ButtonX] = { "Left", "X", "button" },
	[Enum.KeyCode.ButtonY] = { "Left", "Y", "button" },
	[Enum.KeyCode.ButtonA] = { "Right", "A", "button" },
	[Enum.KeyCode.ButtonB] = { "Right", "B", "button" },
	[Enum.KeyCode.ButtonL3] = { "Left", "ThumbstickClick", "button" },
	[Enum.KeyCode.ButtonR3] = { "Right", "ThumbstickClick", "button" },
}

local function onInputBegan(input)
	local mapping = KEY_MAP[input.KeyCode]
	if not mapping then
		return
	end
	local state = VR_INPUT[mapping[1]]
	local property = mapping[2]
	if mapping[3] == "analog" then
		state[property .. "Pressed"] = true
		local value = input.Position.Z
		if value > 0 and value <= 1 then
			state[property] = value
		else
			state[property] = 1
		end
	else
		state[property] = true
	end
end

local function onInputEnded(input)
	local mapping = KEY_MAP[input.KeyCode]
	if not mapping then
		return
	end
	local state = VR_INPUT[mapping[1]]
	local property = mapping[2]
	if mapping[3] == "analog" then
		state[property] = 0
		state[property .. "Pressed"] = false
	else
		state[property] = false
	end
end

local function onInputChanged(input)
	local mapping = KEY_MAP[input.KeyCode]
	if mapping then
		if mapping[3] == "analog" then
			local value = input.Position.Z
			if value >= 0 and value <= 1 then
				local state = VR_INPUT[mapping[1]]
				local property = mapping[2]
				state[property] = value
			end
		end
		return
	end
	if input.KeyCode == Enum.KeyCode.Thumbstick1 then
		VR_INPUT.Sticks.Left = Vector2.new(input.Position.X, input.Position.Y)
	elseif input.KeyCode == Enum.KeyCode.Thumbstick2 then
		VR_INPUT.Sticks.Right = Vector2.new(input.Position.X, input.Position.Y)
	end
end

UserInputService.InputBegan:Connect(onInputBegan)
UserInputService.InputEnded:Connect(onInputEnded)
UserInputService.InputChanged:Connect(onInputChanged)

local function triggerDown(hand)
	local state = VR_INPUT[hand]
	return state.TriggerPressed or state.Trigger > 0.5
end

local function gripDown(hand)
	local state = VR_INPUT[hand]
	return state.GripPressed or state.Grip > 0.5
end

-- VR snapshot -------------------------------------------------------------

local function isUserCFrameEnabled(userCFrame)
	local ok, enabled = pcall(function()
		return VRService:GetUserCFrameEnabled(userCFrame)
	end)
	return ok and enabled == true
end

local function trackedCFrame(userCFrame)
	local camera = Workspace.CurrentCamera
	if not camera then
		return CFrame.identity, CFrame.identity
	end
	local raw = VRService:GetUserCFrame(userCFrame)
	local scale = camera.HeadScale or 1
	return camera.CFrame * (raw.Rotation + raw.Position * scale), raw
end

local function handSnapshot(hand, userCFrameEnum)
	local source = VR_INPUT[hand]
	local worldCFrame, raw = trackedCFrame(userCFrameEnum)
	local isRight = hand == "Right"
	return {
		Hand = hand,
		Enabled = isUserCFrameEnabled(userCFrameEnum),
		Trigger = source.Trigger,
		TriggerPressed = source.TriggerPressed or source.Trigger > 0.5,
		Grip = source.Grip,
		GripPressed = source.GripPressed or source.Grip > 0.5,
		A = isRight and source.A or false,
		B = isRight and source.B or false,
		X = (not isRight) and source.X or false,
		Y = (not isRight) and source.Y or false,
		AButton = isRight and source.A or false,
		BButton = isRight and source.B or false,
		XButton = (not isRight) and source.X or false,
		YButton = (not isRight) and source.Y or false,
		Thumbstick = VR_INPUT.Sticks[hand],
		ThumbstickClick = source.ThumbstickClick,
		Position = worldCFrame.Position,
		Rotation = worldCFrame.Rotation,
		CFrame = worldCFrame,
		RawPosition = raw.Position,
		RawRotation = raw.Rotation,
	}
end

local function makeInputSnapshot(menu)
	local camera = Workspace.CurrentCamera
	local headWorld, headRaw
	if camera then
		headWorld, headRaw = trackedCFrame(Enum.UserCFrame.Head)
	else
		headWorld, headRaw = CFrame.identity, CFrame.identity
	end

	local left = handSnapshot("Left", Enum.UserCFrame.LeftHand)
	local right = handSnapshot("Right", Enum.UserCFrame.RightHand)
	local pointerRay = menu and menu._pointerRay
	local head = {
		Enabled = isUserCFrameEnabled(Enum.UserCFrame.Head),
		Position = headWorld.Position,
		Rotation = headWorld.Rotation,
		CFrame = headWorld,
		RawPosition = headRaw.Position,
		RawRotation = headRaw.Rotation,
	}
	local snapshot = {
		VREnabled = VRService.VREnabled == true,
		Left = left,
		Right = right,
		LeftHand = left,
		RightHand = right,
		Head = head,
		A = right.A,
		B = right.B,
		X = left.X,
		Y = left.Y,
		AButton = right.A,
		BButton = right.B,
		XButton = left.X,
		YButton = left.Y,
		LeftTrigger = left.Trigger,
		RightTrigger = right.Trigger,
		LeftGrip = left.Grip,
		RightGrip = right.Grip,
		LeftTriggerPressed = left.TriggerPressed,
		RightTriggerPressed = right.TriggerPressed,
		LeftGripPressed = left.GripPressed,
		RightGripPressed = right.GripPressed,
		Triggers = {
			Left = left.Trigger,
			Right = right.Trigger,
		},
		Grips = {
			Left = left.Grip,
			Right = right.Grip,
		},
		Thumbsticks = {
			Left = left.Thumbstick,
			Right = right.Thumbstick,
		},
		HeadPosition = head.Position,
		HeadRotation = head.Rotation,
		Pointer = pointerRay and {
			Origin = pointerRay.Origin,
			Direction = pointerRay.Direction,
		} or nil,
	}
	if menu then
		snapshot.Hand = menu._hand
		snapshot.PointerHand = menu._pointerHand
		snapshot.MenuVisible = menu:_computeVisible()
	end
	return snapshot
end

-- World drawing helpers ---------------------------------------------------

local function setLinePoints(adornment, origin, target)
	local delta = target - origin
	local length = delta.Magnitude
	if length > 1e-4 then
		adornment.CFrame = CFrame.lookAt(origin, target)
	else
		adornment.CFrame = CFrame.new(origin)
	end
	adornment.Length = length
end

local function createWorld(anchor, folder)
	local World = {}

	local function newLine(origin, target, color, alwaysOnTop, thickness)
		local adornment = create("LineHandleAdornment", {
			Name = "QuestieLine",
			Adornee = anchor,
			Color3 = color or Theme.White,
			Thickness = thickness or 2,
			Transparency = 0,
			AlwaysOnTop = alwaysOnTop ~= false,
			ZIndex = 3,
			AdornCullingMode = Enum.AdornCullingMode.Never,
			Parent = anchor,
		})
		setLinePoints(adornment, origin, target)
		return adornment
	end

	function World.Line(origin, target, color, alwaysOnTop)
		origin = clampVector3(origin)
		target = clampVector3(target)
		if typeof(color) ~= "Color3" then
			color = Theme.White
		end
		local adornment = newLine(origin, target, color, alwaysOnTop, 2)
		local handle = { Adornment = adornment }

		function handle:SetColor(value)
			if typeof(value) == "Color3" then
				adornment.Color3 = value
			end
		end

		function handle:SetOriginTarget(newOrigin, newTarget)
			setLinePoints(adornment, clampVector3(newOrigin, origin), clampVector3(newTarget, target))
		end

		function handle:SetAlwaysOnTop(value)
			adornment.AlwaysOnTop = value == true
		end

		function handle:SetVisible(value)
			adornment.Visible = value ~= false
		end

		function handle:Destroy()
			adornment:Destroy()
		end

		return handle
	end

	function World.Box(position, size, color, alwaysOnTop)
		position = clampVector3(position)
		size = clampSize(size)
		if typeof(color) ~= "Color3" then
			color = Theme.White
		end
		local adornment = create("BoxHandleAdornment", {
			Name = "QuestieBox",
			Adornee = anchor,
			CFrame = CFrame.new(position),
			Size = size,
			Color3 = color,
			Transparency = 0,
			AlwaysOnTop = alwaysOnTop == true,
			Shading = alwaysOnTop == true and Enum.AdornShading.AlwaysOnTop or Enum.AdornShading.Default,
			ZIndex = 2,
			AdornCullingMode = Enum.AdornCullingMode.Never,
			Parent = anchor,
		})
		local handle = { Adornment = adornment }

		function handle:SetPosition(value)
			adornment.CFrame = CFrame.new(clampVector3(value, adornment.CFrame.Position))
		end

		function handle:SetSize(value)
			adornment.Size = clampSize(value)
		end

		function handle:SetColor(value)
			if typeof(value) == "Color3" then
				adornment.Color3 = value
			end
		end

		function handle:SetTransparency(value)
			adornment.Transparency = math.clamp(value or 0, 0, 1)
		end

		function handle:SetAlwaysOnTop(value)
			adornment.AlwaysOnTop = value == true
			adornment.Shading = value == true and Enum.AdornShading.AlwaysOnTop or Enum.AdornShading.Default
		end

		function handle:SetVisible(value)
			adornment.Visible = value ~= false
		end

		function handle:Destroy()
			adornment:Destroy()
		end

		return handle
	end

	local BOX_EDGES = {
		{ 1, 2 }, { 3, 4 }, { 5, 6 }, { 7, 8 },
		{ 1, 3 }, { 2, 4 }, { 5, 7 }, { 6, 8 },
		{ 1, 5 }, { 2, 6 }, { 3, 7 }, { 4, 8 },
	}

	local function boxCorners(position, size)
		local half = size * 0.5
		local corners = table.create(8)
		for index = 0, 7 do
			local signX = (index % 2 == 0) and -1 or 1
			local signY = (math.floor(index / 2) % 2 == 0) and -1 or 1
			local signZ = (math.floor(index / 4) % 2 == 0) and -1 or 1
			corners[index + 1] = position + Vector3.new(signX * half.X, signY * half.Y, signZ * half.Z)
		end
		return corners
	end

	function World.Boxhandle(position, size, color, alwaysOnTop)
		position = clampVector3(position)
		size = clampSize(size)
		if typeof(color) ~= "Color3" then
			color = Theme.White
		end
		local onTop = alwaysOnTop == true
		local lines = table.create(#BOX_EDGES)
		local corners = boxCorners(position, size)
		for index, edge in ipairs(BOX_EDGES) do
			lines[index] = World.Line(corners[edge[1]], corners[edge[2]], color, onTop)
		end

		local handle = {}
		local currentPosition = position
		local currentSize = size

		local function redraw()
			local newCorners = boxCorners(currentPosition, currentSize)
			for index, edge in ipairs(BOX_EDGES) do
				lines[index]:SetOriginTarget(newCorners[edge[1]], newCorners[edge[2]])
			end
		end

		function handle:SetPosition(value)
			currentPosition = clampVector3(value, currentPosition)
			redraw()
		end

		function handle:SetSize(value)
			currentSize = clampSize(value)
			redraw()
		end

		function handle:SetColor(value)
			if typeof(value) == "Color3" then
				for _, line in ipairs(lines) do
					line:SetColor(value)
				end
			end
		end

		function handle:SetAlwaysOnTop(value)
			for _, line in ipairs(lines) do
				line:SetAlwaysOnTop(value)
			end
		end

		function handle:SetVisible(value)
			for _, line in ipairs(lines) do
				line:SetVisible(value)
			end
		end

		function handle:Destroy()
			for _, line in ipairs(lines) do
				line:Destroy()
			end
		end

		return handle
	end

	function World.Text(position, text, textSize, color, font, alwaysOnTop)
		position = clampVector3(position)
		text = tostring(text or "")
		textSize = math.clamp(isFiniteNumber(textSize) and textSize or 24, 6, 300)
		if typeof(color) ~= "Color3" then
			color = Theme.White
		end
		if typeof(font) ~= "EnumItem" or font.EnumType ~= Enum.Font then
			font = Theme.FontBold
		end

		local part = create("Part", {
			Name = "QuestieTextAnchor",
			Anchored = true,
			CanCollide = false,
			CanTouch = false,
			CanQuery = false,
			CastShadow = false,
			Transparency = 1,
			Size = Vector3.new(0.01, 0.01, 0.01),
			CFrame = CFrame.new(position),
			Parent = folder,
		})

		local billboard = create("BillboardGui", {
			Name = "QuestieText",
			Adornee = part,
			AlwaysOnTop = alwaysOnTop == true,
			LightInfluence = 0,
			MaxDistance = 0,
			ResetOnSpawn = false,
			ClipsDescendants = false,
			Size = UDim2.fromScale(0.1, 0.1),
			Parent = part,
		})

		local label = makeLabel({
			Name = "Label",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = text,
			TextScaled = true,
			TextWrapped = false,
			TextColor3 = color,
			Font = font,
			Parent = billboard,
		})

		local function measure()
			local width = math.max(1, #text) * textSize * 0.55
			local height = textSize
			local ok, result = pcall(function()
				return TextService:GetTextSize(text ~= "" and text or " ", 50, font, Vector2.new(100000, 100000))
			end)
			if ok and result then
				width = result.X * (textSize / 50)
				height = result.Y * (textSize / 50)
			end
			local worldWidth = math.max(0.03, (width + 14) * WORLD_TEXT_STUD_PER_PIXEL)
			local worldHeight = math.max(0.03, (height + 10) * WORLD_TEXT_STUD_PER_PIXEL)
			billboard.Size = UDim2.fromScale(worldWidth, worldHeight)
		end
		measure()

		local handle = {
			BillboardGui = billboard,
			TextLabel = label,
			Part = part,
		}

		function handle:SetText(value)
			text = tostring(value or "")
			label.Text = text
			measure()
		end

		function handle:SetColor(value)
			if typeof(value) == "Color3" then
				label.TextColor3 = value
			end
		end

		function handle:SetPosition(value)
			part.CFrame = CFrame.new(clampVector3(value, part.Position))
		end

		function handle:SetFont(value)
			if typeof(value) == "EnumItem" then
				font = value
				label.Font = value
				measure()
			end
		end

		function handle:SetAlwaysOnTop(value)
			billboard.AlwaysOnTop = value == true
		end

		function handle:SetVisible(value)
			billboard.Enabled = value ~= false
		end

		function handle:Destroy()
			part:Destroy()
		end

		return handle
	end

	return World
end

-- Element construction ----------------------------------------------------

local CARD_WIDTH = LAYOUT.ContentWidth

local function baseElement(category, height)
	local frame = makeFrame({
		Name = "Card",
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = Theme.Surface,
		Parent = category._page,
	})
	addCorner(frame, LAYOUT.CardRadius)
	local stroke = addStroke(frame, Theme.Outline, 1, 0.55)

	local element = {
		_category = category,
		_menu = category._menu,
		_frame = frame,
		_stroke = stroke,
		_height = height,
		_rect = { x = 0, y = 0, w = CARD_WIDTH, h = height },
		_hovered = false,
		_pressed = false,
		_destroyed = false,
	}

	function element:_hitTest(_localX, _localY)
		return "body"
	end

	function element:_setHover(region)
		local hovered = region ~= nil
		if self._hovered == hovered then
			return
		end
		self._hovered = hovered
		if not self._pressed then
			self._frame.BackgroundColor3 = hovered and Theme.SurfaceHover or Theme.Surface
			self._stroke.Transparency = hovered and 0.25 or 0.55
		end
	end

	function element:_press(region, localX, localY)
		self._pressed = true
		self._frame.BackgroundColor3 = Theme.SurfacePress
		self._stroke.Transparency = 0.2
		if self._onPress then
			self._onPress(self, region, localX, localY)
		end
	end

	function element:_drag(region, localX, localY)
		if self._onDrag then
			self._onDrag(self, region, localX, localY)
		end
	end

	function element:_release(region, localX, localY)
		self._pressed = false
		self._frame.BackgroundColor3 = self._hovered and Theme.SurfaceHover or Theme.Surface
		self._stroke.Transparency = self._hovered and 0.25 or 0.55
		if self._onRelease then
			self._onRelease(self, region, localX, localY)
		end
	end

	function element:Destroy()
		if self._destroyed then
			return
		end
		self._destroyed = true
		if self._onDestroy then
			self._onDestroy(self)
		end
		local list = self._category._elements
		for index = #list, 1, -1 do
			if list[index] == self then
				table.remove(list, index)
			end
		end
		self._frame:Destroy()
		self._category:_layout()
		self._category:_refreshEmpty()
		self._menu:_refreshCategoryCount(self._category)
	end

	return element, frame
end

local function addElement(category, element)
	category._elements[#category._elements + 1] = element
	category:_layout()
	category:_refreshEmpty()
	category._menu:_refreshCategoryCount(category)
	return element
end

-- Button ------------------------------------------------------------------

local function addButton(category, options)
	options = type(options) == "table" and options or {}
	local callback = options.Callback
	local element = baseElement(category, 64)

	local accentBar = makeFrame({
		Name = "AccentBar",
		Position = UDim2.fromOffset(18, 21),
		Size = UDim2.fromOffset(4, 22),
		BackgroundColor3 = category._menu:_accent(),
		Parent = element._frame,
	})
	addCorner(accentBar, 2)

	local label = makeLabel({
		Name = "Label",
		Text = tostring(options.Label or "Button"),
		Position = UDim2.fromOffset(36, 0),
		Size = UDim2.new(1, -84, 1, 0),
		TextSize = 21,
		Font = Theme.FontBold,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = element._frame,
	})

	local chevron = makeLabel({
		Name = "Chevron",
		Text = ">",
		Position = UDim2.new(1, -46, 0, 0),
		Size = UDim2.fromOffset(28, 64),
		TextSize = 24,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Theme.TextFaint,
		Parent = element._frame,
	})

	category._menu:_bindAccent(function(accent)
		if not element._destroyed then
			accentBar.BackgroundColor3 = accent
			chevron.TextColor3 = element._hovered and lighten(accent, 0.25) or Theme.TextFaint
		end
	end)

	element._onPress = function(self)
		safeCall(callback)
	end
	element._label = label
	element._chevron = chevron

	function element:SetLabel(value)
		label.Text = tostring(value or "")
	end

	function element:GetLabel()
		return label.Text
	end

	return addElement(category, element)
end

-- Toggle ------------------------------------------------------------------

local function addToggle(category, options)
	options = type(options) == "table" and options or {}
	local callback = options.Callback
	local element = baseElement(category, 64)
	local value = options.Value == true

	local label = makeLabel({
		Name = "Label",
		Text = tostring(options.Label or "Toggle"),
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.new(1, -230, 1, 0),
		TextSize = 21,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = element._frame,
	})

	local status = makeLabel({
		Name = "Status",
		Text = "OFF",
		Position = UDim2.new(1, -206, 0, 0),
		Size = UDim2.fromOffset(110, 64),
		TextSize = 14,
		Font = Theme.FontBold,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = Theme.TextFaint,
		Parent = element._frame,
	})

	local track = makeFrame({
		Name = "Track",
		Position = UDim2.new(1, -82, 0, 16),
		Size = UDim2.fromOffset(62, 32),
		BackgroundColor3 = Theme.Track,
		Parent = element._frame,
	})
	addCorner(track, 16)

	local knob = makeFrame({
		Name = "Knob",
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(24, 24),
		BackgroundColor3 = Theme.White,
		Parent = track,
	})
	addCorner(knob, 12)

	local function animateKnob(animate)
		local goal = UDim2.fromOffset(value and 34 or 4, 4)
		if animate then
			TweenService:Create(
				knob,
				TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Position = goal }
			):Play()
		else
			knob.Position = goal
		end
	end

	local function paint(animate)
		local accent = element._menu:_accent()
		track.BackgroundColor3 = value and accent or Theme.Track
		status.Text = value and "ON" or "OFF"
		status.TextColor3 = value and accent or Theme.TextFaint
		animateKnob(animate)
	end

	category._menu:_bindAccent(function(accent)
		if element._destroyed then
			return
		end
		if value then
			track.BackgroundColor3 = accent
			status.TextColor3 = accent
		else
			track.BackgroundColor3 = Theme.Track
			status.TextColor3 = Theme.TextFaint
		end
	end)

	local function setValue(newValue, fireCallback, animate)
		newValue = newValue == true
		if newValue == value then
			paint(animate)
			return
		end
		value = newValue
		element._value = value
		paint(animate)
		if fireCallback then
			safeCall(callback, value)
		end
	end

	element._value = value
	element._onPress = function()
		setValue(not value, true, true)
	end

	function element:Set(newValue, fireCallback)
		setValue(newValue, fireCallback == true, true)
	end

	function element:Get()
		return value
	end

	function element:Toggle()
		setValue(not value, true, true)
	end

	paint(false)
	return addElement(category, element)
end

-- Slider ------------------------------------------------------------------

local function addSlider(category, options)
	options = type(options) == "table" and options or {}
	local callback = options.Callback
	local element = baseElement(category, 86)

	local minValue = isFiniteNumber(options.Min) and options.Min or 0
	local maxValue = isFiniteNumber(options.Max) and options.Max or 100
	if maxValue <= minValue then
		maxValue = minValue + 1
	end
	local step = isFiniteNumber(options.Step) and options.Step > 0 and options.Step or 0.01
	local value = isFiniteNumber(options.Value) and options.Value or minValue
	value = math.clamp(value, minValue, maxValue)

	local label = makeLabel({
		Name = "Label",
		Text = tostring(options.Label or "Slider"),
		Position = UDim2.fromOffset(20, 10),
		Size = UDim2.new(1, -220, 0, 26),
		TextSize = 21,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = element._frame,
	})

	local valueLabel = makeLabel({
		Name = "Value",
		Text = formatNumber(value),
		Position = UDim2.new(1, -190, 0, 10),
		Size = UDim2.fromOffset(170, 26),
		TextSize = 17,
		Font = Theme.FontMono,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = category._menu:_accent(),
		Parent = element._frame,
	})

	local trackX = 20
	local trackWidth = CARD_WIDTH - 40
	local track = makeFrame({
		Name = "Track",
		Position = UDim2.fromOffset(trackX, 52),
		Size = UDim2.fromOffset(trackWidth, 8),
		BackgroundColor3 = Theme.Track,
		Parent = element._frame,
	})
	addCorner(track, 4)

	local fill = makeFrame({
		Name = "Fill",
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(0, 8),
		BackgroundColor3 = category._menu:_accent(),
		Parent = track,
	})
	addCorner(fill, 4)

	local knob = makeFrame({
		Name = "Knob",
		Position = UDim2.fromOffset(trackX - 8, 48),
		Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = Theme.White,
		Parent = element._frame,
	})
	addCorner(knob, 8)
	local knobStroke = addStroke(knob, category._menu:_accent(), 3, 0)

	local function fraction()
		return (value - minValue) / (maxValue - minValue)
	end

	local function paint()
		local alpha = math.clamp(fraction(), 0, 1)
		fill.Size = UDim2.fromOffset(math.max(0, trackWidth * alpha), 8)
		knob.Position = UDim2.fromOffset(trackX + trackWidth * alpha - 8, 48)
		valueLabel.Text = formatNumber(value)
	end

	category._menu:_bindAccent(function(accent)
		if not element._destroyed then
			fill.BackgroundColor3 = accent
			valueLabel.TextColor3 = accent
			knobStroke.Color = accent
		end
	end)

	local function setValue(newValue, fireCallback)
		if not isFiniteNumber(newValue) then
			return
		end
		newValue = math.clamp(newValue, minValue, maxValue)
		local snapped = math.floor((newValue - minValue) / step + 0.5) * step + minValue
		snapped = math.clamp(snapped, minValue, maxValue)
		if math.abs(snapped - value) < 1e-6 then
			paint()
			return
		end
		value = snapped
		element._value = value
		paint()
		if fireCallback then
			safeCall(callback, value)
		end
	end

	local function updateFromPointer(localX)
		local alpha = math.clamp((localX - trackX) / trackWidth, 0, 1)
		setValue(minValue + (maxValue - minValue) * alpha, true)
	end

	element._value = value
	element._hitTest = function(_self, _localX, localY)
		if localY >= 26 then
			return "slider"
		end
		return nil
	end
	element._onPress = function(_, _region, localX)
		updateFromPointer(localX)
	end
	element._onDrag = function(_, _region, localX)
		updateFromPointer(localX)
	end

	function element:Set(newValue, fireCallback)
		setValue(newValue, fireCallback == true)
	end

	function element:Get()
		return value
	end

	function element:SetRange(newMin, newMax, newStep)
		if isFiniteNumber(newMin) then
			minValue = newMin
		end
		if isFiniteNumber(newMax) then
			maxValue = newMax
		end
		if maxValue <= minValue then
			maxValue = minValue + 1
		end
		if isFiniteNumber(newStep) and newStep > 0 then
			step = newStep
		end
		value = math.clamp(value, minValue, maxValue)
		paint()
	end

	paint()
	return addElement(category, element)
end

-- Input -------------------------------------------------------------------

local function addInput(category, options)
	options = type(options) == "table" and options or {}
	local callback = options.Callback
	local element = baseElement(category, 68)
	local value = options.Value ~= nil and tostring(options.Value) or ""
	local editing = false

	local label = makeLabel({
		Name = "Label",
		Text = tostring(options.Label or "Input"),
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.new(1, -360, 1, 0),
		TextSize = 21,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = element._frame,
	})

	local field = makeFrame({
		Name = "Field",
		Position = UDim2.new(1, -332, 0, 12),
		Size = UDim2.fromOffset(312, 44),
		BackgroundColor3 = Theme.Inset,
		Parent = element._frame,
	})
	addCorner(field, 10)
	local fieldStroke = addStroke(field, Theme.Outline, 1, 0.4)

	local valueLabel = makeLabel({
		Name = "Value",
		Position = UDim2.fromOffset(14, 0),
		Size = UDim2.new(1, -28, 1, 0),
		TextSize = 18,
		TextColor3 = Theme.Text,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = field,
	})

	local function paintText()
		if value == "" then
			valueLabel.Text = "Tap to type..."
			valueLabel.TextColor3 = Theme.TextFaint
		else
			valueLabel.Text = value
			valueLabel.TextColor3 = Theme.Text
		end
	end

	local function setValue(newValue, fireCallback)
		newValue = tostring(newValue or "")
		if #newValue > MAX_INPUT_LENGTH then
			newValue = string.sub(newValue, 1, MAX_INPUT_LENGTH)
		end
		if newValue == value then
			paintText()
			return
		end
		value = newValue
		element._value = value
		paintText()
		if fireCallback then
			safeCall(callback, value)
		end
	end

	local function setEditing(newEditing)
		editing = newEditing
		element._editing = editing
		local accent = element._menu:_accent()
		field.BackgroundColor3 = editing and lighten(Theme.Inset, 0.04) or Theme.Inset
		fieldStroke.Color = editing and accent or Theme.Outline
		fieldStroke.Transparency = editing and 0 or 0.4
	end

	category._menu:_bindAccent(function(accent)
		if not element._destroyed and editing then
			fieldStroke.Color = accent
		end
	end)

	element._value = value
	element._onPress = function()
		category._menu:_openInput(element)
	end
	element._onDestroy = function()
		if category._menu._activeInput == element then
			category._menu:_closeInput(false)
		end
	end

	function element:Set(newValue, fireCallback)
		setValue(newValue, fireCallback == true)
	end

	function element:Get()
		return value
	end

	function element:_setEditing(newEditing)
		setEditing(newEditing)
	end

	function element:_setTextFromKeyboard(newValue)
		setValue(newValue, true)
	end

	paintText()
	return addElement(category, element)
end

-- Color picker ------------------------------------------------------------

local RAINBOW = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 0, 0)),
	ColorSequenceKeypoint.new(0.167, Color3.fromRGB(255, 255, 0)),
	ColorSequenceKeypoint.new(0.333, Color3.fromRGB(0, 255, 0)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(0, 255, 255)),
	ColorSequenceKeypoint.new(0.667, Color3.fromRGB(0, 0, 255)),
	ColorSequenceKeypoint.new(0.833, Color3.fromRGB(255, 0, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 0, 0)),
})

local function addColorpicker(category, options)
	options = type(options) == "table" and options or {}
	local callback = options.Callback
	local element = baseElement(category, 224)
	local initial = options.Value
	if typeof(initial) ~= "Color3" then
		initial = Color3.new(1, 1, 1)
	end

	local hue, saturation, brightness = Color3.toHSV(initial)
	local color = initial

	local label = makeLabel({
		Name = "Label",
		Text = tostring(options.Label or "Color Picker"),
		Position = UDim2.fromOffset(20, 10),
		Size = UDim2.new(1, -330, 0, 28),
		TextSize = 21,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = element._frame,
	})

	local hexLabel = makeLabel({
		Name = "Hex",
		Text = formatHex(color),
		Position = UDim2.new(1, -282, 0, 10),
		Size = UDim2.fromOffset(214, 28),
		TextSize = 16,
		Font = Theme.FontMono,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = Theme.TextDim,
		Parent = element._frame,
	})

	local preview = makeFrame({
		Name = "Preview",
		Position = UDim2.new(1, -52, 0, 10),
		Size = UDim2.fromOffset(32, 28),
		BackgroundColor3 = color,
		Parent = element._frame,
	})
	addCorner(preview, 6)
	addStroke(preview, Theme.Outline, 1, 0.25)

	local svPad = makeFrame({
		Name = "SaturationValue",
		Position = UDim2.fromOffset(18, 48),
		Size = UDim2.fromOffset(636, 124),
		BackgroundColor3 = Theme.White,
		ClipsDescendants = true,
		Parent = element._frame,
	})
	addCorner(svPad, 10)
	addStroke(svPad, Theme.Outline, 1, 0.55)
	local svGradient = create("UIGradient", {
		Color = ColorSequence.new(Theme.White, Color3.fromHSV(hue, 1, 1)),
		Parent = svPad,
	})

	local shade = makeFrame({
		Name = "ValueShade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Black,
		Parent = svPad,
	})
	create("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Parent = shade,
	})

	local cursor = makeFrame({
		Name = "Cursor",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(saturation, 1 - brightness),
		Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = Theme.Black,
		BackgroundTransparency = 0.45,
		ZIndex = 4,
		Parent = svPad,
	})
	addCorner(cursor, 8)
	addStroke(cursor, Theme.White, 2, 0)

	local hueBar = makeFrame({
		Name = "Hue",
		Position = UDim2.fromOffset(18, 188),
		Size = UDim2.fromOffset(636, 14),
		BackgroundColor3 = Theme.White,
		Parent = element._frame,
	})
	addCorner(hueBar, 7)
	create("UIGradient", {
		Color = RAINBOW,
		Parent = hueBar,
	})

	local hueMarker = makeFrame({
		Name = "HueMarker",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(hue, 0.5),
		Size = UDim2.fromOffset(8, 24),
		BackgroundColor3 = Theme.White,
		Parent = hueBar,
	})
	addCorner(hueMarker, 4)
	addStroke(hueMarker, Theme.Black, 1, 0.35)

	local function paint()
		color = Color3.fromHSV(hue, saturation, brightness)
		element._value = color
		svGradient.Color = ColorSequence.new(Theme.White, Color3.fromHSV(hue, 1, 1))
		cursor.Position = UDim2.fromScale(saturation, 1 - brightness)
		hueMarker.Position = UDim2.fromScale(hue, 0.5)
		preview.BackgroundColor3 = color
		hexLabel.Text = formatHex(color)
	end

	local function sameColor(a, b)
		return math.abs(a.R - b.R) < 1e-5
			and math.abs(a.G - b.G) < 1e-5
			and math.abs(a.B - b.B) < 1e-5
	end

	local function commit(fireCallback)
		local previous = color
		paint()
		if fireCallback and not sameColor(previous, color) then
			safeCall(callback, color)
		end
	end

	local function updateSV(localX, localY)
		saturation = math.clamp((localX - 18) / 636, 0, 1)
		brightness = 1 - math.clamp((localY - 48) / 124, 0, 1)
		commit(true)
	end

	local function updateHue(localX)
		hue = math.clamp((localX - 18) / 636, 0, 1)
		commit(true)
	end

	element._value = color
	element._hitTest = function(_self, localX, localY)
		if localX >= 18 and localX <= 654 and localY >= 48 and localY <= 172 then
			return "sv"
		end
		if localX >= 18 and localX <= 654 and localY >= 182 and localY <= 208 then
			return "hue"
		end
		return nil
	end
	element._onPress = function(_, region, localX, localY)
		if region == "sv" then
			updateSV(localX, localY)
		elseif region == "hue" then
			updateHue(localX)
		end
	end
	element._onDrag = function(_, region, localX, localY)
		if region == "sv" then
			updateSV(localX, localY)
		elseif region == "hue" then
			updateHue(localX)
		end
	end

	function element:Set(newValue, fireCallback)
		if typeof(newValue) ~= "Color3" then
			return
		end
		hue, saturation, brightness = Color3.toHSV(newValue)
		commit(fireCallback == true)
	end

	function element:Get()
		return color
	end

	paint()
	return addElement(category, element)
end

-- Menu and category UI ----------------------------------------------------

local activeMenus = {}
local savedLaserPointer = nil

local function disableLaserPointer()
	if #activeMenus == 0 then
		pcall(function()
			savedLaserPointer = VRService.LaserPointer
			VRService.LaserPointer = Enum.VRLaserPointerMode.Disabled
		end)
	end
end

local function restoreLaserPointer()
	if #activeMenus == 0 and savedLaserPointer ~= nil then
		pcall(function()
			if VRService.LaserPointer == Enum.VRLaserPointerMode.Disabled then
				VRService.LaserPointer = savedLaserPointer
			end
		end)
		savedLaserPointer = nil
	end
end

local function createCategory(menu, name)
	local page = makeFrame({
		Name = "Page",
		Size = UDim2.new(1, 0, 0, 260),
		BackgroundColor3 = Theme.Panel,
		BackgroundTransparency = 1,
		Visible = false,
		Parent = menu._scroll,
	})

	local emptyLabel = makeLabel({
		Name = "Empty",
		Text = "No controls in this category yet.",
		Position = UDim2.fromOffset(0, 130),
		Size = UDim2.new(1, 0, 0, 64),
		TextSize = 18,
		TextColor3 = Theme.TextFaint,
		TextXAlignment = Enum.TextXAlignment.Center,
		Parent = page,
	})

	local tab = makeFrame({
		Name = "Tab",
		Position = UDim2.fromOffset(0, (#menu._categories) * (LAYOUT.TabHeight + LAYOUT.TabGap)),
		Size = UDim2.fromOffset(LAYOUT.SidebarWidth, LAYOUT.TabHeight),
		BackgroundColor3 = Theme.Surface,
		Parent = menu._tabScroll,
	})
	addCorner(tab, 14)
	local tabStroke = addStroke(tab, Theme.Outline, 1, 0.55)

	local indicator = makeFrame({
		Name = "Indicator",
		Position = UDim2.fromOffset(0, 18),
		Size = UDim2.fromOffset(4, 28),
		BackgroundColor3 = menu:_accent(),
		Visible = false,
		Parent = tab,
	})
	addCorner(indicator, 2)

	local tabLabel = makeLabel({
		Name = "Label",
		Text = name,
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.new(1, -70, 1, 0),
		TextSize = 19,
		TextColor3 = Theme.TextDim,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = tab,
	})

	local tabCount = makeLabel({
		Name = "Count",
		Text = "0",
		Position = UDim2.new(1, -52, 0, 0),
		Size = UDim2.fromOffset(34, 64),
		TextSize = 14,
		Font = Theme.FontBold,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = Theme.TextFaint,
		Parent = tab,
	})

	local category = {
		_menu = menu,
		_name = name,
		_page = page,
		_elements = {},
		_totalHeight = 0,
		_tab = tab,
		_tabStroke = tabStroke,
		_tabLabel = tabLabel,
		_tabCount = tabCount,
		_indicator = indicator,
		_empty = emptyLabel,
		_tabHovered = false,
	}

	function category:_layout()
		local y = 0
		for _, element in ipairs(self._elements) do
			element._rect.x = 0
			element._rect.y = y
			element._rect.w = CARD_WIDTH
			element._rect.h = element._height
			element._frame.Position = UDim2.fromOffset(0, y)
			y += element._height + LAYOUT.CardGap
		end
		local total = math.max(0, y - LAYOUT.CardGap)
		self._totalHeight = total
		self._page.Size = UDim2.new(1, 0, 0, math.max(total, 260))
		if self._menu._activeCategory == self then
			self._menu._scroll.CanvasSize = UDim2.new(0, 0, 0, math.max(total + 8, 1))
		end
	end

	function category:_refreshEmpty()
		self._empty.Visible = #self._elements == 0
	end

	function category:_refreshTab(accent)
		accent = accent or self._menu:_accent()
		local active = self._menu._activeCategory == self
		if active then
			self._tab.BackgroundColor3 = Theme.Surface:Lerp(accent, 0.18)
			self._tabStroke.Color = accent
			self._tabStroke.Transparency = 0.45
			self._tabLabel.TextColor3 = Theme.White
			self._tabCount.TextColor3 = lighten(accent, 0.2)
			self._indicator.BackgroundColor3 = accent
			self._indicator.Visible = true
		elseif self._tabHovered then
			self._tab.BackgroundColor3 = Theme.SurfaceHover
			self._tabStroke.Color = Theme.Outline
			self._tabStroke.Transparency = 0.3
			self._tabLabel.TextColor3 = Theme.Text
			self._tabCount.TextColor3 = Theme.TextDim
			self._indicator.Visible = false
		else
			self._tab.BackgroundColor3 = Theme.Surface
			self._tabStroke.Color = Theme.Outline
			self._tabStroke.Transparency = 0.55
			self._tabLabel.TextColor3 = Theme.TextDim
			self._tabCount.TextColor3 = Theme.TextFaint
			self._indicator.Visible = false
		end
	end

	function category:_setHovered(hovered)
		if self._tabHovered == hovered then
			return
		end
		self._tabHovered = hovered
		self:_refreshTab()
	end

	menu:_bindAccent(function(accent)
		category:_refreshTab(accent)
	end)

	function category:AddButton(options)
		return addButton(self, options)
	end

	function category:AddToggle(options)
		return addToggle(self, options)
	end

	function category:AddSlider(options)
		return addSlider(self, options)
	end

	function category:AddInput(options)
		return addInput(self, options)
	end

	function category:AddColorpicker(options)
		return addColorpicker(self, options)
	end

	return category
end

local function physicalCharacter(keyCode, shift)
	local digits = {
		[Enum.KeyCode.Zero] = "0",
		[Enum.KeyCode.One] = "1",
		[Enum.KeyCode.Two] = "2",
		[Enum.KeyCode.Three] = "3",
		[Enum.KeyCode.Four] = "4",
		[Enum.KeyCode.Five] = "5",
		[Enum.KeyCode.Six] = "6",
		[Enum.KeyCode.Seven] = "7",
		[Enum.KeyCode.Eight] = "8",
		[Enum.KeyCode.Nine] = "9",
		[Enum.KeyCode.KeypadZero] = "0",
		[Enum.KeyCode.KeypadOne] = "1",
		[Enum.KeyCode.KeypadTwo] = "2",
		[Enum.KeyCode.KeypadThree] = "3",
		[Enum.KeyCode.KeypadFour] = "4",
		[Enum.KeyCode.KeypadFive] = "5",
		[Enum.KeyCode.KeypadSix] = "6",
		[Enum.KeyCode.KeypadSeven] = "7",
		[Enum.KeyCode.KeypadEight] = "8",
		[Enum.KeyCode.KeypadNine] = "9",
	}
	local punctuation = {
		[Enum.KeyCode.Period] = ".",
		[Enum.KeyCode.Comma] = ",",
		[Enum.KeyCode.Minus] = "-",
		[Enum.KeyCode.Equals] = "=",
		[Enum.KeyCode.Semicolon] = ";",
		[Enum.KeyCode.Quote] = "'",
		[Enum.KeyCode.Slash] = "/",
		[Enum.KeyCode.BackSlash] = "\\",
		[Enum.KeyCode.LeftBracket] = "[",
		[Enum.KeyCode.RightBracket] = "]",
		[Enum.KeyCode.Backquote] = "`",
	}
	if digits[keyCode] then
		return digits[keyCode]
	end
	if punctuation[keyCode] then
		return punctuation[keyCode]
	end
	local name = keyCode.Name
	if #name == 1 and string.match(name, "^[A-Za-z]$") then
		if shift then
			return string.upper(name)
		end
		return string.lower(name)
	end
	return nil
end

local function createMenu(options)
	options = type(options) == "table" and options or {}

	local title = tostring(options.Title or "Questie")
	local hand = string.lower(tostring(options.Hand or "Left"))
	if hand ~= "right" then
		hand = "Left"
	else
		hand = "Right"
	end
	local pointerHand = hand == "Left" and "Right" or "Left"
	local handEnum = hand == "Left" and Enum.UserCFrame.LeftHand or Enum.UserCFrame.RightHand
	local pointerEnum = hand == "Left" and Enum.UserCFrame.RightHand or Enum.UserCFrame.LeftHand
	local scale = tonumber(options.Scale)
	if not isFiniteNumber(scale) then
		scale = 1
	end
	scale = math.clamp(scale, 0.25, 3)

	local menu = {
		Title = title,
		Version = LIB_VERSION,
		_hand = hand,
		_pointerHand = pointerHand,
		_handEnum = handEnum,
		_pointerEnum = pointerEnum,
		_scale = scale,
		_accentSource = options.AccentColor,
		_userVisible = true,
		_requireGrip = options.RequireGrip ~= false,
		_destroyed = false,
		_categories = {},
		_activeCategory = nil,
		_accentBindings = {},
		_currentAccent = resolveAccent(options.AccentColor),
		_lastAccentRefresh = 0,
		_hoverTab = nil,
		_hoverElement = nil,
		_hoverRegion = nil,
		_captureElement = nil,
		_captureRegion = nil,
		_pointerRay = nil,
		_triggerWasDown = false,
		_keyboardOpen = false,
		_activeInput = nil,
		_keys = {},
		_hoverKey = nil,
		_lastVisible = nil,
		_hasSnapped = false,
	}

	function menu:_accent()
		return resolveAccent(self._accentSource)
	end

	function menu:_bindAccent(binding)
		self._accentBindings[#self._accentBindings + 1] = binding
		local ok, err = pcall(binding, self:_accent())
		if not ok then
			warn("[Questie] Accent binding error: " .. tostring(err))
		end
	end

	local folder = create("Folder", {
		Name = "Questie",
		Archivable = false,
		Parent = Workspace,
	})

	local anchor = create("Part", {
		Name = "QuestieWorldAnchor",
		Anchored = true,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
		Transparency = 1,
		Size = Vector3.new(0.05, 0.05, 0.05),
		CFrame = CFrame.identity,
		Parent = folder,
	})

	local world = createWorld(anchor, folder)

	local menuPart = create("Part", {
		Name = "QuestieHandMenu",
		Anchored = true,
		CanCollide = false,
		CanTouch = false,
		CanQuery = false,
		CastShadow = false,
		Locked = true,
		Transparency = 1,
		Size = Vector3.new(
			CANVAS.X * STUD_PER_PIXEL * scale,
			CANVAS.Y * STUD_PER_PIXEL * scale,
			0.02
		),
		CFrame = CFrame.identity,
		Parent = folder,
	})

	local gui = create("SurfaceGui", {
		Name = "QuestieSurface",
		Face = Enum.NormalId.Front,
		SizingMode = Enum.SurfaceGuiSizingMode.FixedSize,
		CanvasSize = CANVAS,
		PixelsPerStud = 100,
		AlwaysOnTop = true,
		LightInfluence = 0,
		ResetOnSpawn = false,
		Enabled = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = menuPart,
	})

	local root = makeFrame({
		Name = "Root",
		Size = UDim2.fromOffset(CANVAS.X, CANVAS.Y),
		BackgroundColor3 = Theme.Panel,
		ClipsDescendants = true,
		Parent = gui,
	})
	addCorner(root, 26)
	addStroke(root, Theme.Outline, 2, 0.35)

	-- Header ---------------------------------------------------------------
	local header = makeFrame({
		Name = "Header",
		Size = UDim2.fromOffset(CANVAS.X, LAYOUT.HeaderHeight),
		BackgroundColor3 = Theme.Header,
		Parent = root,
	})

	local accentStrip = makeFrame({
		Name = "AccentStrip",
		Size = UDim2.fromOffset(CANVAS.X, 5),
		BackgroundColor3 = menu:_accent(),
		Parent = header,
	})

	local titleLabel = makeLabel({
		Name = "Title",
		Text = title,
		Position = UDim2.fromOffset(50, 22),
		Size = UDim2.fromOffset(740, 46),
		TextSize = 34,
		Font = Theme.FontBold,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = header,
	})

	local badge = makeFrame({
		Name = "Badge",
		Position = UDim2.fromOffset(820, 40),
		Size = UDim2.fromOffset(132, 36),
		BackgroundColor3 = Theme.Panel,
		Parent = header,
	})
	addCorner(badge, 18)
	local badgeStroke = addStroke(badge, menu:_accent(), 1, 0.35)
	makeLabel({
		Name = "BadgeText",
		Text = "VR READY",
		Size = UDim2.fromScale(1, 1),
		TextSize = 13,
		Font = Theme.FontBold,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = Theme.Text,
		Parent = badge,
	})
	makeFrame({
		Name = "HeaderLine",
		Position = UDim2.fromOffset(0, LAYOUT.HeaderHeight - 2),
		Size = UDim2.fromOffset(CANVAS.X, 2),
		BackgroundColor3 = Theme.Outline,
		BackgroundTransparency = 0.4,
		Parent = header,
	})

	menu:_bindAccent(function(accent)
		accentStrip.BackgroundColor3 = accent
		badgeStroke.Color = accent
	end)

	-- Sidebar --------------------------------------------------------------
	makeLabel({
		Name = "CategoryHeading",
		Text = "CATEGORIES",
		Position = UDim2.fromOffset(LAYOUT.SidebarX, 158),
		Size = UDim2.fromOffset(LAYOUT.SidebarWidth, 18),
		TextSize = 12,
		Font = Theme.FontBold,
		TextColor3 = Theme.TextFaint,
		Parent = root,
	})

	local tabScroll = create("ScrollingFrame", {
		Name = "Tabs",
		Position = UDim2.fromOffset(LAYOUT.SidebarX, 186),
		Size = UDim2.fromOffset(LAYOUT.SidebarWidth, 1066),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromOffset(0, 0),
		ScrollBarThickness = 0,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ClipsDescendants = true,
		Parent = root,
	})
	menu._tabScroll = tabScroll

	makeFrame({
		Name = "SidebarDivider",
		Position = UDim2.fromOffset(286, 158),
		Size = UDim2.fromOffset(1, 1192),
		BackgroundColor3 = Theme.Outline,
		BackgroundTransparency = 0.55,
		Parent = root,
	})

	-- Content --------------------------------------------------------------
	local contentTitle = makeLabel({
		Name = "ContentTitle",
		Text = "No categories",
		Position = UDim2.fromOffset(LAYOUT.ContentX, 152),
		Size = UDim2.fromOffset(470, 46),
		TextSize = 30,
		Font = Theme.FontBold,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = root,
	})

	local contentCount = makeLabel({
		Name = "ContentCount",
		Text = "0 CONTROLS",
		Position = UDim2.fromOffset(770, 162),
		Size = UDim2.fromOffset(202, 28),
		TextSize = 15,
		Font = Theme.FontBold,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = Theme.TextDim,
		Parent = root,
	})

	makeFrame({
		Name = "ContentDivider",
		Position = UDim2.fromOffset(LAYOUT.ContentX, 212),
		Size = UDim2.fromOffset(LAYOUT.ContentWidth, 1),
		BackgroundColor3 = Theme.Outline,
		BackgroundTransparency = 0.55,
		Parent = root,
	})

	local scroll = create("ScrollingFrame", {
		Name = "Content",
		Position = UDim2.fromOffset(LAYOUT.ContentX, LAYOUT.ScrollY),
		Size = UDim2.fromOffset(LAYOUT.ContentWidth, LAYOUT.ScrollHeight),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromOffset(0, 0),
		ScrollBarThickness = 0,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ClipsDescendants = true,
		Parent = root,
	})
	menu._scroll = scroll

	-- Keyboard overlay -----------------------------------------------------
	local keyboardOverlay = makeFrame({
		Name = "KeyboardOverlay",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Black,
		BackgroundTransparency = 0.5,
		Visible = false,
		ZIndex = 50,
		Parent = root,
	})

	local keyboardPanel = makeFrame({
		Name = "Panel",
		Position = UDim2.fromOffset(90, 457),
		Size = UDim2.fromOffset(820, 486),
		BackgroundColor3 = Theme.Panel,
		ZIndex = 51,
		Parent = keyboardOverlay,
	})
	addCorner(keyboardPanel, 22)
	addStroke(keyboardPanel, Theme.Outline, 2, 0.25)

	local keyboardAccent = makeFrame({
		Name = "Accent",
		Position = UDim2.fromOffset(30, 0),
		Size = UDim2.fromOffset(760, 4),
		BackgroundColor3 = menu:_accent(),
		ZIndex = 52,
		Parent = keyboardPanel,
	})
	addCorner(keyboardAccent, 2)
	menu:_bindAccent(function(accent)
		keyboardAccent.BackgroundColor3 = accent
	end)

	makeLabel({
		Name = "KeyboardTitle",
		Text = "TEXT INPUT",
		Position = UDim2.fromOffset(30, 18),
		Size = UDim2.fromOffset(760, 20),
		TextSize = 13,
		Font = Theme.FontBold,
		TextColor3 = Theme.TextFaint,
		ZIndex = 52,
		Parent = keyboardPanel,
	})

	local keyboardField = makeFrame({
		Name = "Field",
		Position = UDim2.fromOffset(30, 46),
		Size = UDim2.fromOffset(760, 64),
		BackgroundColor3 = Theme.Inset,
		ZIndex = 52,
		Parent = keyboardPanel,
	})
	addCorner(keyboardField, 12)
	addStroke(keyboardField, Theme.Outline, 1, 0.4)

	local keyboardValue = makeLabel({
		Name = "Value",
		Position = UDim2.fromOffset(18, 0),
		Size = UDim2.new(1, -36, 1, 0),
		TextSize = 24,
		TextColor3 = Theme.Text,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 53,
		Parent = keyboardField,
	})

	menu._keyboardOverlay = keyboardOverlay
	menu._keyboardPanel = keyboardPanel
	menu._keyboardField = keyboardField
	menu._keyboardValue = keyboardValue

	local function addKey(labelText, action, x, y, width, height, primary, fontSize)
		local keyFrame = makeFrame({
			Name = "Key_" .. tostring(action),
			Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(width, height),
			BackgroundColor3 = primary and menu:_accent() or Theme.Surface,
			ZIndex = 52,
			Parent = keyboardPanel,
		})
		addCorner(keyFrame, 10)
		local keyStroke = addStroke(keyFrame, Theme.Outline, 1, primary and 1 or 0.55)

		local keyLabel = makeLabel({
			Name = "Label",
			Text = labelText,
			Size = UDim2.fromScale(1, 1),
			TextSize = fontSize or 20,
			Font = Theme.FontBold,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextColor3 = primary and Theme.Panel or Theme.Text,
			ZIndex = 53,
			Parent = keyFrame,
		})

		local record = {
			Action = action,
			Label = keyLabel,
			Frame = keyFrame,
			Stroke = keyStroke,
			Primary = primary,
			X = 90 + x,
			Y = 457 + y,
			W = width,
			H = height,
			Hovered = false,
		}

		local function paintKey()
			if primary then
				keyFrame.BackgroundColor3 = record.Hovered and lighten(menu:_accent(), 0.1) or menu:_accent()
				keyLabel.TextColor3 = Theme.Panel
			else
				keyFrame.BackgroundColor3 = record.Hovered and Theme.SurfaceHover or Theme.Surface
				keyLabel.TextColor3 = Theme.Text
				keyStroke.Transparency = record.Hovered and 0.25 or 0.55
			end
		end
		record.Paint = paintKey

		if primary then
			menu:_bindAccent(function()
				paintKey()
			end)
		end

		menu._keys[#menu._keys + 1] = record
		return record
	end

	local digitRow = "1234567890"
	for index = 1, #digitRow do
		local char = string.sub(digitRow, index, index)
		addKey(char, char, 34 + (index - 1) * 76, 136, 68, 56, false, 21)
	end

	local topRow = "QWERTYUIOP"
	for index = 1, #topRow do
		local char = string.sub(topRow, index, index)
		addKey(char, string.lower(char), 34 + (index - 1) * 76, 200, 68, 56, false, 21)
	end

	local homeRow = "ASDFGHJKL"
	for index = 1, #homeRow do
		local char = string.sub(homeRow, index, index)
		addKey(char, string.lower(char), 72 + (index - 1) * 76, 264, 68, 56, false, 21)
	end

	local bottomRow = "ZXCVBNM.,"
	for index = 1, #bottomRow do
		local char = string.sub(bottomRow, index, index)
		addKey(char, string.lower(char), 72 + (index - 1) * 76, 328, 68, 56, false, 21)
	end

	addKey("SPACE", " ", 34, 392, 320, 56, false, 14)
	addKey("DEL", "backspace", 362, 392, 150, 56, false, 16)
	addKey("CLEAR", "clear", 520, 392, 130, 56, false, 14)
	addKey("DONE", "done", 658, 392, 128, 56, true, 15)

	-- Pointer --------------------------------------------------------------
	local pointer = create("SphereHandleAdornment", {
		Name = "QuestiePointer",
		Adornee = anchor,
		CFrame = CFrame.identity,
		Radius = math.clamp(0.014 * math.max(scale, 0.5), 0.008, 0.03),
		Color3 = menu:_accent(),
		Transparency = 0.1,
		AlwaysOnTop = true,
		Shading = Enum.AdornShading.AlwaysOnTop,
		ZIndex = 10,
		AdornCullingMode = Enum.AdornCullingMode.Never,
		Visible = false,
		Parent = anchor,
	})

	menu._folder = folder
	menu._anchor = anchor
	menu._world = world
	menu._part = menuPart
	menu._gui = gui
	menu._root = root
	menu._pointer = pointer
	menu._contentTitle = contentTitle
	menu._contentCount = contentCount

	disableLaserPointer()
	activeMenus[#activeMenus + 1] = menu

	-- Public and internal methods ------------------------------------------

	function menu:_computeVisible()
		if self._destroyed or not self._userVisible then
			return false
		end
		if VRService.VREnabled ~= true then
			return false
		end
		if self._requireGrip and not gripDown(self._hand) then
			return false
		end
		return isUserCFrameEnabled(self._handEnum)
	end

	function menu:_refreshCategoryCount(category)
		if not category then
			return
		end
		local count = #category._elements
		category._tabCount.Text = tostring(count)
		if self._activeCategory == category then
			self._contentCount.Text = string.format("%d CONTROL%s", count, count == 1 and "" or "S")
		end
	end

	function menu:_refreshTabScroll()
		local total = #self._categories * (LAYOUT.TabHeight + LAYOUT.TabGap) - LAYOUT.TabGap
		self._tabScroll.CanvasSize = UDim2.fromOffset(0, math.max(total, 1))
	end

	function menu:_setHoverElement(element, region)
		if self._hoverElement == element and self._hoverRegion == region then
			return
		end
		local previous = self._hoverElement
		self._hoverElement = element
		self._hoverRegion = region
		if previous and not previous._destroyed then
			previous:_setHover(nil)
		end
		if element and not element._destroyed then
			element:_setHover(region)
		end
	end

	function menu:_setHoverTab(category)
		if self._hoverTab == category then
			return
		end
		local previous = self._hoverTab
		self._hoverTab = category
		if previous then
			previous:_setHovered(false)
		end
		if category then
			category:_setHovered(true)
		end
	end

	function menu:_setHoverKey(key)
		if self._hoverKey == key then
			return
		end
		local previous = self._hoverKey
		self._hoverKey = key
		if previous then
			previous.Hovered = false
			previous.Paint()
		end
		if key then
			key.Hovered = true
			key.Paint()
		end
	end

	function menu:_clearHover()
		self:_setHoverElement(nil, nil)
		self:_setHoverTab(nil)
		self:_setHoverKey(nil)
	end

	function menu:_cancelCapture()
		local element = self._captureElement
		if element and not element._destroyed then
			element:_release(self._captureRegion, 0, 0)
		end
		self._captureElement = nil
		self._captureRegion = nil
	end

	function menu:_applyVisibility(visible)
		self._lastVisible = visible
		self._gui.Enabled = visible
		self._pointer.Visible = false
		if not visible then
			self:_clearHover()
			self:_cancelCapture()
			self:_closeInput(false)
			self._triggerWasDown = false
			self._pointerRay = nil
			self._hasSnapped = false
		else
			-- Do not treat a trigger that was already held when the menu
			-- appeared as a fresh click.
			self._triggerWasDown = triggerDown(self._pointerHand)
		end
	end

	function menu:_selectCategory(category)
		if category == nil or self._destroyed then
			return
		end
		self:_setHoverElement(nil, nil)
		self:_setHoverTab(nil)
		self._activeCategory = category
		for _, item in ipairs(self._categories) do
			item._page.Visible = item == category
			item:_refreshTab()
		end
		self._contentTitle.Text = category._name
		self:_refreshCategoryCount(category)
		self._scroll.CanvasPosition = Vector2.new(0, 0)
		self._scroll.CanvasSize = UDim2.fromOffset(0, math.max(category._totalHeight + 8, 1))

		local viewHeight = self._tabScroll.AbsoluteSize.Y
		if viewHeight <= 0 then
			viewHeight = 1066
		end
		local top = category._tab.Position.Y.Offset
		local current = self._tabScroll.CanvasPosition.Y
		if top < current then
			current = top
		elseif top + LAYOUT.TabHeight > current + viewHeight then
			current = top + LAYOUT.TabHeight - viewHeight
		end
		self._tabScroll.CanvasPosition = Vector2.new(0, math.max(0, current))
	end

	function menu:AddCategory(name)
		if self._destroyed then
			return nil
		end
		name = tostring(name or "Category")
		if name == "" then
			name = "Category"
		end
		local category = createCategory(self, name)
		self._categories[#self._categories + 1] = category
		self:_refreshTabScroll()
		self:_refreshCategoryCount(category)
		if self._activeCategory == nil then
			self:_selectCategory(category)
		end
		return category
	end

	-- Keyboard -------------------------------------------------------------
	function menu:_keyAt(px, py)
		for _, key in ipairs(self._keys) do
			if px >= key.X and px <= key.X + key.W and py >= key.Y and py <= key.Y + key.H then
				return key
			end
		end
		return nil
	end

	function menu:_openInput(element)
		if element == nil or element._destroyed then
			return
		end
		if self._keyboardOpen and self._activeInput == element then
			return
		end
		if self._keyboardOpen then
			self:_closeInput(false)
		end
		self._activeInput = element
		self._keyboardOpen = true
		self._keyboardOverlay.Visible = true
		self._keyboardValue.Text = element._value or ""
		element:_setEditing(true)
		self:_setHoverElement(nil, nil)
		self:_setHoverTab(nil)
		self:_setHoverKey(nil)
	end

	function menu:_closeInput(_commit)
		local element = self._activeInput
		self._activeInput = nil
		self._keyboardOpen = false
		self._keyboardOverlay.Visible = false
		self._keyboardValue.Text = ""
		self:_setHoverKey(nil)
		if element and not element._destroyed then
			element:_setEditing(false)
		end
	end

	function menu:_keyboardAction(action)
		if not self._keyboardOpen or not self._activeInput then
			return
		end
		if action == "done" then
			self:_closeInput(true)
			return
		end
		local value = self._activeInput._value or ""
		if action == "backspace" then
			value = string.sub(value, 1, math.max(0, #value - 1))
		elseif action == "clear" then
			value = ""
		else
			value = value .. action
			if #value > MAX_INPUT_LENGTH then
				value = string.sub(value, 1, MAX_INPUT_LENGTH)
			end
		end
		self._activeInput:_setTextFromKeyboard(value)
		if self._destroyed then
			return
		end
		self._keyboardValue.Text = value
	end

	-- Pointer --------------------------------------------------------------
	function menu:_tabAt(px, py)
		if self._keyboardOpen then
			return nil
		end
		if px < LAYOUT.SidebarX or px > LAYOUT.SidebarX + LAYOUT.SidebarWidth then
			return nil
		end
		local viewTop = 186
		local viewHeight = 1066
		if py < viewTop or py > viewTop + viewHeight then
			return nil
		end
		local scrollY = self._tabScroll.CanvasPosition.Y
		for _, category in ipairs(self._categories) do
			local top = viewTop + category._tab.Position.Y.Offset - scrollY
			if py >= top and py <= top + LAYOUT.TabHeight then
				return category
			end
		end
		return nil
	end

	function menu:_elementAt(px, py)
		if self._keyboardOpen or self._activeCategory == nil then
			return nil
		end
		if px < LAYOUT.ContentX or px > LAYOUT.ContentX + LAYOUT.ContentWidth then
			return nil
		end
		if py < LAYOUT.ScrollY or py > LAYOUT.ScrollY + LAYOUT.ScrollHeight then
			return nil
		end
		local contentY = py - LAYOUT.ScrollY + self._scroll.CanvasPosition.Y
		local localX = px - LAYOUT.ContentX
		for _, element in ipairs(self._activeCategory._elements) do
			local rect = element._rect
			if contentY >= rect.y and contentY <= rect.y + rect.h then
				local localY = contentY - rect.y
				local region = element:_hitTest(localX, localY)
				if region then
					return element, region, localX, localY
				end
			end
		end
		return nil
	end

	function menu:_updateHover(px, py, inside)
		if not inside then
			self:_clearHover()
			return
		end
		if self._keyboardOpen then
			self:_setHoverElement(nil, nil)
			self:_setHoverTab(nil)
			self:_setHoverKey(self:_keyAt(px, py))
			return
		end
		self:_setHoverKey(nil)
		local category = self:_tabAt(px, py)
		if category then
			self:_setHoverElement(nil, nil)
			self:_setHoverTab(category)
			return
		end
		self:_setHoverTab(nil)
		local element, region = self:_elementAt(px, py)
		self:_setHoverElement(element, region)
	end

	function menu:_autoScroll(dt, px, py)
		if self._captureElement or self._keyboardOpen or self._triggerWasDown then
			return
		end

		if px >= LAYOUT.SidebarX and px <= LAYOUT.SidebarX + LAYOUT.SidebarWidth
			and py >= 186 and py <= 186 + 1066 then
			local total = #self._categories * (LAYOUT.TabHeight + LAYOUT.TabGap) - LAYOUT.TabGap
			local maximum = math.max(0, total - 1066)
			if maximum > 0 then
				local direction = 0
				if py < 186 + 64 then
					direction = -1
				elseif py > 186 + 1066 - 64 then
					direction = 1
				end
				if direction ~= 0 then
					local current = self._tabScroll.CanvasPosition.Y
					local target = math.clamp(current + direction * 1200 * dt, 0, maximum)
					self._tabScroll.CanvasPosition = Vector2.new(0, target)
				end
			end
		end

		if self._activeCategory and px >= LAYOUT.ContentX and px <= LAYOUT.ContentX + LAYOUT.ContentWidth
			and py >= LAYOUT.ScrollY and py <= LAYOUT.ScrollY + LAYOUT.ScrollHeight then
			local maximum = math.max(0, self._activeCategory._totalHeight + 8 - LAYOUT.ScrollHeight)
			if maximum > 0 then
				local direction = 0
				if py < LAYOUT.ScrollY + 64 then
					direction = -1
				elseif py > LAYOUT.ScrollY + LAYOUT.ScrollHeight - 64 then
					direction = 1
				end
				if direction ~= 0 then
					local current = self._scroll.CanvasPosition.Y
					local target = math.clamp(current + direction * 900 * dt, 0, maximum)
					self._scroll.CanvasPosition = Vector2.new(0, target)
				end
			end
		end
	end

	function menu:_pressAt(px, py)
		if self._keyboardOpen then
			local key = self:_keyAt(px, py)
			if key then
				self:_keyboardAction(key.Action)
			end
			return
		end

		local category = self:_tabAt(px, py)
		if category then
			self:_selectCategory(category)
			return
		end

		local element, region, localX, localY = self:_elementAt(px, py)
		if element then
			self._captureElement = element
			self._captureRegion = region
			element:_press(region, localX, localY)
		end
	end

	function menu:_dragAt(px, py)
		local element = self._captureElement
		if not element or element._destroyed then
			return
		end
		local localX = px - LAYOUT.ContentX
		local localY = (py - LAYOUT.ScrollY) + self._scroll.CanvasPosition.Y - element._rect.y
		element:_drag(self._captureRegion, localX, localY)
	end

	function menu:_releaseAt(px, py)
		local element = self._captureElement
		if element and not element._destroyed then
			local localX = px - LAYOUT.ContentX
			local localY = (py - LAYOUT.ScrollY) + self._scroll.CanvasPosition.Y - element._rect.y
			element:_release(self._captureRegion, localX, localY)
		end
		self._captureElement = nil
		self._captureRegion = nil
	end

	function menu:_update(dt)
		if self._destroyed then
			return
		end

		self._accentTimer = (self._accentTimer or 0) + dt
		if self._accentTimer >= 0.2 then
			self._accentTimer = 0
			local accent = self:_accent()
			self._currentAccent = accent
			for _, binding in ipairs(self._accentBindings) do
				local ok, err = pcall(binding, accent)
				if not ok then
					warn("[Questie] Accent binding error: " .. tostring(err))
				end
			end
			self._pointer.Color3 = accent
		end

		local visible = self:_computeVisible()
		if visible ~= self._lastVisible then
			self:_applyVisibility(visible)
		end
		if not visible then
			return
		end

		local camera = Workspace.CurrentCamera
		if not camera then
			return
		end

		local handWorld = trackedCFrame(self._handEnum)
		local handPosition = handWorld.Position

		-- The menu is mounted to the holding hand instead of turning to face
		-- the headset. Its screen normal is the direction to the right of the
		-- hand's look vector, and the screen up follows the hand's up vector,
		-- so the panel turns and rolls with the controller.
		local face = handWorld.RightVector
		local up = handWorld.UpVector
		local flatFace = Vector3.new(face.X, 0, face.Z)
		if math.abs(face.Y) > 0.99 or flatFace.Magnitude < 1e-3 then
			-- The controller is rolled so its right axis points almost
			-- straight up or down, which gives lookAt no stable screen
			-- orientation. Keep the panel upright and face the horizontal
			-- right of the hand's look direction instead.
			local flatLook = Vector3.new(handWorld.LookVector.X, 0, handWorld.LookVector.Z)
			if flatLook.Magnitude < 1e-3 then
				local cameraLook = camera.CFrame.LookVector
				flatLook = Vector3.new(cameraLook.X, 0, cameraLook.Z)
			end
			if flatLook.Magnitude < 1e-3 then
				flatLook = Vector3.new(0, 0, -1)
			end
			face = flatLook.Unit:Cross(Vector3.yAxis)
			up = Vector3.yAxis
		end
		face = face.Unit

		local partSize = self._part.Size
		local center = handPosition + Vector3.new(0, partSize.Y * 0.5 + 0.05, 0) + face * 0.07
		local target = CFrame.lookAt(center, center + face, up)
		if not self._hasSnapped or (self._part.CFrame.Position - center).Magnitude > 4 then
			self._part.CFrame = target
			self._hasSnapped = true
		else
			local alpha = 1 - math.exp(-dt * 18)
			self._part.CFrame = self._part.CFrame:Lerp(target, alpha)
		end

		local pointerEnabled = isUserCFrameEnabled(self._pointerEnum)
		local pointerWorld = trackedCFrame(self._pointerEnum)
		local pointerOrigin = pointerWorld.Position
		local pointerDirection = pointerWorld.LookVector
		local normal = self._part.CFrame.LookVector
		local planePoint = self._part.CFrame * Vector3.new(0, 0, -partSize.Z * 0.5)
		local denominator = pointerDirection:Dot(normal)

		local planeHit = false
		local inside = false
		local px, py
		self._pointerRay = nil
		self._pointer.Visible = false

		if pointerEnabled and denominator < -1e-4 then
			local distance = (planePoint - pointerOrigin):Dot(normal) / denominator
			if distance > 0 and distance <= 12 then
				local hit = pointerOrigin + pointerDirection * distance
				local localPosition = self._part.CFrame:PointToObjectSpace(hit)
				local u = 0.5 - localPosition.X / partSize.X
				local v = 0.5 - localPosition.Y / partSize.Y
				inside = u >= 0 and u <= 1 and v >= 0 and v <= 1
				px = u * CANVAS.X
				py = v * CANVAS.Y
				planeHit = true
				self._lastPX = px
				self._lastPY = py
				self._pointerRay = {
					Origin = pointerOrigin,
					Direction = pointerDirection,
					Hit = hit,
				}
				if inside then
					self._pointer.CFrame = CFrame.new(hit + normal * 0.01)
					self._pointer.Color3 = self._currentAccent
					self._pointer.Visible = true
				end
			end
		end

		if planeHit and inside and not self._captureElement then
			self:_autoScroll(dt, px, py)
		end
		self:_updateHover(px, py, inside)

		local down = pointerEnabled and triggerDown(self._pointerHand) or false
		if down and not self._triggerWasDown and inside then
			self:_pressAt(px, py)
			if self._destroyed then
				return
			end
		end
		if down and planeHit and self._captureElement then
			self:_dragAt(px, py)
			if self._destroyed then
				return
			end
		end
		if not down and self._triggerWasDown then
			self:_releaseAt(self._lastPX or 0, self._lastPY or 0)
			if self._destroyed then
				return
			end
		end
		self._triggerWasDown = down
	end

	-- Public API -----------------------------------------------------------
	function menu:GetInputs()
		return makeInputSnapshot(self)
	end

	function menu:SetVisible(value)
		self._userVisible = value ~= false
		if not self._userVisible then
			self:_applyVisibility(false)
		end
	end

	function menu:IsVisible()
		return self:_computeVisible()
	end

	function menu:Toggle()
		self:SetVisible(not self._userVisible)
	end

	function menu:Line(origin, target, color, alwaysOnTop)
		return self._world.Line(origin, target, color, alwaysOnTop)
	end

	function menu:Box(position, size, color, alwaysOnTop)
		return self._world.Box(position, size, color, alwaysOnTop)
	end

	function menu:Text(position, a, b, c, d, e)
		if type(a) == "string" then
			-- Menu:Text(position, text, textSize, color, font?, alwaysOnTop?)
			return self._world.Text(position, a, b, c, d, e)
		end
		if type(a) == "number" and type(b) == "string" then
			-- Menu:Text(position, textSize, text, color, font?, alwaysOnTop?)
			return self._world.Text(position, b, a, c, d, e)
		end
		-- Documented signature: Menu:Text(position, textSize, color, font?, alwaysOnTop?)
		-- Creates an empty label; use the returned handle's SetText method.
		return self._world.Text(position, "", a, b, c, d)
	end

	function menu:Boxhandle(position, size, color, alwaysOnTop)
		return self._world.Boxhandle(position, size, color, alwaysOnTop)
	end

	function menu:Destroy()
		if self._destroyed then
			return
		end
		self._destroyed = true
		self:_closeInput(false)
		self:_cancelCapture()
		if self._renderConnection then
			self._renderConnection:Disconnect()
			self._renderConnection = nil
		end
		if self._physicalConnection then
			self._physicalConnection:Disconnect()
			self._physicalConnection = nil
		end
		self._gui.Enabled = false
		self._pointer.Visible = false
		if self._folder then
			self._folder:Destroy()
			self._folder = nil
		end
		self._world = nil
		self._categories = {}
		self._activeCategory = nil
		self._accentBindings = {}
		for index = #activeMenus, 1, -1 do
			if activeMenus[index] == self then
				table.remove(activeMenus, index)
			end
		end
		restoreLaserPointer()
	end

	-- Connections ----------------------------------------------------------
	menu._renderConnection = RunService.RenderStepped:Connect(function(dt)
		local ok, err = pcall(menu._update, menu, dt)
		if not ok then
			warn("[Questie] Update error: " .. tostring(err))
		end
	end)

	menu._physicalConnection = UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or menu._destroyed or not menu._keyboardOpen then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		local code = input.KeyCode
		if code == Enum.KeyCode.Backspace then
			menu:_keyboardAction("backspace")
		elseif code == Enum.KeyCode.Return or code == Enum.KeyCode.KeypadEnter or code == Enum.KeyCode.Escape then
			menu:_closeInput(true)
		elseif code == Enum.KeyCode.Space then
			menu:_keyboardAction(" ")
		else
			local shift = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
				or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
			local character = physicalCharacter(code, shift)
			if character then
				menu:_keyboardAction(character)
			end
		end
	end)

	return menu
end

-- Library -----------------------------------------------------------------

local Questie = {
	Version = LIB_VERSION,
	Name = "Questie",
}

function Questie.new(options)
	return createMenu(options)
end

return Questie
