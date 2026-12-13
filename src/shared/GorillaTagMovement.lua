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
	- While touching, the character's velocity is cleared. On release, a short
	  history of body velocity is averaged and converted into a launch, capped
	  by maxJumpSpeed.
	- A head sphere cast prevents the body movement from pushing the head
	  through geometry.
	- A hand that is pulled too far from its follower is unstuck if the line
	  back to the head is clear.
	- Surfaces can set a "GorillaSlip" attribute (0..1) to change how much a
	  braced hand slides. The default is 0.03 when both hands are touching and
	  0.001 for a single hand.
	- The HumanoidRootPart collider is disabled while movement is active and
	  its previous CanCollide value is restored when movement stops.

	Unity units are metres. Roblox uses studs, so the port exposes a Scale
	option (default 3 studs per metre) that converts the original constants.
	Every converted value can also be overridden directly in studs.

	Multiplayer visibility
	---------------------
	Roblox replicates the local character's physics, so the body movement and
	falling are already visible to other players. Client-created parts are not
	replicated, though, so the local neon balls cannot be sent to other clients
	directly.

	The serverless way to show tracked hands is VRService.AvatarGestures. It
	must be enabled in the place settings (it cannot be enabled from this
	LocalScript). Roblox then gives the VR client network ownership of the
	parts that track its head and hands, so their movement replicates. This
	module draws its own white neon balls on the replicated LeftHand/RightHand
	parts (or R6 arms) of other players. Every client that runs this module
	will therefore see the hand markers.

	Roblox does not expose another player's VR status to clients, so these
	cosmetic markers follow the hand parts of every remote avatar. Only a VR
	player's hands move independently of the normal avatar animation.

	Usage:
		local GorillaTagMovement = require(ReplicatedStorage.Shared.GorillaTagMovement)
		local movement = GorillaTagMovement.new(Menu)

		Settings:AddToggle({
			Label = "Gorilla Tag Movement",
			Callback = function(value)
				movement:SetEnabled(value)
			end,
		})

	The module requires a Questie menu so it can use the same head-scaled hand
	CFrames as the menu pointer. Local movement and local balls stay inactive
	outside VR. Remote hand markers are cosmetic and require
	VRService.AvatarGestures to be enabled in the place. They are on by default;
	use SetRemoteHandsEnabled(false) to hide them.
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
}

local DEFAULTS = {
	Scale = 3,
	BallSize = 0.3,
}

local SLIP_ATTRIBUTES = { "GorillaSlip", "SlipPercentage", "GorillaTagSlip" }

local GorillaTagMovement = {}
GorillaTagMovement.__index = GorillaTagMovement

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
	ball.LeftSurface = Enum.SurfaceType.Smooth
	ball.RightSurface = Enum.SurfaceType.Smooth
	ball.FrontSurface = Enum.SurfaceType.Smooth
	ball.BackSurface = Enum.SurfaceType.Smooth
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
	return value
		and value.X == value.X and value.Y == value.Y and value.Z == value.Z
		and math.abs(value.X) < 1e6
		and math.abs(value.Y) < 1e6
		and math.abs(value.Z) < 1e6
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

local function flatHeadYaw(headCFrame)
	if not headCFrame then
		return nil
	end
	local look = headCFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-4 then
		return nil
	end
	return math.atan2(-flat.X, -flat.Z)
end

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
	self._scale = scale

	local ballSize = optionNumber(options, "BallSize", DEFAULTS.BallSize, 0.1, 1.2)
	self._ballSize = ballSize

	self._velocityHistorySize = math.floor(
		optionNumber(options, "VelocityHistorySize", GORILLA.VelocityHistorySize, 2, 64)
	)
	self._maxArmLength = optionNumber(
		options,
		"MaxArmLength",
		GORILLA.MaxArmLength * scale,
		0.5,
		100
	)
	self._unstickDistance = optionNumber(
		options,
		"UnstickDistance",
		GORILLA.UnstickDistance * scale,
		0.1,
		100
	)
	self._velocityLimit = optionNumber(
		options,
		"VelocityLimit",
		GORILLA.VelocityLimit * scale,
		0,
		1000
	)
	self._maxJumpSpeed = optionNumber(
		options,
		"MaxJumpSpeed",
		tonumber(options.MaxSpeed) or GORILLA.MaxJumpSpeed * scale,
		1,
		2000
	)
	self._jumpMultiplier = optionNumber(
		options,
		"JumpMultiplier",
		GORILLA.JumpMultiplier,
		0.1,
		10
	)
	self._handRadius = optionNumber(
		options,
		"HandRadius",
		GORILLA.HandRadius * scale,
		0.01,
		2
	)
	self._headRadius = optionNumber(
		options,
		"HeadRadius",
		GORILLA.HeadRadius * scale,
		0.05,
		5
	)
	self._slideFactor = optionNumber(
		options,
		"SlideFactor",
		GORILLA.SlideFactor,
		0,
		1
	)
	self._singleHandSlideFactor = optionNumber(
		options,
		"SingleHandSlideFactor",
		GORILLA.SingleHandSlideFactor,
		0,
		1
	)
	self._precision = optionNumber(
		options,
		"Precision",
		GORILLA.Precision,
		0.5,
		0.9999
	)
	self._handGravity = optionNumber(
		options,
		"HandGravity",
		GORILLA.HandGravity * scale,
		0,
		1000
	)
	self._orientBody = options.OrientBody ~= false
	self._disableRootCollision = options.DisableRootCollision ~= false
	self._collisionRoot = nil
	self._savedRootCanCollide = nil
	self._maxHandTravel = math.max(2, self._maxArmLength * 1.5)
	self._maxTeleportDistance = math.max(20, self._maxArmLength * 6)

	self._previous = {}
	self._suppressedHumanoid = nil
	self._savedHumanoidState = nil
	self._humanoid = nil
	self._root = nil

	self._velocityHistory = {}
	self._velocityIndex = 1
	self._averageVelocity = Vector3.zero
	self._lastRootPosition = nil
	self._lastHead = nil
	self._lastLeft = nil
	self._lastRight = nil
	self._leftTouching = false
	self._rightTouching = false
	self._wasLeftTouching = false
	self._wasRightTouching = false
	self._hasTracking = false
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

	self._connection = RunService.RenderStepped:Connect(function(dt)
		local ok, err = pcall(function()
			self:_update(dt)
		end)
		if not ok then
			warn("[Questie] GorillaTagMovement update error: " .. tostring(err))
		end
	end)

	self:_resetTracking()
	self:SetEnabled(options.Enabled == true)
	return self
end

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
		self:_restoreHumanoidState()
		self:_resetTracking()
		self._humanoid = nil
		self._root = nil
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

-- Returns a small snapshot for debugging or for game code that wants to react
-- to hand contact.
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
	if self._connection then
		self._connection:Disconnect()
		self._connection = nil
	end
	if self._playerRemovingConnection then
		self._playerRemovingConnection:Disconnect()
		self._playerRemovingConnection = nil
	end
	self:_restoreHumanoidState()
	if self._folder then
		self._folder:Destroy()
		self._folder = nil
	end
	self._remoteFolder = nil
	self._balls = {}
	self._remoteBalls = {}
end

-- Humanoid state -----------------------------------------------------------

-- The original moves a Rigidbody directly. Roblox characters are driven by a
-- Humanoid, so the Humanoid is put into PlatformStand while this module owns
-- the root part. Walking, jumping and auto-rotation are disabled and restored
-- when movement is switched off.
function GorillaTagMovement:_restoreRootCollision()
	local root = self._collisionRoot
	local saved = self._savedRootCanCollide
	self._collisionRoot = nil
	self._savedRootCanCollide = nil
	if root and root.Parent and saved ~= nil then
		root.CanCollide = saved
	end
end

function GorillaTagMovement:_restoreHumanoidState()
	self:_restoreRootCollision()

	local humanoid = self._suppressedHumanoid
	local saved = self._savedHumanoidState
	self._suppressedHumanoid = nil
	self._savedHumanoidState = nil
	if humanoid and humanoid.Parent and saved then
		humanoid.WalkSpeed = saved.WalkSpeed
		humanoid.JumpPower = saved.JumpPower
		humanoid.JumpHeight = saved.JumpHeight
		humanoid.AutoRotate = saved.AutoRotate
		humanoid.PlatformStand = saved.PlatformStand
	end
end

function GorillaTagMovement:_suppressHumanoid(humanoid, root)
	if self._suppressedHumanoid ~= humanoid then
		self:_restoreHumanoidState()
		self._suppressedHumanoid = humanoid
		self._savedHumanoidState = {
			WalkSpeed = humanoid.WalkSpeed,
			JumpPower = humanoid.JumpPower,
			JumpHeight = humanoid.JumpHeight,
			AutoRotate = humanoid.AutoRotate,
			PlatformStand = humanoid.PlatformStand,
		}
	end
	humanoid.WalkSpeed = 0
	humanoid.JumpPower = 0
	humanoid.JumpHeight = 0
	humanoid.AutoRotate = false
	humanoid.PlatformStand = true

	-- The root collider would otherwise fight the hand-driven movement and
	-- catch on ledges the hands are sliding over. Player.cs moves a Rigidbody
	-- with its own capsule, so the Roblox root is taken out of collision here.
	if self._disableRootCollision and root then
		if self._collisionRoot ~= root then
			self:_restoreRootCollision()
			self._collisionRoot = root
			self._savedRootCanCollide = root.CanCollide
		end
		root.CanCollide = false
	end
end

function GorillaTagMovement:_resetTracking()
	self._hasTracking = false
	self._lastHead = nil
	self._lastLeft = nil
	self._lastRight = nil
	self._lastRootPosition = nil
	self._leftTouching = false
	self._rightTouching = false
	self._wasLeftTouching = false
	self._wasRightTouching = false
	self._averageVelocity = Vector3.zero
	self._velocityHistory = table.create(self._velocityHistorySize, Vector3.zero)
	self._velocityIndex = 1
	self._lastLaunchSpeed = 0
end

function GorillaTagMovement:_resetVelocityHistory(rootPosition)
	self._velocityHistory = table.create(self._velocityHistorySize, Vector3.zero)
	self._velocityIndex = 1
	self._averageVelocity = Vector3.zero
	self._lastRootPosition = rootPosition
end

-- Hand visuals ------------------------------------------------------------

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

-- Draw each remote player's replicated hand parts. These are normal local
-- parts owned by this client; they are not sent back to the server.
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

			local leftPosition = nil
			local rightPosition = nil
			if alive then
				leftPosition = getReplicatedHandPosition(character, "Left")
				rightPosition = getReplicatedHandPosition(character, "Right")
			end

			local entry = self._remoteBalls[player]
			if leftPosition or rightPosition then
				entry = entry or self:_createRemoteBalls(player)

				if leftPosition and isFiniteVector3(leftPosition) then
					entry.Left.CFrame = CFrame.new(leftPosition)
					entry.Left.Transparency = 0
				else
					entry.Left.Transparency = 1
				end

				if rightPosition and isFiniteVector3(rightPosition) then
					entry.Right.CFrame = CFrame.new(rightPosition)
					entry.Right.Transparency = 0
				else
					entry.Right.Transparency = 1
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

-- Collision sweeps --------------------------------------------------------

-- A single sphere sweep. Roblox reports the surface point, so the sphere
-- centre at contact is position + normal * radius.
--
-- Unity's SphereCast takes a direction that is normalised internally plus a
-- separate maximum distance. Roblox takes a vector whose length is the sweep
-- distance, so the missing shell of the smaller precision sphere is added to
-- the vector here. Without it, a sphere that starts just outside a surface can
-- sweep straight past it.
function GorillaTagMovement:_collisionsSphereCast(startPosition, sphereRadius, movement, precision)
	if movement.Magnitude < 1e-7 then
		return false, nil, nil
	end

	local slack = sphereRadius * (1 - precision)
	local initialSweep = movement.Unit * (movement.Magnitude + slack)
	local hit = Workspace:Spherecast(
		startPosition,
		sphereRadius * precision,
		initialSweep,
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

	local didHit, endPosition, hit = self:_collisionsSphereCast(
		startPosition,
		sphereRadius * precision,
		movement,
		precision
	)

	if didHit then
		local firstPosition = endPosition
		local slipPercentage = readSlipAttribute(hit.Instance)
		if slipPercentage == nil then
			slipPercentage = singleHand and self._singleHandSlideFactor or self._slideFactor
		end

		local projected = projectOnPlane(
			startPosition + movement - firstPosition,
			hit.Normal
		) * slipPercentage

		local secondDidHit, secondPosition, secondResult = self:_collisionsSphereCast(
			firstPosition,
			sphereRadius,
			projected,
			precision * precision
		)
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
	local retryMovement = movement.Unit * (movement.Magnitude + sphereRadius * precision * 0.34)
	local retryDidHit, _, retryResult = self:_collisionsSphereCast(
		startPosition,
		sphereRadius * precision * 0.66,
		retryMovement,
		precision * 0.66
	)
	if retryDidHit then
		return true, startPosition, retryResult
	end

	return false, nil, nil
end

-- Position helpers --------------------------------------------------------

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
		return false, Vector3.zero, follower
	end

	local didHit, finalPosition = self:_iterativeCollisionSphereCast(
		follower,
		self._handRadius,
		movement,
		self._precision,
		true
	)
	if not didHit then
		return false, Vector3.zero, follower
	end

	local firstIteration
	if wasTouching then
		firstIteration = follower - handPosition
	else
		firstIteration = finalPosition - handPosition
	end
	return true, firstIteration, finalPosition
end

function GorillaTagMovement:_updateHandFollower(handPosition, follower, singleHand)
	local movement = handPosition - follower
	local didHit, finalPosition = self:_iterativeCollisionSphereCast(
		follower,
		self._handRadius,
		movement,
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
	local distance = direction.Magnitude
	if distance < 1e-4 then
		return true
	end

	local maxDistance = distance - self._handRadius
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

function GorillaTagMovement:_moveRoot(root, movement, headCFrame)
	if self._orientBody then
		local yaw = flatHeadYaw(headCFrame)
		if yaw then
			root.CFrame = CFrame.new(root.Position + movement) * CFrame.Angles(0, yaw, 0)
			return
		end
	end
	root.CFrame = root.CFrame + movement
end

function GorillaTagMovement:_storeVelocities(root, dt)
	if not self._lastRootPosition then
		self._lastRootPosition = root.Position
		return
	end

	local currentVelocity = (root.Position - self._lastRootPosition) / dt
	local oldestVelocity = self._velocityHistory[self._velocityIndex]
	self._averageVelocity += (currentVelocity - oldestVelocity) / self._velocityHistorySize
	self._velocityHistory[self._velocityIndex] = currentVelocity
	self._velocityIndex = (self._velocityIndex % self._velocityHistorySize) + 1
	self._lastRootPosition = root.Position
end

-- Frame update ------------------------------------------------------------

function GorillaTagMovement:_step(headPosition, leftPosition, rightPosition, headCFrame, root, dt)
	-- First frame after enabling or respawning: remember where everything is,
	-- but do not move the body from stale deltas.
	if not self._hasTracking then
		self._lastHead = headPosition
		self._lastLeft = leftPosition
		self._lastRight = rightPosition
		self._lastRootPosition = root.Position
		self._hasTracking = true
		return
	end

	-- A teleport or respawn would otherwise become a huge hand sweep.
	if (headPosition - self._lastHead).Magnitude > self._maxTeleportDistance then
		self:_resetTracking()
		self._lastHead = headPosition
		self._lastLeft = leftPosition
		self._lastRight = rightPosition
		self._lastRootPosition = root.Position
		self._hasTracking = true
		return
	end

	if (root.Position - self._lastRootPosition).Magnitude > self._maxTeleportDistance * 2 then
		self:_resetVelocityHistory(root.Position)
	end

	local leftTracked = leftPosition ~= nil
	local rightTracked = rightPosition ~= nil

	if leftTracked and not self._lastLeft then
		self._lastLeft = leftPosition
		leftTracked = false
	elseif leftTracked and (leftPosition - self._lastLeft).Magnitude > self._maxHandTravel then
		self._lastLeft = leftPosition
		leftTracked = false
	end
	if not leftTracked then
		self._lastLeft = leftPosition
		self._wasLeftTouching = false
	end

	if rightTracked and not self._lastRight then
		self._lastRight = rightPosition
		rightTracked = false
	elseif rightTracked and (rightPosition - self._lastRight).Magnitude > self._maxHandTravel then
		self._lastRight = rightPosition
		rightTracked = false
	end
	if not rightTracked then
		self._lastRight = rightPosition
		self._wasRightTouching = false
	end

	local leftColliding = false
	local leftFirst = Vector3.zero
	if leftTracked then
		leftColliding, leftFirst = self:_castHandInitial(
			leftPosition,
			self._lastLeft,
			self._wasLeftTouching,
			dt
		)
	end

	local rightColliding = false
	local rightFirst = Vector3.zero
	if rightTracked then
		rightColliding, rightFirst = self:_castHandInitial(
			rightPosition,
			self._lastRight,
			self._wasRightTouching,
			dt
		)
	end

	-- Two touching hands share the movement; a single hand moves the body by
	-- its full delta. This is the grab/brace behavior from Player.cs.
	local bodyMovement
	if (leftColliding or self._wasLeftTouching) and (rightColliding or self._wasRightTouching) then
		bodyMovement = (leftFirst + rightFirst) * 0.5
	else
		bodyMovement = leftFirst + rightFirst
	end

	-- Keep the head out of geometry. If the head would move into a surface,
	-- clamp the body movement to the head's safe movement.
	local headMovement = headPosition - self._lastHead + bodyMovement
	local headHit, headFinal = self:_iterativeCollisionSphereCast(
		self._lastHead,
		self._headRadius,
		headMovement,
		self._precision,
		false
	)
	if headHit then
		bodyMovement = headFinal - self._lastHead

		-- Last-resort anti-clip ray from the previous head position.
		local check = headPosition - self._lastHead + bodyMovement
		if check.Magnitude > 1e-4 then
			local ray = Workspace:Raycast(
				self._lastHead,
				check.Unit * (check.Magnitude + self._headRadius * self._precision * 0.999),
				self._rayParams
			)
			if ray then
				-- Keep the head exactly where it was, like Player.cs.
				bodyMovement = self._lastHead - headPosition
			end
		end
	end

	if bodyMovement.Magnitude > 1e-7 then
		if leftColliding or rightColliding then
			root.AssemblyLinearVelocity = Vector3.zero
		end
		self:_moveRoot(root, bodyMovement, headCFrame)
	else
		if leftColliding or rightColliding then
			root.AssemblyLinearVelocity = Vector3.zero
		end
		-- Still keep the body upright and facing the head while airborne.
		self:_moveRoot(root, Vector3.zero, headCFrame)
	end

	-- The original Rigidbody has all rotation axes frozen. Clearing angular
	-- velocity after the yaw correction reproduces that and stops the avatar
	-- from tumbling when a hand glances off a surface.
	root.AssemblyAngularVelocity = Vector3.zero

	-- The VR tracking space moves with the character. Once the root has moved,
	-- the head and hands have moved by the same offset in world space. The
	-- original C# gets this for free because the XR rig is a child of the
	-- moved transform; Roblox snapshots are world-space, so apply the offset
	-- explicitly before storing the next follower positions.
	local movedHead = headPosition + bodyMovement
	local movedLeft = leftPosition and (leftPosition + bodyMovement)
	local movedRight = rightPosition and (rightPosition + bodyMovement)
	self._lastHead = movedHead

	-- A hand that was skipped this frame (first sample or tracking jump) still
	-- moves with the character, so keep its follower in sync with the offset.
	if not leftTracked and movedLeft then
		self._lastLeft = movedLeft
	end
	if not rightTracked and movedRight then
		self._lastRight = movedRight
	end

	-- Final follower positions use the actual hand movement, without the
	-- gravity step. This is the position that "sticks" until release.
	--
	-- Player.cs evaluates the single-hand slip flag separately for each hand,
	-- so the right hand already sees a left collision found by its final cast.
	if leftTracked then
		local bothTouching = (leftColliding or self._wasLeftTouching)
			and (rightColliding or self._wasRightTouching)
		local hit, follower = self:_updateHandFollower(
			movedLeft,
			self._lastLeft,
			not bothTouching
		)
		if hit then
			self._lastLeft = follower
			leftColliding = true
		else
			self._lastLeft = movedLeft
		end
	end

	if rightTracked then
		local bothTouching = (leftColliding or self._wasLeftTouching)
			and (rightColliding or self._wasRightTouching)
		local hit, follower = self:_updateHandFollower(
			movedRight,
			self._lastRight,
			not bothTouching
		)
		if hit then
			self._lastRight = follower
			rightColliding = true
		else
			self._lastRight = movedRight
		end
	end

	self:_storeVelocities(root, dt)

	-- Release launch. The average is a short history of body velocity, so a
	-- hand sweep that moved the body keeps its momentum after the hand leaves
	-- the surface.
	if (leftColliding or rightColliding) then
		local average = self._averageVelocity
		local magnitude = average.Magnitude
		if magnitude > self._velocityLimit then
			if magnitude * self._jumpMultiplier > self._maxJumpSpeed then
				root.AssemblyLinearVelocity = average.Unit * self._maxJumpSpeed
				self._lastLaunchSpeed = self._maxJumpSpeed
			else
				root.AssemblyLinearVelocity = average * self._jumpMultiplier
				self._lastLaunchSpeed = magnitude * self._jumpMultiplier
			end
		end
	end

	-- If a hand is dragged too far from its stuck point, release it when the
	-- arm has a clear path back to the head.
	if leftColliding and leftTracked and self:_shouldUnstick(movedLeft, self._lastLeft, movedHead) then
		self._lastLeft = movedLeft
		leftColliding = false
	end
	if rightColliding and rightTracked and self:_shouldUnstick(movedRight, self._lastRight, movedHead) then
		self._lastRight = movedRight
		rightColliding = false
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

function GorillaTagMovement:_update(dt)
	if self._destroyed then
		return
	end

	-- Remote hand markers are cosmetic and do not depend on the local player
	-- having their own Gorilla Tag movement enabled. They only appear in VR.
	if VRService.VREnabled == true then
		self:_updateRemoteBalls()
	else
		self:_hideRemoteBalls()
	end

	if not self._enabled or VRService.VREnabled ~= true then
		self:_restoreHumanoidState()
		if self._hasTracking then
			self:_resetTracking()
		end
		self._humanoid = nil
		self._root = nil
		self:_hideLocalBalls()
		return
	end

	local snapshot = self._menu:GetInputs()
	self:_updateLocalBalls(snapshot)

	local character, humanoid, root = resolveCharacter(Players.LocalPlayer)
	if not character or not humanoid or not root or root.Anchored or humanoid.Sit then
		self:_restoreHumanoidState()
		if self._hasTracking then
			self:_resetTracking()
		end
		self._humanoid = nil
		self._root = nil
		return
	end

	if humanoid ~= self._humanoid or root ~= self._root then
		self:_restoreHumanoidState()
		self._humanoid = humanoid
		self._root = root
		self:_resetTracking()
	end

	if dt <= 0 then
		return
	end
	dt = math.clamp(dt, 1 / 240, 0.1)

	self:_suppressHumanoid(humanoid, root)
	self._rayParams.FilterDescendantsInstances = { character, self._folder }

	local headPosition, leftPosition, rightPosition, headCFrame = self:_trackedPositions(snapshot)
	if not headPosition then
		self:_resetTracking()
		return
	end

	self:_step(headPosition, leftPosition, rightPosition, headCFrame, root, dt)
end

return GorillaTagMovement
