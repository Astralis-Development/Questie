# Questie

Questie is a strictly-VR, hand-held Roblox UI library. It mounts a world-space
`SurfaceGui` above one VR controller and uses the other controller as a laser
pointer. It also provides world-space drawing helpers for tracers, boxes,
wireframe boxes and billboard text.

The library is a single self-contained Luau file:
[`src/shared/Questie.lua`](src/shared/Questie.lua).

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
`StarterPlayerScripts`.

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
- If either condition becomes false, the menu, pointer and open keyboard are
  hidden and input capture is released.
- World helpers are normal client-side instances and remain visible; they are
  useful for tracers, health bars and debug drawing regardless of menu state.

`Menu:SetVisible(false)` hides the menu for the current session without
destroying it. `Menu:Toggle()` flips that state.

## Controls

- The menu is held above the configured hand and faces the headset.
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
| `Scale` | `number` | Menu scale, clamped to `0.25`–`3`. Defaults to `1`. The prompt example uses `0.5`. |
| `Hand` | `"Left"` or `"Right"` | Hand that holds the menu. The other hand points. Defaults to `"Left"`. |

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
scene near the default spawn. The menu itself only appears in VR, but the world
helpers are visible in Studio for inspection.

Use this loadstring to execute the demo.
```luau
loadstring(game:HttpGet("https://raw.githubusercontent.com/Astralis-Development/Questie/refs/heads/main/src/client/init.client.lua"))()
```

## Notes

- The menu's physical size is `1000 × 1400` canvas pixels at
  `0.0015 studs/pixel × Scale`. The prompt's `Scale = 0.5` therefore produces a
  panel about `0.75 × 1.05` studs.
- The menu faces the headset horizontally and sits above the holding hand.
- The library uses a custom ray/plane pointer rather than Roblox's laser
  pointer, so it can stop the built-in pointer and use the full trigger range.
- Multiple menus are supported. The laser pointer is restored only after the
  last menu is destroyed.
- All menu and world instances are created on the client and are not
  replicated.
