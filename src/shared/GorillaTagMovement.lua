--[[
	GorillaTagMovement

	A client-side Luau port of Another Axiom's open-source Gorilla Tag
	locomotion. The original C# is MIT licensed:

		https://github.com/Another-Axiom/GorillaLocomotion

	The important parts of Player.cs are reproduced here:

	- Each hand has a "follower" position that sticks to world geometry while
	  the hand is touching it.
	- Hand movement is swept with iterative sphere casts. When a hand hits, the
	  body is moved by the difference between the tracked hand and the contact
	  point, so the body follows the hand one-to-one.
	- With both hands touching, body movement is the average of both hands.
	  With one hand touching, it is used directly.
	- While touching, the character's velocity is held at zero for the final
	  contact state. A short history of body velocity is averaged into a launch
	  that is applied on the first frame after release, capped by maxJumpSpeed.
	- A head sphere cast keeps the rendered camera out of geometry. A ceiling
	  clamp suppresses the floor probe for that frame.
	- A hand that is pulled too far from its follower is unstuck if the line
	  back to the head is clear.
	- Surfaces can set a "GorillaSlip" attribute (0..1) to change how much a
	  braced hand slides.

	Character handling while movement is active
	-------------------------------------------
	- The Humanoid is PlatformStanding, with walking, jumping and auto-rotate
	  turned off.
	- The character's Head is its only collider. Every other part, including
	  HumanoidRootPart, has CanCollide = false. The Humanoid rewrites the
	  collision of some body parts on its own, so this is enforced right
	  before every physics step rather than once.
	- The root is rotated to the full headset orientation (yaw, pitch and
	  roll). The rotation pivots around the camera focus point, which sits at
	  the neck, so turning or tilting the head does not swing the camera or
	  sweep the Head collider through walls.
	- Body velocity for launches is measured at that pivot, so head rotation
	  is never mistaken for body movement.
	- Everything is restored when movement stops: collisions, humanoid
	  properties, and an upright (yaw-only) root.

	Unity units are metres. Roblox uses studs, so the port exposes a Scale
	option (default 3 studs per metre) that converts the original constants.
	Every converted value can also be overridden directly in studs.

	Multiplayer visibility
	---------------------
	Roblox replicates the local character's physics, so body movement is
	visible to other players. Client-created parts are not replicated, so this
	module draws its own neon balls on the replicated LeftHand/RightHand parts
	(or R6 arms) of other players. That requires VRService.AvatarGestures to
	be enabled in the place settings.

	Usage:
		local GorillaTagMovement = require(ReplicatedStorage.Shared.GorillaTagMovement)
		local movement = GorillaTagMovement.new(Menu)

		Settings:AddToggle({
			Label = "Gorilla Tag Movement",
			Callback = function(value)
				movement:SetEnabled(value)
			end,
		})
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local VRService = game:GetService("VRService")
local Workspace = workspace

local HANDS = { "Left", "Right" }

-- Values from GorillaLocomotion's Gorilla Rig prefab. Lengths are metres and
-- speeds are metres per second; they are multiplied by Scale at runtime.
local GORILLA = {
	VelocityHistorySize = 8,
	MaxArmLength = 1.5,
	UnstickDistance = 1,
	VelocityLimit = 0.4,
	MaxJumpSpeed = 6.5,
	JumpMultiplier = 1.1,
	HandRadius = 0.05,
	HeadRadius = 0.15,
	SlideFactor = 0.03,
	SingleHandSlideFactor = 0.001,
	Precision = 0.995,
	HandGravity = 9.8,
	BodyGravity = 9.8,
}

local DEFAULTS = {
	Scale = 3,
	BallSize = 0.3,
	GroundFriction = 6,
}

-- Camera focus offsets used by Roblox's PlayerModule (BaseCamera). The VR
-- camera is anchored to root.CFrame:PointToWorldSpace(offset), so rotating
-- the root around this point leaves the camera where it is.
local R15_HEAD_OFFSET = Vector3.new(0, 1.5, 0)
local R15_HEAD_OFFSET_NO_SCALING = Vector3.new(0, 2, 0)
local R6_HEAD_OFFSET = Vector3.new(0, 1.5, 0)
local DEFAULT_ROOT_HEIGHT = 2

local SLIP_ATTRIBUTES = { "GorillaSlip", "SlipPercentage", "GorillaTagSlip" }

local GorillaTagMovement = {}
GorillaTagMovement.__index = GorillaTagMovement

-- Helpers -----------------------------------------------------------------

local function createBall(parent, size)
	local ball = Instance.new("Part")
	ball.Name = "QuestieHandBall"
	ball.Shape = Enum.PartType.Ball
	ball.Material = Enum.Material.Neon
	ball.Color = Color3.new(1, 1, 1)
	ball.Size = Vector3.new(size, size, size)
	ball.CFrame = CFrame.identity
	ball.Anchored = true
	ball.CanCollide = false
	ball.CanQuery = false
	ball.CanTouch = false
	ball.CastShadow = false
	ball.Massless = true
	ball.Locked = true
	ball.TopSurface = Enum.SurfaceType.Smooth
	ball.BottomSurface = Enum.SurfaceType.Smooth
	ball.Transparency = 1
	ball.Parent = parent
	return ball
end

local function resolveCharacter(player)
	local character = player.Character
	if not character or not character.Parent then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or not root:IsA("BasePart") or humanoid.Health <= 0 then
		return nil
	end
	return character, humanoid, root
end

local function isFiniteVector3(value)
	return value ~= nil
		and value.X == value.X and value.Y == value.Y and value.Z == value.Z
		and math.abs(value.X) < 1e6
		and math.abs(value.Y) < 1e6
		and math.abs(value.Z) < 1e6
end

local function isValidRotation(cframe)
	if not cframe then
		return false
	end
	local look = cframe.LookVector
	local up = cframe.UpVector
	return isFiniteVector3(look) and isFiniteVector3(up) and look.Magnitude > 0.5 and up.Magnitude > 0.5
end

local function yawOnly(cframe)
	local look = cframe.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-4 then
		-- Looking straight up or down: fall back to the up vector, which
		-- points the way the face is turned.
		local up = cframe.UpVector
		flat = Vector3.new(up.X, 0, up.Z) * (look.Y > 0 and -1 or 1)
		if flat.Magnitude < 1e-4 then
			return CFrame.identity
		end
	end
	return CFrame.Angles(0, math.atan2(-flat.X, -flat.Z), 0)
end

local function cameraPivotOffset(humanoid, root)
	local offset
	if humanoid.RigType == Enum.HumanoidRigType.R15 then
		if humanoid.AutomaticScalingEnabled then
			offset = R15_HEAD_OFFSET + Vector3.new(0, (root.Size.Y - DEFAULT_ROOT_HEIGHT) * 0.5, 0)
		else
			offset = R15_HEAD_OFFSET_NO_SCALING
		end
	else
		offset = R6_HEAD_OFFSET
	end
	return offset + humanoid.CameraOffset
end

-- R15 rigs have separate hand parts. R6 rigs do not, so fall back to the end
-- of the arm nearest the hand.
local function getReplicatedHandPosition(character, handName)
	local hand = character:FindFirstChild(handName .. "Hand")
	if hand and hand:IsA("BasePart") then
		return hand.CFrame.Position
	end

	local arm = character:FindFirstChild(handName .. " Arm")
		or character:FindFirstChild(handName .. "Arm")
		or character:FindFirstChild(handName .. "LowerArm")
	if arm and arm:IsA("BasePart") then
		return arm.CFrame.Position - arm.CFrame.UpVector * (arm.Size.Y * 0.5)
	end

	return nil
end

local function remoteHandTrackingAvailable()
	return VRService.AvatarGestures == true
		and Workspace.AuthorityMode ~= Enum.AuthorityMode.Server
end

local function optionNumber(options, name, default, minimum, maximum)
	local value = tonumber(options[name])
	if not value or value ~= value then
		value = default
	end
	if minimum then
		value = math.max(minimum, value)
	end
	if maximum then
		value = math.min(maximum, value)
	end
	return value
end

local function projectOnPlane(vector, normal)
	return vector - normal * vector:Dot(normal)
end

local function readSlipAttribute(instance)
	local current = instance
	for _ = 1, 3 do
		if not current then
			break
		end
		for _, name in ipairs(SLIP_ATTRIBUTES) do
			local value = current:GetAttribute(name)
			if typeof(value) == "number" then
				return math.clamp(value, 0, 1)
			end
		end
		current = current.Parent
	end
	return nil
end

-- Construction --------------------------------------------------------------

function GorillaTagMovement.new(menu, options)
	if type(menu) ~= "table" or type(menu.GetInputs) ~= "function" then
		error("GorillaTagMovement.new expects a Questie menu as its first argument", 2)
	end
	options = type(options) == "table" and options or {}

	local self = setmetatable({}, GorillaTagMovement)
	self._menu = menu
	self._enabled = false
	self._destroyed = false
	self._showRemoteHands = options.ShowRemoteHands ~= false
	self._remoteWarningShown = false
	self._debug = options.Debug == true

	local scale = optionNumber(options, "Scale", DEFAULTS.Scale, 0.25, 20)
	self._ballSize = optionNumber(options, "BallSize", DEFAULTS.BallSize, 0.1, 1.2)

	self._velocityHistorySize = math.floor(
		optionNumber(options, "VelocityHistorySize", GORILLA.VelocityHistorySize, 2, 64)
	)
	self._maxArmLength = optionNumber(options, "MaxArmLength", GORILLA.MaxArmLength * scale, 0.5, 100)
	self._unstickDistance = optionNumber(options, "UnstickDistance", GORILLA.UnstickDistance * scale, 0.1, 100)
	self._velocityLimit = optionNumber(options, "VelocityLimit", GORILLA.VelocityLimit * scale, 0, 1000)
	self._maxJumpSpeed = optionNumber(
		options,
		"MaxJumpSpeed",
		tonumber(options.MaxSpeed) or GORILLA.MaxJumpSpeed * scale,
		1,
		2000
	)
	self._jumpMultiplier = optionNumber(options, "JumpMultiplier", GORILLA.JumpMultiplier, 0.1, 10)
	self._handRadius = optionNumber(options, "HandRadius", GORILLA.HandRadius * scale, 0.01, 2)
	self._headRadius = optionNumber(options, "HeadRadius", GORILLA.HeadRadius * scale, 0.05, 5)
	self._slideFactor = optionNumber(options, "SlideFactor", GORILLA.SlideFactor, 0, 1)
	self._singleHandSlideFactor =
		optionNumber(options, "SingleHandSlideFactor", GORILLA.SingleHandSlideFactor, 0, 1)
	self._precision = optionNumber(options, "Precision", GORILLA.Precision, 0.5, 0.9999)
	self._handGravity = optionNumber(options, "HandGravity", GORILLA.HandGravity * scale, 0, 1000)
	-- Roblox's default gravity (196.2) is far stronger than Gorilla Tag's at
	-- this scale, so the character gets its own gravity while movement is on.
	self._bodyGravity = optionNumber(options, "BodyGravity", GORILLA.BodyGravity * scale, 0, 1000)
	self._groundFriction = optionNumber(options, "GroundFriction", DEFAULTS.GroundFriction, 0, 100)
	self._orientBody = options.OrientBody ~= false
	self._groundSupport = options.GroundSupport ~= false
	self._maxHandTravel = math.max(2, self._maxArmLength * 1.5)
	self._maxTeleportDistance = math.max(20, self._maxArmLength * 6)

	if options.TorsoHitboxSize ~= nil or options.DisableRootCollision ~= nil then
		warn("[Questie] TorsoHitboxSize and DisableRootCollision are no longer used; only the Head collides")
	end

	-- Character ownership.
	self._character = nil
	self._humanoid = nil
	self._root = nil
	self._head = nil
	self._pivotOffset = R15_HEAD_OFFSET
	self._savedHumanoidState = nil
	self._savedCollisions = {}
	self._characterConnections = {}
	self._gravityForce = nil
	self._gravityAttachment = nil

	-- Tracking state.
	self._velocityHistory = {}
	self._velocityIndex = 1
	self._averageVelocity = Vector3.zero
	self._pendingLaunch = nil
	self._lastPivot = nil
	self._lastHead = nil
	self._lastLeft = nil
	self._lastRight = nil
	self._leftTouching = false
	self._rightTouching = false
	self._wasLeftTouching = false
	self._wasRightTouching = false
	self._hasTracking = false
	self._headBlockedAbove = false
	self._lastLaunchSpeed = 0

	self._folder = Instance.new("Folder")
	self._folder.Name = "QuestieGorillaTag"
	self._folder.Parent = Workspace

	self._remoteFolder = Instance.new("Folder")
	self._remoteFolder.Name = "RemoteHands"
	self._remoteFolder.Parent = self._folder

	self._balls = {}
	for _, hand in ipairs(HANDS) do
		self._balls[hand] = createBall(self._folder, self._ballSize)
	end

	self._remoteBalls = {}
	self._playerRemovingConnection = Players.PlayerRemoving:Connect(function(player)
		self:_removeRemoteBalls(player)
	end)

	self._rayParams = RaycastParams.new()
	self._rayParams.FilterType = Enum.RaycastFilterType.Exclude
	self._rayParams.RespectCanCollide = true

	self._renderConnection = RunService.RenderStepped:Connect(function(dt)
		local ok, err = pcall(self._update, self, dt)
		if not ok then
			warn("[Questie] GorillaTagMovement update error: " .. tostring(err))
		end
	end)

	-- The Humanoid resets CanCollide on some body parts while it simulates,
	-- so collisions are re-applied right before every physics step.
	self._physicsConnection = RunService.PreSimulation:Connect(function()
		if self._character then
			self:_enforceCollisions()
		end
	end)

	self:_resetTracking()
	self:SetEnabled(options.Enabled == true)
	return self
end

-- Public API ----------------------------------------------------------------

function GorillaTagMovement:SetEnabled(value)
	if self._destroyed then
		return
	end
	local enabled = value ~= false
	if self._enabled == enabled then
		return
	end
	self._enabled = enabled
	if not enabled then
		self:_releaseCharacter()
		self:_resetTracking()
		self:_hideLocalBalls()
	end
end

function GorillaTagMovement:IsEnabled()
	return self._enabled
end

function GorillaTagMovement:SetRemoteHandsEnabled(value)
	if self._destroyed then
		return
	end
	self._showRemoteHands = value ~= false
	if not self._showRemoteHands then
		self:_hideRemoteBalls()
	end
end

function GorillaTagMovement:AreRemoteHandsEnabled()
	return self._showRemoteHands
end

function GorillaTagMovement:GetBall(hand)
	if hand == "Left" or hand == "Right" then
		return self._balls[hand]
	end
	return nil
end

function GorillaTagMovement:GetState()
	return {
		Enabled = self._enabled,
		LeftTouching = self._leftTouching,
		RightTouching = self._rightTouching,
		AverageVelocity = self._averageVelocity,
		LastLaunchSpeed = self._lastLaunchSpeed,
	}
end

function GorillaTagMovement:Destroy()
	if self._destroyed then
		return
	end
	self._destroyed = true
	if self._renderConnection then
		self._renderConnection:Disconnect()
		self._renderConnection = nil
	end
	if self._physicsConnection then
		self._physicsConnection:Disconnect()
		self._physicsConnection = nil
	end
	if self._playerRemovingConnection then
		self._playerRemovingConnection:Disconnect()
		self._playerRemovingConnection = nil
	end
	self:_releaseCharacter()
	if self._folder then
		self._folder:Destroy()
		self._folder = nil
	end
	self._remoteFolder = nil
	self._balls = {}
	self._remoteBalls = {}
end

-- Character ownership -------------------------------------------------------

function GorillaTagMovement:_trackPart(instance)
	if not instance:IsA("BasePart") or self._savedCollisions[instance] ~= nil then
		return
	end
	self._savedCollisions[instance] = instance.CanCollide
	if instance.Name == "Head" and instance.Parent == self._character then
		self._head = instance
	end
end

function GorillaTagMovement:_enforceCollisions()
	local head = self._head
	for part in pairs(self._savedCollisions) do
		local wanted = part == head
		if part.CanCollide ~= wanted then
			part.CanCollide = wanted
		end
	end
end

-- Takes over a character: PlatformStand, Head-only collisions, and the
-- low-gravity force. Called once per character, not every frame.
function GorillaTagMovement:_claimCharacter(character, humanoid, root)
	self:_releaseCharacter()

	self._character = character
	self._humanoid = humanoid
	self._root = root
	self._savedHumanoidState = {
		WalkSpeed = humanoid.WalkSpeed,
		JumpPower = humanoid.JumpPower,
		JumpHeight = humanoid.JumpHeight,
		AutoRotate = humanoid.AutoRotate,
		PlatformStand = humanoid.PlatformStand,
	}

	local head = character:FindFirstChild("Head")
	self._head = (head and head:IsA("BasePart")) and head or nil
	for _, descendant in ipairs(character:GetDescendants()) do
		self:_trackPart(descendant)
	end
	table.insert(self._characterConnections, character.DescendantAdded:Connect(function(descendant)
		self:_trackPart(descendant)
		if descendant:IsA("BasePart") then
			self:_enforceCollisions()
		end
	end))
	table.insert(self._characterConnections, character.DescendantRemoving:Connect(function(descendant)
		self._savedCollisions[descendant] = nil
		if descendant == self._head then
			self._head = nil
		end
	end))

	local attachment = Instance.new("Attachment")
	attachment.Name = "QuestieGravityAttachment"
	attachment.Parent = root

	local force = Instance.new("VectorForce")
	force.Name = "QuestieGravityForce"
	force.Attachment0 = attachment
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.ApplyAtCenterOfMass = true
	force.Force = Vector3.zero
	force.Parent = root

	self._gravityAttachment = attachment
	self._gravityForce = force

	self:_resetTracking()
	self:_applyHumanoidOverrides()
	self:_enforceCollisions()
end

function GorillaTagMovement:_applyHumanoidOverrides()
	local humanoid = self._humanoid
	if not humanoid then
		return
	end
	if humanoid.WalkSpeed ~= 0 then
		humanoid.WalkSpeed = 0
	end
	if humanoid.JumpPower ~= 0 then
		humanoid.JumpPower = 0
	end
	if humanoid.JumpHeight ~= 0 then
		humanoid.JumpHeight = 0
	end
	if humanoid.AutoRotate then
		humanoid.AutoRotate = false
	end
	if not humanoid.PlatformStand then
		humanoid.PlatformStand = true
	end
end

function GorillaTagMovement:_releaseCharacter()
	for _, connection in ipairs(self._characterConnections) do
		connection:Disconnect()
	end
	self._characterConnections = {}

	if self._gravityForce then
		self._gravityForce:Destroy()
		self._gravityForce = nil
	end
	if self._gravityAttachment then
		self._gravityAttachment:Destroy()
		self._gravityAttachment = nil
	end

	for part, canCollide in pairs(self._savedCollisions) do
		if part.Parent and part.CanCollide ~= canCollide then
			part.CanCollide = canCollide
		end
	end
	self._savedCollisions = {}

	local humanoid = self._humanoid
	local root = self._root
	local saved = self._savedHumanoidState

	-- Stand the body back up around the camera pivot, so the camera does not
	-- jump and the character is not left tilted.
	if root and root.Parent and not root.Anchored then
		local pivot = root.CFrame:PointToWorldSpace(self._pivotOffset)
		root.CFrame = CFrame.new(pivot) * yawOnly(root.CFrame) * CFrame.new(-self._pivotOffset)
		root.AssemblyAngularVelocity = Vector3.zero
	end

	if humanoid and humanoid.Parent and saved then
		humanoid.WalkSpeed = saved.WalkSpeed
		humanoid.JumpPower = saved.JumpPower
		humanoid.JumpHeight = saved.JumpHeight
		humanoid.AutoRotate = saved.AutoRotate
		humanoid.PlatformStand = saved.PlatformStand
	end

	self._character = nil
	self._humanoid = nil
	self._root = nil
	self._head = nil
	self._savedHumanoidState = nil
end

-- Cancels part of Roblox gravity with an upward force. While a hand is braced
-- all of it is cancelled, so the body does not sag between frames.
function GorillaTagMovement:_updateGravity(root)
	local force = self._gravityForce
	if not force then
		return
	end
	local touching = self._leftTouching or self._rightTouching
	local gravity = touching and 0 or self._bodyGravity
	force.Force = Vector3.new(0, root.AssemblyMass * (Workspace.Gravity - gravity), 0)
end

-- Tracking state ------------------------------------------------------------

function GorillaTagMovement:_resetTracking()
	self._hasTracking = false
	self._lastHead = nil
	self._lastLeft = nil
	self._lastRight = nil
	self._lastPivot = nil
	self._leftTouching = false
	self._rightTouching = false
	self._wasLeftTouching = false
	self._wasRightTouching = false
	self._headBlockedAbove = false
	self._averageVelocity = Vector3.zero
	self._pendingLaunch = nil
	self._velocityHistory = table.create(self._velocityHistorySize, Vector3.zero)
	self._velocityIndex = 1
	self._lastLaunchSpeed = 0
end

function GorillaTagMovement:_resetVelocityHistory(pivot)
	self._velocityHistory = table.create(self._velocityHistorySize, Vector3.zero)
	self._velocityIndex = 1
	self._averageVelocity = Vector3.zero
	self._pendingLaunch = nil
	self._lastPivot = pivot
end

function GorillaTagMovement:_pivot(root)
	return root.CFrame:PointToWorldSpace(self._pivotOffset)
end

-- Hand visuals --------------------------------------------------------------

function GorillaTagMovement:_hideLocalBalls()
	for _, hand in ipairs(HANDS) do
		local ball = self._balls[hand]
		if ball then
			ball.Transparency = 1
		end
	end
end

function GorillaTagMovement:_updateLocalBalls(snapshot)
	for _, handName in ipairs(HANDS) do
		local hand = snapshot[handName]
		local ball = self._balls[handName]
		if ball then
			if hand and hand.Enabled and isFiniteVector3(hand.Position) then
				ball.CFrame = CFrame.new(hand.Position)
				ball.Transparency = 0
			else
				ball.Transparency = 1
			end
		end
	end
end

function GorillaTagMovement:_hideRemoteBalls()
	for _, entry in pairs(self._remoteBalls) do
		entry.Left.Transparency = 1
		entry.Right.Transparency = 1
	end
end

function GorillaTagMovement:_createRemoteBalls(player)
	local entry = {}
	for _, hand in ipairs(HANDS) do
		entry[hand] = createBall(self._remoteFolder, self._ballSize)
	end
	self._remoteBalls[player] = entry
	return entry
end

function GorillaTagMovement:_removeRemoteBalls(player)
	local entry = self._remoteBalls[player]
	if not entry then
		return
	end
	for _, ball in pairs(entry) do
		ball:Destroy()
	end
	self._remoteBalls[player] = nil
end

function GorillaTagMovement:_warnRemoteHandsUnavailable()
	if self._remoteWarningShown or not VRService.VREnabled then
		return
	end
	self._remoteWarningShown = true

	if Workspace.AuthorityMode == Enum.AuthorityMode.Server then
		warn(
			"[Questie] VRService.AvatarGestures is not supported with server authority, "
				.. "so other players cannot see this player's tracked hands."
		)
	else
		warn(
			"[Questie] VRService.AvatarGestures is off. Enable it in the place settings "
				.. "(not from a LocalScript) so other players can see tracked hands."
		)
	end
end

-- Draw each remote player's replicated hand parts. These are local parts
-- owned by this client; they are not sent back to the server.
function GorillaTagMovement:_updateRemoteBalls()
	if not self._showRemoteHands or not remoteHandTrackingAvailable() then
		if self._showRemoteHands and VRService.VREnabled then
			self:_warnRemoteHandsUnavailable()
		end
		self:_hideRemoteBalls()
		return
	end

	local localPlayer = Players.LocalPlayer
	local present = {}

	for _, player in ipairs(Players:GetPlayers()) do
		present[player] = true

		if player ~= localPlayer then
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local alive = character ~= nil and character.Parent ~= nil
				and (not humanoid or humanoid.Health > 0)

			local leftPosition, rightPosition
			if alive then
				leftPosition = getReplicatedHandPosition(character, "Left")
				rightPosition = getReplicatedHandPosition(character, "Right")
			end

			local entry = self._remoteBalls[player]
			if leftPosition or rightPosition then
				entry = entry or self:_createRemoteBalls(player)
				local positions = { Left = leftPosition, Right = rightPosition }
				for _, hand in ipairs(HANDS) do
					local position = positions[hand]
					if position and isFiniteVector3(position) then
						entry[hand].CFrame = CFrame.new(position)
						entry[hand].Transparency = 0
					else
						entry[hand].Transparency = 1
					end
				end
			elseif entry then
				entry.Left.Transparency = 1
				entry.Right.Transparency = 1
			end
		end
	end

	for player in pairs(self._remoteBalls) do
		if not present[player] then
			self:_removeRemoteBalls(player)
		end
	end
end

-- Collision sweeps ----------------------------------------------------------

-- A single sphere sweep. Roblox reports the surface point, so the sphere
-- centre at contact is position + normal * radius.
--
-- Unity's SphereCast takes a normalised direction plus a separate distance.
-- Roblox takes a vector whose length is the sweep distance, so the missing
-- shell of the smaller precision sphere is added to the vector here. Without
-- it, a sphere that starts just outside a surface can sweep straight past it.
function GorillaTagMovement:_collisionsSphereCast(startPosition, sphereRadius, movement, precision)
	if movement.Magnitude < 1e-7 then
		return false, nil, nil
	end

	local slack = sphereRadius * (1 - precision)
	local hit = Workspace:Spherecast(
		startPosition,
		sphereRadius * precision,
		movement.Unit * (movement.Magnitude + slack),
		self._rayParams
	)
	if hit then
		local finalPosition = hit.Position + hit.Normal * sphereRadius

		-- Check the path to the adjusted position with a smaller sphere. This
		-- catches corners that the first sweep can slide past.
		local innerDirection = finalPosition - startPosition
		if innerDirection.Magnitude < 1e-7 then
			return true, finalPosition, hit
		end

		local innerSlack = sphereRadius * (1 - precision * precision)
		local innerHit = Workspace:Spherecast(
			startPosition,
			sphereRadius * precision * precision,
			innerDirection.Unit * (innerDirection.Magnitude + innerSlack),
			self._rayParams
		)
		if innerHit then
			-- Player.cs uses the outer hit distance here, not the inner one.
			local maxDistance = math.max(0, hit.Distance - innerSlack)
			finalPosition = startPosition + innerDirection.Unit * maxDistance
			hit = innerHit
		else
			local ray = Workspace:Raycast(
				startPosition,
				innerDirection.Unit * (innerDirection.Magnitude + sphereRadius * precision * precision * 0.999),
				self._rayParams
			)
			if ray then
				return true, startPosition, ray
			end
		end

		return true, finalPosition, hit
	end

	-- Anti-clipping check: a thin wall can be missed by the sphere sweep.
	local ray = Workspace:Raycast(
		startPosition,
		movement.Unit * (movement.Magnitude + sphereRadius * precision * 0.999),
		self._rayParams
	)
	if ray then
		return true, startPosition, ray
	end

	return false, nil, nil
end

-- The iterative cast from Player.cs. It first sweeps to the surface, then
-- slides a small amount along the surface plane. This is what lets two braced
-- hands slide instead of locking the body in place.
function GorillaTagMovement:_iterativeCollisionSphereCast(startPosition, sphereRadius, movement, precision, singleHand)
	if movement.Magnitude < 1e-7 then
		return false, nil, nil
	end

	local didHit, firstPosition, hit =
		self:_collisionsSphereCast(startPosition, sphereRadius * precision, movement, precision)

	if didHit then
		local slipPercentage = readSlipAttribute(hit.Instance)
		if slipPercentage == nil then
			slipPercentage = singleHand and self._singleHandSlideFactor or self._slideFactor
		end

		local projected = projectOnPlane(startPosition + movement - firstPosition, hit.Normal) * slipPercentage

		local secondDidHit, secondPosition, secondResult =
			self:_collisionsSphereCast(firstPosition, sphereRadius, projected, precision * precision)
		if secondDidHit then
			return true, secondPosition, secondResult
		end

		local retryStart = firstPosition + projected
		local thirdDidHit, thirdPosition, thirdResult = self:_collisionsSphereCast(
			retryStart,
			sphereRadius,
			startPosition + movement - retryStart,
			precision * precision * precision
		)
		if thirdDidHit then
			return true, thirdPosition, thirdResult
		end

		return true, firstPosition, hit
	end

	-- The first sweep can fail when the sphere starts already touching a
	-- surface. Retry with a smaller sphere and a slightly longer sweep.
	local retryDidHit, _, retryResult = self:_collisionsSphereCast(
		startPosition,
		sphereRadius * precision * 0.66,
		movement.Unit * (movement.Magnitude + sphereRadius * precision * 0.34),
		precision * 0.66
	)
	if retryDidHit then
		return true, startPosition, retryResult
	end

	return false, nil, nil
end

-- Position helpers ----------------------------------------------------------

function GorillaTagMovement:_trackedPositions(snapshot)
	local head = snapshot.Head
	if not head or not head.Enabled or not isFiniteVector3(head.Position) then
		return nil
	end

	local function clampToArm(hand)
		if not hand or not hand.Enabled or not isFiniteVector3(hand.Position) then
			return nil
		end
		local offset = hand.Position - head.Position
		local distance = offset.Magnitude
		if distance > self._maxArmLength and distance > 1e-4 then
			return head.Position + offset.Unit * self._maxArmLength
		end
		return hand.Position
	end

	return head.Position, clampToArm(snapshot.Left), clampToArm(snapshot.Right), head.CFrame
end

function GorillaTagMovement:_castHandInitial(handPosition, follower, wasTouching, dt)
	local gravityStep = Vector3.new(0, -2 * self._handGravity * dt * dt, 0)
	local movement = handPosition - follower + gravityStep
	if movement.Magnitude < 1e-7 then
		return false, Vector3.zero
	end

	local didHit, finalPosition =
		self:_iterativeCollisionSphereCast(follower, self._handRadius, movement, self._precision, true)
	if not didHit then
		return false, Vector3.zero
	end

	if wasTouching then
		return true, follower - handPosition
	end
	return true, finalPosition - handPosition
end

function GorillaTagMovement:_updateHandFollower(handPosition, follower, singleHand)
	local didHit, finalPosition = self:_iterativeCollisionSphereCast(
		follower,
		self._handRadius,
		handPosition - follower,
		self._precision,
		singleHand
	)
	if didHit then
		return true, finalPosition
	end
	return false, handPosition
end

function GorillaTagMovement:_shouldUnstick(handPosition, follower, headPosition)
	if (handPosition - follower).Magnitude <= self._unstickDistance then
		return false
	end

	local direction = handPosition - headPosition
	local maxDistance = direction.Magnitude - self._handRadius
	if maxDistance < 1e-4 then
		return true
	end

	local hit = Workspace:Spherecast(
		headPosition,
		self._handRadius * self._precision,
		direction.Unit * maxDistance,
		self._rayParams
	)
	return hit == nil
end

-- Moves the body by `movement` and turns it to the headset orientation. The
-- rotation is applied around the camera pivot (the neck), so the camera and
-- the Head collider stay put while the body swings around them.
function GorillaTagMovement:_moveRoot(root, movement, headCFrame)
	local offset = self._pivotOffset
	local pivot = root.CFrame:PointToWorldSpace(offset) + movement

	local rotation = root.CFrame.Rotation
	if self._orientBody and isValidRotation(headCFrame) then
		rotation = headCFrame.Rotation
	end

	root.CFrame = CFrame.new(pivot) * rotation * CFrame.new(-offset)
	-- The original Rigidbody has every rotation axis frozen. The root is
	-- placed explicitly every frame, so physics must not spin it.
	root.AssemblyAngularVelocity = Vector3.zero
end

-- With only the Head colliding, nothing holds the body up off the floor. This
-- probe keeps the camera pivot at normal standing height above walkable
-- surfaces. It works in world space from the pivot, so it is unaffected by
-- how far the body is tilted.
function GorillaTagMovement:_applyGroundSupport(humanoid, root, dt)
	if not self._groundSupport or dt <= 0 or self._headBlockedAbove then
		return
	end

	local velocity = root.AssemblyLinearVelocity
	if velocity.Y > 1e-4 then
		return
	end

	local hipHeight = math.max(0, tonumber(humanoid.HipHeight) or 0)
	local legHeight = hipHeight
	if humanoid.RigType == Enum.HumanoidRigType.R6 then
		-- R6 HipHeight does not include the legs.
		local leg = humanoid.Parent and humanoid.Parent:FindFirstChild("Left Leg")
		legHeight = (leg and leg:IsA("BasePart") and leg.Size.Y or 2) + hipHeight
	end
	local standHeight = legHeight + root.Size.Y * 0.5 + self._pivotOffset.Y

	local pivot = self:_pivot(root)
	local nextY = pivot.Y + velocity.Y * dt
	local reach = standHeight + math.max(0, pivot.Y - nextY) + 0.5

	local hit = Workspace:Raycast(pivot, Vector3.new(0, -reach, 0), self._rayParams)
	if not hit or hit.Normal.Y < 0.5 then
		return
	end

	local targetY = hit.Position.Y + standHeight
	if nextY > targetY then
		return
	end

	-- A braced hand owns the body. The probe may still lift it out of the
	-- floor, but never pulls it down, or slow pushes get undone.
	local offset = targetY - pivot.Y
	if (self._leftTouching or self._rightTouching) and offset <= 0 then
		return
	end

	if math.abs(offset) > 1e-4 then
		root.CFrame += Vector3.new(0, offset, 0)
		-- The support correction is not body movement; keep it out of the
		-- launch history and the head follower.
		if self._lastPivot then
			self._lastPivot = self:_pivot(root)
		end
		if self._lastHead then
			self._lastHead += Vector3.new(0, offset, 0)
		end
	end

	-- The body has no floor contact of its own, so apply friction here to
	-- stop it sliding after a landing.
	local keep = math.exp(-self._groundFriction * dt)
	root.AssemblyLinearVelocity = Vector3.new(velocity.X * keep, 0, velocity.Z * keep)
end

function GorillaTagMovement:_storeVelocities(root, dt)
	local pivot = self:_pivot(root)
	if not self._lastPivot then
		self._lastPivot = pivot
		return
	end

	local currentVelocity = (pivot - self._lastPivot) / dt
	local oldestVelocity = self._velocityHistory[self._velocityIndex]
	self._averageVelocity += (currentVelocity - oldestVelocity) / self._velocityHistorySize
	self._velocityHistory[self._velocityIndex] = currentVelocity
	self._velocityIndex = (self._velocityIndex % self._velocityHistorySize) + 1
	self._lastPivot = pivot
end

-- Frame update --------------------------------------------------------------

function GorillaTagMovement:_beginTracking(headPosition, leftPosition, rightPosition, root)
	self._lastHead = headPosition
	self._lastLeft = leftPosition
	self._lastRight = rightPosition
	self._lastPivot = self:_pivot(root)
	self._hasTracking = true
end

function GorillaTagMovement:_step(headPosition, leftPosition, rightPosition, headCFrame, root, dt)
	-- First frame after enabling or respawning: remember where everything is,
	-- but do not move the body from stale deltas. Still orient it.
	if not self._hasTracking then
		self:_moveRoot(root, Vector3.zero, headCFrame)
		self:_beginTracking(headPosition, leftPosition, rightPosition, root)
		return
	end

	-- A teleport or respawn would otherwise become a huge hand sweep.
	if (headPosition - self._lastHead).Magnitude > self._maxTeleportDistance then
		self:_resetTracking()
		self:_moveRoot(root, Vector3.zero, headCFrame)
		self:_beginTracking(headPosition, leftPosition, rightPosition, root)
		return
	end

	local pivotNow = self:_pivot(root)
	if (pivotNow - self._lastPivot).Magnitude > self._maxTeleportDistance * 2 then
		self:_resetVelocityHistory(pivotNow)
	end

	local leftTracked = leftPosition ~= nil
	local rightTracked = rightPosition ~= nil

	if leftTracked and (not self._lastLeft or (leftPosition - self._lastLeft).Magnitude > self._maxHandTravel) then
		leftTracked = false
	end
	if not leftTracked then
		self._lastLeft = leftPosition
		self._wasLeftTouching = false
	end

	if rightTracked and (not self._lastRight or (rightPosition - self._lastRight).Magnitude > self._maxHandTravel) then
		rightTracked = false
	end
	if not rightTracked then
		self._lastRight = rightPosition
		self._wasRightTouching = false
	end

	local leftColliding, leftFirst = false, Vector3.zero
	if leftTracked then
		leftColliding, leftFirst = self:_castHandInitial(leftPosition, self._lastLeft, self._wasLeftTouching, dt)
	end

	local rightColliding, rightFirst = false, Vector3.zero
	if rightTracked then
		rightColliding, rightFirst = self:_castHandInitial(rightPosition, self._lastRight, self._wasRightTouching, dt)
	end

	-- Two touching hands share the movement; a single hand moves the body by
	-- its full delta.
	local bodyMovement
	if (leftColliding or self._wasLeftTouching) and (rightColliding or self._wasRightTouching) then
		bodyMovement = (leftFirst + rightFirst) * 0.5
	else
		bodyMovement = leftFirst + rightFirst
	end

	-- Keep the camera out of geometry. The cast starts at the previous safe
	-- head position and includes both the physical head delta and the
	-- hand-driven body delta. On a hit, the body is moved so the tracked head
	-- lands at the clamped point.
	self._headBlockedAbove = false
	local headMovement = headPosition - self._lastHead + bodyMovement
	local headHit, headFinal, headResult = self:_iterativeCollisionSphereCast(
		self._lastHead,
		self._headRadius,
		headMovement,
		self._precision,
		false
	)
	if headHit then
		bodyMovement = headFinal - headPosition

		-- Last-resort anti-clip ray from the previous head position.
		local check = headPosition - self._lastHead + bodyMovement
		if check.Magnitude > 1e-4 then
			local ray = Workspace:Raycast(
				self._lastHead,
				check.Unit * (check.Magnitude + self._headRadius * self._precision * 0.999),
				self._rayParams
			)
			if ray then
				bodyMovement = self._lastHead - headPosition
				headResult = ray
			end
		end

		if headResult and headResult.Normal.Y < -0.5 then
			self._headBlockedAbove = true
		end
	end

	self:_moveRoot(root, bodyMovement, headCFrame)

	-- The VR tracking space moves with the character, so the head and hands
	-- have moved by the same offset in world space. Apply it before storing
	-- the next follower positions.
	local movedHead = headPosition + bodyMovement
	local movedLeft = leftPosition and (leftPosition + bodyMovement)
	local movedRight = rightPosition and (rightPosition + bodyMovement)
	self._lastHead = movedHead

	if not leftTracked then
		self._lastLeft = movedLeft
	end
	if not rightTracked then
		self._lastRight = movedRight
	end

	-- Final follower positions use the actual hand movement, without the
	-- gravity step. This is the position that "sticks" until release.
	if leftTracked then
		local bothTouching = (leftColliding or self._wasLeftTouching) and (rightColliding or self._wasRightTouching)
		local hit, follower = self:_updateHandFollower(movedLeft, self._lastLeft, not bothTouching)
		self._lastLeft = follower
		leftColliding = hit
	end

	if rightTracked then
		local bothTouching = (leftColliding or self._wasLeftTouching) and (rightColliding or self._wasRightTouching)
		local hit, follower = self:_updateHandFollower(movedRight, self._lastRight, not bothTouching)
		self._lastRight = follower
		rightColliding = hit
	end

	self:_storeVelocities(root, dt)

	-- Compute the launch from the gripping frames, then hold the body still
	-- for the final contact state.
	local contactBeforeUnstick = leftColliding or rightColliding
	local wasTouching = self._wasLeftTouching or self._wasRightTouching
	if contactBeforeUnstick then
		local average = self._averageVelocity
		local magnitude = average.Magnitude
		if magnitude > self._velocityLimit then
			if magnitude * self._jumpMultiplier > self._maxJumpSpeed then
				self._pendingLaunch = average.Unit * self._maxJumpSpeed
				self._lastLaunchSpeed = self._maxJumpSpeed
			else
				self._pendingLaunch = average * self._jumpMultiplier
				self._lastLaunchSpeed = magnitude * self._jumpMultiplier
			end
		else
			self._pendingLaunch = nil
		end
	end

	-- A hand dragged too far from its stuck point is released when the arm
	-- has a clear path back to the head.
	if leftColliding and self:_shouldUnstick(movedLeft, self._lastLeft, movedHead) then
		self._lastLeft = movedLeft
		leftColliding = false
	end
	if rightColliding and self:_shouldUnstick(movedRight, self._lastRight, movedHead) then
		self._lastRight = movedRight
		rightColliding = false
	end

	local touching = leftColliding or rightColliding
	if touching then
		root.AssemblyLinearVelocity = Vector3.zero
	elseif contactBeforeUnstick or wasTouching then
		if self._pendingLaunch then
			root.AssemblyLinearVelocity = self._pendingLaunch
		end
		self._pendingLaunch = nil
	else
		self._pendingLaunch = nil
	end

	self._leftTouching = leftColliding
	self._rightTouching = rightColliding
	self._wasLeftTouching = leftColliding
	self._wasRightTouching = rightColliding

	if self._debug then
		print(string.format(
			"[Questie] GT left=%s right=%s avg=%.2f launch=%.2f",
			tostring(leftColliding),
			tostring(rightColliding),
			self._averageVelocity.Magnitude,
			self._lastLaunchSpeed
		))
	end
end

function GorillaTagMovement:_deactivate()
	if self._character then
		self:_releaseCharacter()
	end
	if self._hasTracking then
		self:_resetTracking()
	end
end

function GorillaTagMovement:_update(dt)
	if self._destroyed then
		return
	end

	-- Remote hand markers are cosmetic and do not depend on the local player
	-- having movement enabled. They only appear in VR.
	if VRService.VREnabled == true then
		self:_updateRemoteBalls()
	else
		self:_hideRemoteBalls()
	end

	if not self._enabled or VRService.VREnabled ~= true then
		self:_deactivate()
		self:_hideLocalBalls()
		return
	end

	local snapshot = self._menu:GetInputs()
	self:_updateLocalBalls(snapshot)

	local character, humanoid, root = resolveCharacter(Players.LocalPlayer)
	if not character or root.Anchored or humanoid.Sit then
		self:_deactivate()
		return
	end

	if character ~= self._character or humanoid ~= self._humanoid or root ~= self._root then
		self:_claimCharacter(character, humanoid, root)
	end

	if dt <= 0 then
		return
	end
	dt = math.clamp(dt, 1 / 240, 0.1)

	self:_applyHumanoidOverrides()
	self._pivotOffset = cameraPivotOffset(humanoid, root)
	self._rayParams.FilterDescendantsInstances = { character, self._folder }

	local headPosition, leftPosition, rightPosition, headCFrame = self:_trackedPositions(snapshot)
	if headPosition then
		self:_step(headPosition, leftPosition, rightPosition, headCFrame, root, dt)
	elseif self._hasTracking then
		self:_resetTracking()
	end

	self:_updateGravity(root)
	self:_applyGroundSupport(humanoid, root, dt)
end

return GorillaTagMovement
