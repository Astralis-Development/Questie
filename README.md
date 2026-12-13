# Questie

Questie is a strictly-VR, hand-held Roblox UI library. It mounts a world-space
`SurfaceGui` above one VR controller and uses the other controller as a laser
pointer. It also provides world-space drawing helpers for tracers, boxes,
wireframe boxes and billboard text.

The library is a single self-contained Luau file:
[`src/shared/Questie.lua`](src/shared/Questie.lua). An optional client module
for Gorilla Tag style hand locomotion lives separately in
[`src/shared/GorillaTagMovement.lua`](src/shared/GorillaTagMovement.lua).

## Features

- Hand-held VR menu with category tabs and a scrolling content page.
- Pointer-hand interaction with trigger clicks and slider dragging.
- Built-in controls: button, toggle, slider, text input and color picker.
- Custom VR keyboard for text inputs, plus physical keyboard support.
- `Menu:GetInputs()` snapshot with triggers, grips, A/B/X/Y, thumbsticks,
  controller positions/rotations and head tracking.
- World-space helpers: `Line`, `Box`, `Boxhandle` and `Text`.
- Strict VR behavior: the menu stays hidden unless VR is active and the
  selected hand is tracked. No desktop menu is shown.
- Optional Gorilla Tag style hand locomotion, ported from Another Axiom's
  open-source locomotion, with white neon hand balls and remote hand markers.
- Accent color can be a constant `Color3` or a callback that is refreshed
  periodically.
- Client-side only.

## Installation

### `loadstring`

```lua
local Lib = loadstring(game:HttpGet("https://raw.githubusercontent.com/Astralis-Development/Questie/refs/heads/main/src/shared/Questie.lua"))()
```

`loadstring` is not available in standard Roblox LocalScripts. Use it from an
executor that provides it, or use the Rojo setup below.

### Rojo

The included `default.project.json` maps `src/shared` to
`ReplicatedStorage.Shared` and `src/client` to a demo LocalScript in
`StarterPlayerScripts`. It also enables `VRService.AvatarGestures` and keeps
`Workspace.AuthorityMode` at `Automatic`, so tracked VR head and hand movement
can replicate without a server script.

When the place is built, the demo uses the local modules directly. When it is
executed as a loadstring, it falls back to fetching them from GitHub.

```bash
rojo build -o "VR Gtag Menu.rbxlx"
rojo serve
```

In game code:

```lua
local Questie = require(game:GetService("ReplicatedStorage").Shared.Questie)
```

## Quick start

```lua
local Lib = loadstring(game:HttpGet("https://raw.githubusercontent.com/Astralis-Development/Questie/refs/heads/main/src/shared/Questie.lua"))()

local Menu = Lib.new({
	Title = "Questie",
	AccentColor = Color3.fromRGB(0, 230, 150), -- or a function returning a Color3
	Scale = 0.5,
	Hand = "Left", -- the other hand becomes the pointer
})

local Main = Menu:AddCategory("Main")

Main:AddButton({
	Label = "Button",
	Callback = function()
		print("Button Pressed")
	end,
})

Main:AddToggle({
	Label = "Toggle",
	Callback = function(value)
		print("Toggle is now " .. tostring(value))
	end,
})

Main:AddSlider({
	Label = "Slider",
	Min = 0,
	Max = 360,
	Value = 0,
	Callback = function(value)
		print("New value is " .. tostring(value))
	end,
})

Main:AddInput({
	Label = "Input",
	Value = "ExampleText",
	Callback = function(value)
		print('Input value got updated to "' .. value .. '"')
	end,
})

Main:AddColorpicker({
	Label = "Color Picker",
	Value = Color3.new(1, 1, 1),
	Callback = function(value)
		print("Color Picker changed to " .. tostring(value))
	end,
})
```

## Strict VR behavior

The menu is intentionally invisible and inactive outside VR:

- `VRService.VREnabled` must be true.
- The hand passed in `Lib.new({ Hand = ... })` must be tracked by the headset.
- By default, that hand's grip must be pressed (`RequireGrip = false` removes
  this requirement).
- If any condition becomes false, the menu, pointer and open keyboard are
  hidden and input capture is released.
- World helpers are normal client-side instances and remain visible; they are
  useful for tracers, health bars and debug drawing regardless of menu state.

`Menu:SetVisible(false)` hides the menu for the current session without
destroying it. `Menu:Toggle()` flips that state.

## Controls

- Hold the configured hand's grip to show the menu; release it to hide.
- The menu is held above that hand. Its screen faces the direction to the
  right of the hand's look vector and rolls with the hand, instead of turning
  to face the headset.
- The other controller is the pointer.
- Press the pointer controller's trigger to click UI elements.
- Hold the trigger and move the pointer to drag sliders and the color picker.
- Hover near the top or bottom edge of the content or category list to scroll.
- Click a text input to open the VR keyboard. The `DONE` key closes it. A
  physical keyboard also types into the active input; `Backspace`, `Enter`,
  `Escape` and `Space` are supported.
- The library disables Roblox's built-in VR laser pointer while at least one
  Questie menu exists, then restores the previous setting when the last menu is
  destroyed.

## API

### `Lib.new(options)`

| Option | Type | Description |
| --- | --- | --- |
| `Title` | `string` | Menu title. Defaults to `"Questie"`. |
| `AccentColor` | `Color3` or `function(): Color3` | Accent color. A callback is re-evaluated about every 0.2 seconds. |
| `Scale` | `number` | Menu scale, clamped to `0.25`-`3`. Defaults to `1`. The prompt example uses `0.5`. |
| `Hand` | `"Left"` or `"Right"` | Hand that holds the menu. The other hand points. Defaults to `"Left"`. |
| `RequireGrip` | `boolean` | Show the menu only while the holding hand's grip is pressed. Defaults to `true`; pass `false` to keep it visible whenever VR and the hand are tracked. |

Returns a `Menu`.

### `Menu:AddCategory(name)`

Creates a new category tab and returns a category object. The first category is
selected automatically. Categories expose:

- `Category:AddButton(options)`
- `Category:AddToggle(options)`
- `Category:AddSlider(options)`
- `Category:AddInput(options)`
- `Category:AddColorpicker(options)`

### Elements

All element constructors take a table:

```lua
{
	Label = "Label",
	Callback = function(value) end,
	-- optional initial values
	Value = ...,
	-- slider only
	Min = 0,
	Max = 100,
	Step = 0.01,
}
```

- `AddButton` — `Callback()` fires when pressed.
- `AddToggle` — `Value` is a boolean (default `false`); `Callback(value)` fires
  when it changes.
- `AddSlider` — `Min`, `Max`, `Value` and optional `Step` (default `0.01`);
  `Callback(value)` fires while dragging.
- `AddInput` — `Value` is the initial string; `Callback(value)` fires whenever
  the text changes. Input is limited to 48 characters.
- `AddColorpicker` — `Value` is the initial `Color3` (default white);
  `Callback(color)` fires when the color changes.

Every element also has:

- `element:Get()` — current value (`nil` for buttons).
- `element:Set(value, fireCallback?)` — set the value; toggles, sliders,
  inputs and color pickers support this. `fireCallback` defaults to `false`.
- `element:Destroy()` — remove the element.
- `element._frame` / `element.Adornment` etc. are implementation details, but
  are available if you need to inspect them.

Toggle elements also expose `element:Toggle()`. Button elements expose
`element:SetLabel(text)` and `element:GetLabel()`.

### World helpers

All world helpers create client-side instances. They are safe to call before
VR is active.

```lua
local line = Menu:Line(origin, target, color, alwaysOnTop?)
local box = Menu:Box(position, size, color, alwaysOnTop?)
local wire = Menu:Boxhandle(position, size, color, alwaysOnTop?)
local label = Menu:Text(position, text, textSize, color, font?, alwaysOnTop?)
```

Defaults:

- `Line` is always-on-top by default.
- `Box`, `Boxhandle` and `Text` are not always-on-top by default.
- `Line` thickness is 2 pixels and `Boxhandle` uses 12 line adornments.
- Invalid or missing positions/sizes are replaced with safe defaults.

Returned handles:

- Line: `SetColor`, `SetOriginTarget`, `SetAlwaysOnTop`, `SetVisible`,
  `Destroy`, and `.Adornment`.
- Box: `SetPosition`, `SetSize`, `SetColor`, `SetTransparency`,
  `SetAlwaysOnTop`, `SetVisible`, `Destroy`, and `.Adornment`.
- Boxhandle: `SetPosition`, `SetSize`, `SetColor`, `SetAlwaysOnTop`,
  `SetVisible`, `Destroy`.
- Text: `SetText`, `SetColor`, `SetPosition`, `SetFont`, `SetAlwaysOnTop`,
  `SetVisible`, `Destroy`, and `.BillboardGui`, `.TextLabel`, `.Part`.

#### Text overloads

The prompt's documented signature is:

```lua
Menu:Text(position, textSize, color, font?, alwaysOnTop?)
```

Because that signature has no text argument, it creates an **empty** label.
Use the returned handle to set its text:

```lua
local label = Menu:Text(Vector3.new(0, 10, 0), 24, Color3.new(1, 1, 1))
label:SetText("Hello world")
```

For convenience, these forms are also accepted:

```lua
Menu:Text(position, text, textSize, color, font?, alwaysOnTop?)
Menu:Text(position, textSize, text, color, font?, alwaysOnTop?)
```

### Gorilla Tag movement (optional)

[`src/shared/GorillaTagMovement.lua`](src/shared/GorillaTagMovement.lua) is a
separate client module that turns Questie's tracked hands into Gorilla Tag
style locomotion. It is not required by the UI library.

The movement core is a Luau port of Another Axiom's open-source
[`GorillaLocomotion`](https://github.com/Another-Axiom/GorillaLocomotion)
(`Player.cs` and `Surface.cs`, MIT licensed). The full license notice is in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

```lua
local GorillaTagMovement = loadstring(game:HttpGet(
	"https://raw.githubusercontent.com/Astralis-Development/Questie/refs/heads/main/src/shared/GorillaTagMovement.lua"
))()

-- With Rojo: require(ReplicatedStorage.Shared.GorillaTagMovement)
local movement = GorillaTagMovement.new(Menu, {
	Scale = 3,
	BallSize = 0.3,
	ShowRemoteHands = true,
	-- Optional physical body collider. Numbers become cubes; Vector3 sizes
	-- each axis. Leave it out for hand/camera-only collision.
	-- TorsoHitboxSize = Vector3.new(2, 2, 1),
})

local Settings = Menu:AddCategory("Settings")
Settings:AddToggle({
	Label = "Gorilla Tag Movement",
	Callback = function(value)
		movement:SetEnabled(value)
	end,
})
```

While enabled in VR:

- A white neon ball follows each controller.
- Each hand has a follower position that sticks to world geometry. Sweeping a
  hand across a surface moves the body by the difference between the tracked
  hand and its contact point, so the body follows the hand directly.
- If both hands are touching, their movement is averaged; with one hand, that
  hand moves the body alone.
- While a hand is touching, the character's velocity is held at zero for the
  final contact state, including downward velocity from gravity. This stops
  the body creeping down a gripped surface or being pushed by stale velocity.
- When the hands release, the last eight frames of body velocity are averaged
  and converted into a launch (multiplied by `JumpMultiplier` and capped by
  `MaxJumpSpeed`). The launch is applied on the first frame with no contact,
  which keeps flings and momentum chains without fighting the grip.
- Every character body part is collisionless while movement is active, so the
  body cannot catch on walls, ledges or props. The hand sphere casts and the
  head/camera sphere cast are the only movement collisions with the world.
- A downward ground probe keeps the collisionless body standing on floors and
  lets it land after a launch. It ignores vertical surfaces, and it restores
  the body's original collisions when movement stops.
- A head sphere cast keeps the rendered camera out of geometry. When it hits,
  the root moves so the camera lands at the clamped point, so physically
  leaning into a wall stops at the wall instead of pushing the body through
  it. Ceiling clamps skip the ground probe for that frame, so it cannot lift
  the camera back into the ceiling. A hand pulled too far from its contact
  point is unstuck when the path back to the head is clear.
- Walking, jumping and auto-rotation are disabled with `PlatformStand`, so the
  hands are the movement method. The ground probe supplies the standing and
  landing support the body collider would normally provide.
- Set `TorsoHitboxSize` to create an invisible, massless torso hitbox welded
  to the root. It is off by default; pass a number (cube side) or a `Vector3`
  when the game wants the body to collide with walls, ceilings or props.
- Surfaces can set a `GorillaSlip` attribute (`0..1`) to change how much a
  braced hand slides. Two touching hands use `SlideFactor` (default `0.03`);
  a single hand uses `SingleHandSlideFactor` (default `0.001`).

`GorillaTagMovement.new(menu, options?)` accepts `Enabled`, `Scale`,
`BallSize`, `ShowRemoteHands` (default `true`), `OrientBody` (default `true`),
`TorsoHitboxSize` (default `nil`, no body hitbox) and these tuning values:

| Option | Default | Meaning |
| --- | --- | --- |
| `VelocityHistorySize` | `8` | Frames in the release-velocity average. |
| `MaxArmLength` | `1.5 * Scale` | Maximum head-to-hand distance in studs. |
| `UnstickDistance` | `1 * Scale` | How far a hand can pull before it unsticks. |
| `VelocityLimit` | `0.4 * Scale` | Minimum average speed that produces a launch. |
| `MaxJumpSpeed` | `6.5 * Scale` | Launch speed cap in studs/second. |
| `JumpMultiplier` | `1.1` | Launch multiplier. |
| `HandRadius` | `0.05 * Scale` | Hand collision sphere radius. |
| `HeadRadius` | `0.15 * Scale` | Head collision sphere radius. |
| `SlideFactor` | `0.03` | Slip for two braced hands. |
| `SingleHandSlideFactor` | `0.001` | Slip for one hand. |
| `Precision` | `0.995` | Sphere-cast precision. |
| `HandGravity` | `9.8 * Scale` | Downward tracking compensation for the hand sweep. |
| `GroundSupport` | `true` | Keep the collisionless body on walkable floors with a downward ray probe. Set `false` for free-fall. |
| `TorsoHitboxSize` | `nil` | Add a physical torso hitbox. A number is a cube side; a `Vector3` sets each axis. |
| `DisableRootCollision` | `true` | Legacy opt-out; set `false` to keep the root collider. Other body parts stay off. |
| `MaxSpeed` | `MaxJumpSpeed` | Legacy alias for `MaxJumpSpeed`. |

`Scale` is the number of Roblox studs per Gorilla Tag metre. The defaults are
the values from the original `Gorilla Rig` prefab, converted at `3` studs per
metre. Any converted value can be overridden directly in studs. `PushStrength`
is no longer used; movement is driven by hand contact and velocity history
instead of impulses.

The module also exposes `SetEnabled(boolean)`, `IsEnabled()`,
`SetRemoteHandsEnabled(boolean)`, `AreRemoteHandsEnabled()`,
`GetBall("Left" | "Right")`, `GetTorsoHitbox()`, `GetState()` and `Destroy()`.
`GetTorsoHitbox()` returns the optional welded hitbox (or `nil`), so game code
can attach its `Touched` logic. `GetState()` returns the current touching
flags, average velocity and last launch speed for debugging or gameplay
reactions.

#### Multiplayer visibility

Character movement uses the local player's normal client-owned physics, so
other players already see the body move and fall. The extra white neon balls
are local overlays, and Roblox does not replicate parts created by a
LocalScript.

To show tracked hands without a server script, enable
`VRService.AvatarGestures` in the place settings. It must be set on the
server, so a LocalScript cannot turn it on at runtime:

- This repository's `default.project.json` sets it to `true` for the built
  place.
- In Studio, run `game:GetService("VRService").AvatarGestures = true` in the
  command bar while editing and save the place. This is a saved place
  property, not a server script.
- `Workspace.AuthorityMode` must not be `Server`; this repository uses
  `Automatic`. Server authority does not support `AvatarGestures`.

With gestures enabled, Roblox gives the VR client network ownership of the
tracked head and hand parts, so their motion replicates. This module then
draws white neon balls on every remote avatar's `LeftHand`/`RightHand` parts
(R6 arms are used as a fallback). Remote markers are cosmetic local copies:
each client that should see them must run the module. In a built place the
demo LocalScript does that for every player. In a loadstring setup, each
player must execute the demo/module themselves.

Roblox does not expose another player's VR status to clients, so the cosmetic
markers follow the hand parts of every remote avatar. Only a VR player's hands
move independently of the normal avatar animation.

`ShowRemoteHands = true` is the default and can be changed at runtime with
`SetRemoteHandsEnabled(boolean)`. Setting it to `false` hides the remote
markers. If `AvatarGestures` is off or server authority is active, the module
warns once in VR and keeps remote markers hidden. Other clients still see the
avatar's regular hands, but not tracked controller movement or neon balls.

### `Menu:GetInputs()`

Returns a fresh snapshot table. It does not require VR to be active; tracking
values are simply the current (often identity) values when VR is off.

```lua
local snapshot = Menu:GetInputs()

snapshot.VREnabled        -- boolean
snapshot.Hand             -- "Left" or "Right"
snapshot.PointerHand      -- the opposite hand
snapshot.MenuVisible      -- boolean (VR active + holding hand tracked + user visible)

snapshot.Left             -- hand table
snapshot.Right            -- hand table
snapshot.LeftHand         -- alias of snapshot.Left
snapshot.RightHand        -- alias of snapshot.Right

snapshot.Left.Trigger     -- 0..1
snapshot.Left.Grip        -- 0..1
snapshot.Left.TriggerPressed / GripPressed
snapshot.Left.A / B / X / Y
snapshot.Left.Thumbstick  -- Vector2
snapshot.Left.ThumbstickClick
snapshot.Left.Position    -- world Vector3
snapshot.Left.Rotation    -- world CFrame rotation
snapshot.Left.CFrame      -- world CFrame
snapshot.Left.RawPosition / RawRotation
```

Root convenience fields:

```lua
snapshot.A, snapshot.B, snapshot.X, snapshot.Y
snapshot.AButton, snapshot.BButton, snapshot.XButton, snapshot.YButton
snapshot.LeftTrigger, snapshot.RightTrigger
snapshot.LeftGrip, snapshot.RightGrip
snapshot.LeftTriggerPressed, snapshot.RightTriggerPressed
snapshot.LeftGripPressed, snapshot.RightGripPressed
snapshot.Triggers.Left, snapshot.Triggers.Right
snapshot.Grips.Left, snapshot.Grips.Right
snapshot.Thumbsticks.Left, snapshot.Thumbsticks.Right
snapshot.Head.Enabled / Position / Rotation / CFrame
snapshot.HeadPosition, snapshot.HeadRotation
snapshot.Pointer    -- { Origin = Vector3, Direction = Vector3 } when the ray hits the menu plane
```

### Other menu methods

- `Menu:SetVisible(boolean)` — show or hide the menu for the current session.
- `Menu:IsVisible()` — whether the menu would currently be visible.
- `Menu:Toggle()` — toggle the user visibility.
- `Menu:Destroy()` — disconnect updates, destroy the folder and restore the
  laser pointer setting.
- `Menu.Version` — library version string.

## Demo

[`src/client/init.client.lua`](src/client/init.client.lua) exercises every
element type, the world helpers and `GetInputs()`. It also draws a small demo
scene near the default spawn and adds a Settings tab with **Gorilla Tag
Movement** and **Remote Hand Balls** toggles plus a **Destroy Menu** button.
The button shuts down the movement module first (restoring the humanoid) and
then destroys the menu. When built with `default.project.json`, every client
in the place runs this demo and can see the remote hand markers. The menu
itself only appears in VR, but the world helpers are visible in Studio for
inspection.

Use this loadstring to execute the demo. It loads both the UI library and the
movement module from this repository if they are not already available under
`ReplicatedStorage.Shared`.

```luau
loadstring(game:HttpGet("https://raw.githubusercontent.com/Astralis-Development/Questie/refs/heads/main/src/client/init.client.lua"))()
```

## Notes

- The menu's physical size is `1000 × 1400` canvas pixels at
  `0.0015 studs/pixel × Scale`. The prompt's `Scale = 0.5` therefore produces a
  panel about `0.75 × 1.05` studs.
- The menu sits above the holding hand and faces the direction to the right of
  the hand's look vector, so it follows the controller instead of the headset.
- The library uses a custom ray/plane pointer rather than Roblox's laser
  pointer, so it can stop the built-in pointer and use the full trigger range.
- Multiple menus are supported. The laser pointer is restored only after the
  last menu is destroyed.
- Remote neon hand markers are local overlays. Multiplayer hand motion comes
  from `VRService.AvatarGestures`; a client script cannot create a new part
  that replicates to everyone without server-side code or an existing
  replicated object.
- All menu and world instances are created on the client and are not
  replicated.
